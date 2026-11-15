import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:openpush_cli/storage.dart';
import 'package:openpush_protocol/openpush_protocol.dart';
import 'package:shelf/shelf.dart';

import 'auth.dart';
import 'events.dart';
import 'store.dart';

/// The openpush server: one HTTP API for CI and devices.
///
/// ```
/// CI (bearer OPENPUSH_UPLOAD_TOKEN)
///   PUT/GET /v1/apps/<app>/releases/<release>/release.json
///   PUT     /v1/apps/<app>/releases/<release>/patches/<n>/<abi>/libapp.so.gz
///   PUT/GET /v1/apps/<app>/releases/<release>/channels/<channel>/manifest
/// Devices (download auth: none | api-key | jwt)
///   GET  .../channels/<channel>/manifest          signed envelope, or 404
///   GET  .../patches/<n>/<abi>/libapp.so.gz       bytes, or 302 to a presigned URL
///   POST /v1/apps/<app>/events                    patch lifecycle events
/// Anyone
///   GET /healthz, /readyz
/// ```
class OpenPushServer {
  OpenPushServer({
    required this.store,
    required this.uploadToken,
    required this.downloadAuth,
    this.events,
    this.allowedApps = const {},
    this.maxUploadBytes = 200 * 1024 * 1024,
  }) : _uploadDigest = _digest(uploadToken);

  final BlobStore store;
  final String uploadToken;
  final DownloadAuth downloadAuth;
  final EventSink? events;
  final Set<String> allowedApps;
  final int maxUploadBytes;
  final List<int> _uploadDigest;

  static const maxEventBytes = 64 * 1024;

  static const _app = r'(?<app>[A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)+)';
  static const _release = r'(?<release>[A-Za-z0-9._~%-]{1,128})';
  static final releaseRecord = RegExp('^v1/apps/$_app/releases/$_release/release\\.json\$');
  static final artifact = RegExp(
    '^v1/apps/$_app/releases/$_release/patches/(?<n>[0-9]{1,9})/(?<abi>[a-z0-9_-]{1,32})/libapp\\.so\\.gz\$',
  );
  static final manifest = RegExp(
    '^v1/apps/$_app/releases/$_release/channels/(?<channel>[A-Za-z0-9._-]{1,64})/manifest\$',
  );
  static final eventsRoute = RegExp('^v1/apps/$_app/events\$');

  Handler get handler => const Pipeline().addMiddleware(_errors).addHandler(_route);

  Future<Response> _route(Request request) async {
    final path = request.url.path;
    final method = request.method;

    if (path == 'healthz' && method == 'GET') return Response.ok('ok');
    if (path == 'readyz' && method == 'GET') {
      try {
        await store.ping();
        return Response.ok('ready');
      } catch (e) {
        stderr.writeln('readyz: $e');
        return Response(503, body: 'storage unavailable');
      }
    }

    final record = releaseRecord.firstMatch(path);
    final art = artifact.firstMatch(path);
    final man = manifest.firstMatch(path);
    final ev = eventsRoute.firstMatch(path);
    final match = record ?? art ?? man ?? ev;
    if (match == null) return _json(404, {'error': 'not found'});

    final appId = match.namedGroup('app')!;
    if (allowedApps.isNotEmpty && !allowedApps.contains(appId)) return _json(404, {'error': 'unknown app'});
    final release = match.groupNames.contains('release') ? match.namedGroup('release')! : null;
    if (release != null) {
      try {
        Uri.decodeComponent(release);
      } on ArgumentError {
        return _json(400, {'error': 'bad release id'});
      }
    }

    final isCi = _isUploadToken(request);

    switch (method) {
      case 'PUT':
        if (ev != null) return _json(405, {'error': 'method not allowed'});
        if (!isCi) return unauthorized('uploads need the upload token');
        return _upload(request, path, isManifest: man != null, isArtifact: art != null);

      case 'GET' || 'HEAD':
        if (ev != null) return _json(405, {'error': 'method not allowed'});
        if (isCi) {
          // The CLI reads records and manifests back (patch numbering,
          // rollout, revoke, refresh).
          if (art != null) return await store.artifact(path) ?? _json(404, {'error': 'not found'});
          final bytes = await store.get(path);
          if (bytes == null) return _json(404, {'error': 'not found'});
          return Response.ok(bytes, headers: {'content-type': 'application/json', 'cache-control': 'no-store'});
        }
        // Release records are build metadata; devices never need them.
        if (record != null) return _json(404, {'error': 'not found'});
        final denied = await downloadAuth.check(request);
        if (denied != null) return denied;
        if (man != null) {
          final bytes = await store.get(path);
          if (bytes == null) return _json(404, {'error': 'no patch'});
          // Passed through unchanged: devices verify the signature.
          return Response.ok(
            bytes,
            headers: {'content-type': 'application/json', 'cache-control': 'private, max-age=60'},
          );
        }
        return await store.artifact(path) ?? _json(404, {'error': 'not found'});

      case 'POST':
        if (ev == null) return _json(405, {'error': 'method not allowed'});
        final denied = await downloadAuth.check(request);
        if (denied != null) return denied;
        return _events(request, appId);

      default:
        return _json(405, {'error': 'method not allowed'});
    }
  }

  Future<Response> _upload(Request request, String path, {required bool isManifest, required bool isArtifact}) async {
    final declared = request.contentLength;
    if (declared != null && declared > maxUploadBytes) return _json(413, {'error': 'too large'});
    final body = await _readCapped(request.read(), maxUploadBytes);
    if (body == null) return _json(413, {'error': 'too large'});

    if (isArtifact) {
      if (body.length < 2 || body[0] != 0x1f || body[1] != 0x8b) return _json(400, {'error': 'artifact must be gzip'});
    } else {
      final Object? json;
      try {
        json = jsonDecode(utf8.decode(body));
      } on FormatException {
        return _json(400, {'error': 'body must be JSON'});
      }
      if (isManifest) {
        // Shape check only; the server holds no public key. Devices verify.
        try {
          SignedEnvelope.fromJson(json as Map<String, Object?>);
        } catch (_) {
          return _json(400, {'error': 'manifest must be a signed envelope'});
        }
      }
    }

    await store.put(
      path,
      body,
      contentType: isArtifact ? 'application/gzip' : 'application/json',
      cacheControl: isArtifact ? CachePolicy.artifact : (isManifest ? CachePolicy.manifest : CachePolicy.metadata),
    );
    return Response(201);
  }

  Future<Response> _events(Request request, String appId) async {
    final body = await _readCapped(request.read(), maxEventBytes);
    if (body == null) return _json(413, {'error': 'too large'});
    try {
      final json = jsonDecode(utf8.decode(body));
      final list = json is Map && json['events'] is List ? json['events'] as List : [json];
      if (list.length > 100) return _json(413, {'error': 'too many events'});
      final parsed = [for (final e in list) DeviceEvent.parse(appId, e)];
      await events?.add(parsed);
      return _json(202, {'accepted': parsed.length});
    } on FormatException catch (e) {
      return _json(400, {'error': 'bad event', 'reason': e.message});
    }
  }

  bool _isUploadToken(Request request) {
    final token = bearerToken(request);
    return token != null && constantTimeEquals(_digest(token), _uploadDigest);
  }

  static List<int> _digest(String s) => sha256.convert(utf8.encode(s)).bytes;

  static Future<Uint8List?> _readCapped(Stream<List<int>> stream, int max) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      builder.add(chunk);
      if (builder.length > max) return null;
    }
    return builder.takeBytes();
  }

  static Response _json(int status, Map<String, Object?> body) =>
      Response(status, body: jsonEncode(body), headers: {'content-type': 'application/json'});

  static Handler _errors(Handler inner) => (request) async {
    try {
      return await inner(request);
    } on ArgumentError catch (e) {
      return _json(400, {'error': '${e.message}'});
    } catch (e, s) {
      stderr.writeln('error ${request.method} /${request.url.path}: $e\n$s');
      return _json(500, {'error': 'internal error'});
    }
  };
}
