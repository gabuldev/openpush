import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../errors.dart';
import 'storage.dart';

/// Credentials for [S3Storage], read from the environment so they can come
/// from CI secrets or short-lived OIDC credentials (`AWS_SESSION_TOKEN`).
class S3Credentials {
  /// Credentials for SigV4 signing.
  const S3Credentials({required this.accessKeyId, required this.secretAccessKey, this.sessionToken});

  /// Access key id.
  final String accessKeyId;

  /// Secret access key.
  final String secretAccessKey;

  /// Session token of temporary credentials, if any.
  final String? sessionToken;

  /// Reads `OPENPUSH_S3_*`, falling back to the standard `AWS_*` variables.
  static S3Credentials fromEnvironment([Map<String, String>? env]) {
    final e = env ?? Platform.environment;
    String? pick(List<String> names) =>
        names.map((n) => e[n]).firstWhere((v) => v != null && v.isNotEmpty, orElse: () => null);
    final id = pick(['OPENPUSH_S3_ACCESS_KEY_ID', 'AWS_ACCESS_KEY_ID']);
    final secret = pick(['OPENPUSH_S3_SECRET_ACCESS_KEY', 'AWS_SECRET_ACCESS_KEY']);
    if (id == null || secret == null) {
      throw const OpenPushError(
        'S3 upload needs credentials: set OPENPUSH_S3_ACCESS_KEY_ID and OPENPUSH_S3_SECRET_ACCESS_KEY '
        '(or the standard AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY)',
      );
    }
    return S3Credentials(
      accessKeyId: id,
      secretAccessKey: secret,
      sessionToken: pick(['OPENPUSH_S3_SESSION_TOKEN', 'AWS_SESSION_TOKEN']),
    );
  }
}

/// Any S3-compatible object store: AWS S3, Cloudflare R2, MinIO, Google Cloud
/// Storage (interoperability/HMAC keys), Backblaze B2, DigitalOcean Spaces...
///
/// Requests are signed with AWS Signature V4. With [endpoint] set, path-style
/// URLs are used (`<endpoint>/<bucket>/<key>`), which every compatible store
/// accepts; without it, AWS virtual-hosted URLs (`<bucket>.s3.<region>.amazonaws.com`).
class S3Storage implements Storage {
  /// A bucket in [region]; set [endpoint] for S3-compatible stores (R2, MinIO, GCS...)
  /// and [prefix] to keep openpush objects under a folder.
  S3Storage({
    required this.bucket,
    required this.region,
    required this.credentials,
    this.endpoint,
    this.prefix = '',
    http.Client? client,
    DateTime Function()? clock,
  }) : _http = client ?? http.Client(),
       _clock = clock ?? DateTime.now;

  /// Bucket name.
  final String bucket;

  /// Region used for signing (`auto` for Cloudflare R2).
  final String region;

  /// Credentials used to sign requests.
  final S3Credentials credentials;

  /// Custom endpoint for S3-compatible stores; null for AWS.
  final Uri? endpoint;

  /// Folder prepended to every object key.
  final String prefix;
  final http.Client _http;
  final DateTime Function() _clock;

  /// `ServerPaths` encode the release id (`1.0.0%2B1`); the object key holds
  /// the decoded text (`1.0.0+1`) so that a device requesting the encoded URL
  /// through a CDN or public bucket finds it.
  String objectKey(String path) {
    final segments = [
      ...prefix.split('/').where((s) => s.isNotEmpty),
      ...path.split('/').where((s) => s.isNotEmpty).map(Uri.decodeComponent),
    ];
    return segments.join('/');
  }

  /// URL of the object stored at [key].
  Uri objectUrl(String key) {
    final encodedKey = key.split('/').map(_encodeSegment).join('/');
    if (endpoint != null) {
      final base = endpoint!;
      return base.replace(path: '${base.path.replaceAll(RegExp(r'/$'), '')}/$bucket/$encodedKey');
    }
    return Uri.https('$bucket.s3.$region.amazonaws.com', '/$encodedKey');
  }

  @override
  Future<void> put(String path, Uint8List body, {required String contentType, required String cacheControl}) async {
    final url = objectUrl(objectKey(path));
    final headers = sign('PUT', url, body, extra: {'content-type': contentType, 'cache-control': cacheControl});
    final response = await _http.put(url, headers: headers, body: body);
    if (response.statusCode != 200) {
      throw OpenPushError('S3 PUT $url → ${response.statusCode}\n${response.body}');
    }
  }

  @override
  Future<Uint8List?> get(String path) async {
    final url = objectUrl(objectKey(path));
    final response = await _http.get(url, headers: sign('GET', url, Uint8List(0)));
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) throw OpenPushError('S3 GET $url → ${response.statusCode}\n${response.body}');
    return response.bodyBytes;
  }

  /// A time-limited GET URL for [path] that needs no credentials, for
  /// redirecting devices to a private bucket (SigV4 query-string auth).
  Uri presignGet(String path, {Duration expires = const Duration(minutes: 10)}) {
    final url = objectUrl(objectKey(path));
    final now = _clock().toUtc();
    final amzDate = _amzDate(now);
    final date = amzDate.substring(0, 8);
    final scope = '$date/$region/s3/aws4_request';
    final host = url.hasPort && !_isDefaultPort(url) ? '${url.host}:${url.port}' : url.host;
    final query = <String, String>{
      'X-Amz-Algorithm': 'AWS4-HMAC-SHA256',
      'X-Amz-Credential': '${credentials.accessKeyId}/$scope',
      'X-Amz-Date': amzDate,
      'X-Amz-Expires': '${expires.inSeconds}',
      'X-Amz-SignedHeaders': 'host',
      if (credentials.sessionToken != null) 'X-Amz-Security-Token': credentials.sessionToken!,
    };
    final keys = query.keys.toList()..sort();
    final canonicalQuery = keys.map((k) => '${_encodeSegment(k)}=${_encodeSegment(query[k]!)}').join('&');
    final canonicalRequest = ['GET', url.path, canonicalQuery, 'host:$host\n', 'host', 'UNSIGNED-PAYLOAD'].join('\n');
    final stringToSign = [
      'AWS4-HMAC-SHA256',
      amzDate,
      scope,
      sha256.convert(utf8.encode(canonicalRequest)).toString(),
    ].join('\n');
    final signature = Hmac(sha256, _signingKey(date)).convert(utf8.encode(stringToSign)).toString();
    return Uri.parse('${url.scheme}://$host${url.path}?$canonicalQuery&X-Amz-Signature=$signature');
  }

  List<int> _signingKey(String date) {
    List<int> hmac(List<int> key, String data) => Hmac(sha256, key).convert(utf8.encode(data)).bytes;
    return hmac(
      hmac(hmac(hmac(utf8.encode('AWS4${credentials.secretAccessKey}'), date), region), 's3'),
      'aws4_request',
    );
  }

  /// Returns the headers for a SigV4-signed request (no query string).
  Map<String, String> sign(String method, Uri url, List<int> body, {Map<String, String> extra = const {}}) {
    final now = _clock().toUtc();
    final amzDate = _amzDate(now);
    final date = amzDate.substring(0, 8);
    final payloadHash = sha256.convert(body).toString();

    final headers = <String, String>{
      'host': url.hasPort && !_isDefaultPort(url) ? '${url.host}:${url.port}' : url.host,
      'x-amz-content-sha256': payloadHash,
      'x-amz-date': amzDate,
      if (credentials.sessionToken != null) 'x-amz-security-token': credentials.sessionToken!,
      for (final e in extra.entries) e.key.toLowerCase(): e.value.trim(),
    };
    final names = headers.keys.toList()..sort();
    final canonicalHeaders = names.map((n) => '$n:${headers[n]}\n').join();
    final signedHeaders = names.join(';');

    final canonicalRequest = [
      method,
      url.path.isEmpty ? '/' : url.path,
      '',
      canonicalHeaders,
      signedHeaders,
      payloadHash,
    ].join('\n');

    final scope = '$date/$region/s3/aws4_request';
    final stringToSign = [
      'AWS4-HMAC-SHA256',
      amzDate,
      scope,
      sha256.convert(utf8.encode(canonicalRequest)).toString(),
    ].join('\n');

    final signature = Hmac(sha256, _signingKey(date)).convert(utf8.encode(stringToSign)).toString();

    return {
      ...headers..remove('host'),
      'authorization':
          'AWS4-HMAC-SHA256 Credential=${credentials.accessKeyId}/$scope, '
          'SignedHeaders=$signedHeaders, Signature=$signature',
    };
  }

  @override
  void close() => _http.close();

  @override
  String describe() => 's3://$bucket/${prefix.isEmpty ? '' : '$prefix/'}${endpoint == null ? '' : ' at $endpoint'}';

  static bool _isDefaultPort(Uri url) =>
      (url.scheme == 'https' && url.port == 443) || (url.scheme == 'http' && url.port == 80);

  static String _amzDate(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}${two(t.month)}${two(t.day)}T${two(t.hour)}${two(t.minute)}${two(t.second)}Z';
  }

  /// RFC 3986 unreserved characters stay; everything else is %XX (uppercase).
  static String _encodeSegment(String segment) {
    final out = StringBuffer();
    for (final byte in utf8.encode(segment)) {
      final c = String.fromCharCode(byte);
      if (RegExp(r'[A-Za-z0-9\-_.~]').hasMatch(c)) {
        out.write(c);
      } else {
        out.write('%${byte.toRadixString(16).toUpperCase().padLeft(2, '0')}');
      }
    }
    return out.toString();
  }
}
