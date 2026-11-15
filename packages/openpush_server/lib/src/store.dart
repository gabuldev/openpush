import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:openpush_cli/storage.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart';

/// Where the server keeps what the CLI uploads. Paths are `ServerPaths`
/// (`/v1/apps/<app>/releases/<release>/...`, release id percent-encoded).
abstract class BlobStore {
  Future<void> put(String path, Uint8List body, {required String contentType, required String cacheControl});

  /// Null when missing.
  Future<Uint8List?> get(String path);

  /// A response delivering a patch artifact to a device: the bytes, or a
  /// redirect to somewhere that has them. Null when missing.
  Future<Response?> artifact(String path);

  /// Fails if the backend is unreachable; used by `/readyz`.
  Future<void> ping();

  String describe();
}

/// A directory, typically a mounted volume (`/data`).
class DiskStore implements BlobStore {
  DiskStore(String dir) : root = Directory(dir).absolute;

  final Directory root;

  /// Same key layout as S3Storage: the release id is stored decoded
  /// (`1.0.0+1`), so the data directory can be synced to a bucket as is.
  File fileFor(String path) {
    final segments = path.split('/').where((s) => s.isNotEmpty).map(Uri.decodeComponent).toList();
    if (segments.isEmpty || segments.any((s) => s == '.' || s == '..' || s.contains('/') || s.contains(r'\'))) {
      throw ArgumentError.value(path, 'path', 'not a storage path');
    }
    return File(p.joinAll([root.path, ...segments]));
  }

  @override
  Future<void> put(String path, Uint8List body, {required String contentType, required String cacheControl}) async {
    final file = fileFor(path);
    await file.parent.create(recursive: true);
    // Write then rename, so a device never reads half a manifest.
    final tmp = File('${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp');
    await tmp.writeAsBytes(body, flush: true);
    await tmp.rename(file.path);
  }

  @override
  Future<Uint8List?> get(String path) async {
    final file = fileFor(path);
    return file.existsSync() ? file.readAsBytes() : null;
  }

  @override
  Future<Response?> artifact(String path) async {
    final file = fileFor(path);
    if (!file.existsSync()) return null;
    return Response.ok(
      file.openRead(),
      headers: {
        'content-type': 'application/gzip',
        'content-length': '${file.lengthSync()}',
        'cache-control': CachePolicy.artifact.replaceFirst('public', 'private'),
      },
    );
  }

  @override
  Future<void> ping() async {
    await root.create(recursive: true);
    final probe = File(p.join(root.path, '.openpush-write-probe'));
    await probe.writeAsString('ok');
    await probe.delete();
  }

  @override
  String describe() => 'disk ${root.path}';
}

/// Any S3-compatible bucket, kept private. Devices get artifacts through a
/// presigned redirect (default) or proxied through the server.
class S3Store implements BlobStore {
  S3Store(this.s3, {this.proxyArtifacts = false, this.presignFor = const Duration(minutes: 5), http.Client? client})
    : _http = client ?? http.Client();

  final S3Storage s3;
  final bool proxyArtifacts;
  final Duration presignFor;
  final http.Client _http;

  @override
  Future<void> put(String path, Uint8List body, {required String contentType, required String cacheControl}) =>
      s3.put(path, body, contentType: contentType, cacheControl: cacheControl);

  @override
  Future<Uint8List?> get(String path) => s3.get(path);

  @override
  Future<Response?> artifact(String path) async {
    final url = s3.presignGet(path, expires: presignFor);
    if (!proxyArtifacts) {
      // HEAD-free: a missing object makes the device's GET fail with 404 at
      // the bucket, which it treats like any failed download.
      return Response.found(url.toString(), headers: {'cache-control': 'no-store'});
    }
    final upstream = await _http.send(http.Request('GET', url));
    if (upstream.statusCode == 404) {
      await upstream.stream.drain<void>();
      return null;
    }
    if (upstream.statusCode != 200) {
      await upstream.stream.drain<void>();
      throw StateError('S3 GET returned ${upstream.statusCode}');
    }
    return Response.ok(
      upstream.stream,
      headers: {
        'content-type': 'application/gzip',
        if (upstream.contentLength != null) 'content-length': '${upstream.contentLength}',
        'cache-control': CachePolicy.artifact.replaceFirst('public', 'private'),
      },
    );
  }

  @override
  Future<void> ping() async {
    await s3.get('/v1/.openpush-ping'); // 404 is fine; auth or network errors throw
  }

  @override
  String describe() => 's3 ${s3.describe()}${proxyArtifacts ? ' (proxied)' : ' (presigned redirects)'}';
}
