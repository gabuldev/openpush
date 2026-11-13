import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:openpush_protocol/openpush_protocol.dart';

import 'source.dart';

/// Writes one artifact to [destination] after checking its size and SHA-256
/// against the signed manifest.
///
/// The hash is computed over the bytes as served, while streaming, so a file
/// that does not match never reaches [destination].
Future<void> saveVerifiedArtifact({
  required PatchDownload download,
  required PatchArtifact artifact,
  required File destination,
  void Function(int received, int total)? onProgress,
}) async {
  if (download.length != null && download.length != artifact.size) {
    throw ArtifactMismatch('server sent ${download.length} bytes, manifest says ${artifact.size}');
  }
  final compressed = File('${destination.path}.download');
  await compressed.parent.create(recursive: true);

  final sink = compressed.openWrite();
  final digestSink = _DigestSink();
  final hasher = sha256.startChunkedConversion(digestSink);
  var received = 0;
  try {
    await for (final chunk in download.bytes) {
      received += chunk.length;
      if (received > artifact.size) {
        throw const ArtifactMismatch('artifact is larger than the manifest says');
      }
      hasher.add(chunk);
      sink.add(chunk);
      onProgress?.call(received, artifact.size);
    }
  } catch (_) {
    await sink.close();
    await compressed.delete();
    rethrow;
  }
  await sink.close();
  hasher.close();

  if (received != artifact.size) {
    await compressed.delete();
    throw ArtifactMismatch('expected ${artifact.size} bytes, got $received');
  }
  if (digestSink.digest.toString() != artifact.sha256.toLowerCase()) {
    await compressed.delete();
    throw const ArtifactMismatch('sha256 does not match the manifest');
  }

  final input = compressed.openRead();
  final output = destination.openWrite();
  try {
    await (artifact.encoding == 'gzip' ? input.transform(gzip.decoder) : input).pipe(output);
  } finally {
    await compressed.delete();
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest digest;
  @override
  void add(Digest data) => digest = data;
  @override
  void close() {}
}

class ArtifactMismatch implements Exception {
  const ArtifactMismatch(this.message);
  final String message;
  @override
  String toString() => 'artifact rejected: $message';
}
