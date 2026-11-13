import 'dart:convert';
import 'dart:typed_data';

import 'package:openpush_protocol/openpush_protocol.dart';

import 'storage/storage.dart';

/// Releases, patches and manifests on top of a [Storage].
class Registry {
  Registry(this.storage);

  final Storage storage;

  Future<void> putRelease(ReleaseRecord release) => storage.put(
        ServerPaths.releaseRecord(release.appId, release.releaseId),
        _json(release.toJson()),
        contentType: 'application/json',
        cacheControl: CachePolicy.metadata,
      );

  Future<ReleaseRecord?> getRelease(String appId, String releaseId) async {
    final bytes = await storage.get(ServerPaths.releaseRecord(appId, releaseId));
    return bytes == null ? null : ReleaseRecord.fromJson(jsonDecode(utf8.decode(bytes)) as Map<String, Object?>);
  }

  Future<void> putArtifact(String appId, String releaseId, int patchNumber, String abi, Uint8List gz) => storage.put(
        ServerPaths.artifact(appId, releaseId, patchNumber, abi),
        gz,
        contentType: 'application/gzip',
        cacheControl: CachePolicy.artifact,
      );

  Future<void> putManifest(String appId, String releaseId, String channel, SignedEnvelope envelope) => storage.put(
        ServerPaths.manifest(appId, releaseId, channel),
        _json(envelope.toJson()),
        contentType: 'application/json',
        cacheControl: CachePolicy.manifest,
      );

  Future<SignedEnvelope?> getManifest(String appId, String releaseId, String channel) async {
    final bytes = await storage.get(ServerPaths.manifest(appId, releaseId, channel));
    return bytes == null ? null : SignedEnvelope.fromJson(jsonDecode(utf8.decode(bytes)) as Map<String, Object?>);
  }

  void close() => storage.close();

  static Uint8List _json(Object value) => Uint8List.fromList(utf8.encode(jsonEncode(value)));
}
