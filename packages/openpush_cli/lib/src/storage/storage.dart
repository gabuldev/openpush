import 'dart:typed_data';

/// Where the CLI writes releases, patches and manifests.
///
/// Paths are the ones from `ServerPaths` (e.g. `/v1/apps/.../manifest`).
/// Devices never use this: they read through `download_url`, which may be a
/// CDN, a public bucket or your own API in front of the same objects.
abstract class Storage {
  /// Writes [body] at [path] with the given headers, replacing any existing object.
  Future<void> put(String path, Uint8List body, {required String contentType, required String cacheControl});

  /// Null when the object does not exist.
  Future<Uint8List?> get(String path);

  /// Releases network resources.
  void close() {}

  /// What a human should see in logs, e.g. `s3://bucket/prefix`.
  String describe();
}

/// Cache policy per object type. Artifacts never change once written;
/// manifests change on every patch, rollout, revoke and refresh, so they must
/// not be cached for long or a revoke takes hours to reach devices.
class CachePolicy {
  const CachePolicy._();

  /// Patch artifacts never change once uploaded.
  static const artifact = 'public, max-age=31536000, immutable';

  /// Manifests change on rollout and revoke; devices see changes within a minute.
  static const manifest = 'public, max-age=60';

  /// Release records are read back by the CLI and must always be fresh.
  static const metadata = 'no-cache';
}
