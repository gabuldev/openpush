import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:openpush_protocol/openpush_protocol.dart';

/// Everything a backend may want to know to decide what this device gets.
class PatchRequest {
  const PatchRequest({
    required this.appId,
    required this.releaseId,
    required this.channel,
    required this.abi,
    required this.installId,
    required this.currentPatch,
  });

  final String appId;

  /// `versionName+versionCode` of the running app.
  final String releaseId;
  final String channel;

  /// `arm64-v8a`, `armeabi-v7a` or `x86_64`.
  final String abi;

  /// Random id created on first launch; stable until the app data is cleared.
  final String installId;

  /// Patch installed on this device (active or staged), or null.
  final int? currentPatch;
}

/// A download in progress: the bytes as served, plus their length if known.
class PatchDownload {
  const PatchDownload(this.bytes, {this.length});
  final Stream<List<int>> bytes;
  final int? length;
}

/// The contract between the openpush plugin and your backend.
///
/// The plugin calls [fetchManifest] on every app start (and whenever you call
/// `OpenPush.checkForUpdate`). Implement it with whatever your app already
/// uses to talk to your API: your HTTP client, your auth, your interceptors.
/// Your backend decides who gets what.
///
/// Nothing returned here is trusted. The plugin verifies the manifest
/// signature with the public key compiled into the app, and the artifact's
/// size and SHA-256 against the signed manifest, before anything is staged.
/// A backend can withhold or delay a patch; it cannot change one.
abstract class PatchSource {
  /// The signed manifest for this device, or null if there is no patch.
  Future<SignedEnvelope?> fetchManifest(PatchRequest request);

  /// The bytes of [artifact], exactly as listed in the signed manifest.
  Future<PatchDownload> openArtifact(PatchRequest request, PatchArtifact artifact);
}

/// Returns headers for one request, e.g. a fresh `Authorization` token.
typedef HeadersProvider = FutureOr<Map<String, String>> Function();

/// [PatchSource] for the openpush HTTP contract (docs/DOWNLOAD_API.md):
///
/// ```
/// GET {baseUrl}/v1/apps/{app}/releases/{release}/channels/{channel}/manifest
///   → 200 {"payload": ..., "signature": ...} | 204 / 404 when there is no patch
/// GET {artifact url, relative to the manifest URL}
///   → 200 bytes, or a redirect (e.g. to a presigned S3 URL)
/// ```
///
/// Every request carries `X-OpenPush-*` headers describing the device, plus
/// whatever [headers] returns. Headers from [headers] are dropped when a
/// redirect leaves the origin of [baseUrl], so a bearer token never reaches
/// S3 or a CDN.
class HttpPatchSource implements PatchSource {
  HttpPatchSource(String baseUrl, {this.headers, HttpClient? client})
      : baseUrl = Uri.parse(baseUrl),
        _client = client ?? HttpClient();

  final Uri baseUrl;
  final HeadersProvider? headers;
  final HttpClient _client;

  static const maxRedirects = 5;

  Uri manifestUrl(PatchRequest r) => baseUrl.replace(
        path: _join(baseUrl.path, ServerPaths.manifest(r.appId, r.releaseId, r.channel)),
      );

  @override
  Future<SignedEnvelope?> fetchManifest(PatchRequest request) async {
    final response = await _get(manifestUrl(request), request);
    if (response.statusCode == 404 || response.statusCode == 204) {
      await response.drain<void>();
      return null;
    }
    final body = await response.transform(utf8.decoder).join();
    if (response.statusCode != 200) {
      throw HttpException('manifest request returned ${response.statusCode}: $body');
    }
    return SignedEnvelope.fromJson(jsonDecode(body) as Map<String, Object?>);
  }

  @override
  Future<PatchDownload> openArtifact(PatchRequest request, PatchArtifact artifact) async {
    final url = manifestUrl(request).resolve(artifact.url);
    final response = await _get(url, request);
    if (response.statusCode != 200) {
      await response.drain<void>();
      throw HttpException('artifact request returned ${response.statusCode}', uri: url);
    }
    return PatchDownload(response, length: response.contentLength >= 0 ? response.contentLength : null);
  }

  Future<HttpClientResponse> _get(Uri url, PatchRequest r) async {
    final extra = await headers?.call() ?? const {};
    var current = url;
    for (var hop = 0; hop <= maxRedirects; hop++) {
      final request = await _client.getUrl(current);
      request.followRedirects = false;
      final sameOrigin = current.origin == baseUrl.origin;
      if (sameOrigin) {
        request.headers
          ..set('x-openpush-app-id', r.appId)
          ..set('x-openpush-release-id', r.releaseId)
          ..set('x-openpush-channel', r.channel)
          ..set('x-openpush-abi', r.abi)
          ..set('x-openpush-install-id', r.installId);
        if (r.currentPatch != null) request.headers.set('x-openpush-current-patch', '${r.currentPatch}');
        extra.forEach(request.headers.set);
      }
      final response = await request.close();
      if (!response.isRedirect) return response;
      final location = response.headers.value(HttpHeaders.locationHeader);
      await response.drain<void>();
      if (location == null) throw HttpException('redirect without Location', uri: current);
      current = current.resolve(location);
    }
    throw HttpException('too many redirects', uri: url);
  }

  void close() => _client.close();

  static String _join(String base, String path) =>
      '${base.endsWith('/') ? base.substring(0, base.length - 1) : base}$path';
}
