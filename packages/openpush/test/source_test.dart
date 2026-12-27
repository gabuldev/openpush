import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openpush/openpush.dart';
import 'package:openpush/src/downloader.dart';

const request = PatchRequest(
  appId: 'com.x',
  releaseId: '1.0.0+1',
  channel: 'stable',
  abi: 'arm64-v8a',
  installId: 'install-1',
  currentPatch: 3,
);

void main() {
  late HttpServer api; // the customer's backend
  late HttpServer bucket; // a different origin, like a presigned S3 URL
  final apiHeaders = <String, String?>{};
  final bucketHeaders = <String, String?>{};
  final payload = gzip.encode(List.generate(5000, (i) => i % 251));

  setUp(() async {
    bucket = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    bucket.listen((r) {
      bucketHeaders['authorization'] = r.headers.value('authorization');
      bucketHeaders['x-openpush-install-id'] = r.headers.value('x-openpush-install-id');
      r.response
        ..contentLength = payload.length
        ..add(payload)
        ..close();
    });
    api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    api.listen((r) {
      apiHeaders['authorization'] = r.headers.value('authorization');
      apiHeaders['x-openpush-install-id'] = r.headers.value('x-openpush-install-id');
      apiHeaders['x-openpush-current-patch'] = r.headers.value('x-openpush-current-patch');
      apiHeaders['path'] = r.uri.path;
      if (r.headers.value('authorization') != 'Bearer user-token') {
        r.response
          ..statusCode = 401
          ..close();
      } else if (r.uri.path.endsWith('/manifest')) {
        r.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'payload': 'p', 'signature': 's'}))
          ..close();
      } else {
        r.response
          ..statusCode = 302
          ..headers.set('location', 'http://127.0.0.1:${bucket.port}/signed?X-Amz-Signature=abc')
          ..close();
      }
    });
  });

  tearDown(() async {
    await api.close(force: true);
    await bucket.close(force: true);
  });

  test('manifest request carries auth and device headers under the base path', () async {
    final source = HttpPatchSource(
      'http://127.0.0.1:${api.port}/mobile/',
      headers: () async => {'authorization': 'Bearer user-token'},
    );
    final envelope = await source.fetchManifest(request);
    expect(envelope!.payload, 'p');
    expect(apiHeaders['path'], '/mobile/v1/apps/com.x/releases/1.0.0%2B1/channels/stable/manifest');
    expect(apiHeaders['x-openpush-install-id'], 'install-1');
    expect(apiHeaders['x-openpush-current-patch'], '3');
  });

  test('without auth the backend refuses and the source throws', () async {
    final source = HttpPatchSource('http://127.0.0.1:${api.port}');
    expect(source.fetchManifest(request), throwsA(isA<HttpException>()));
  });

  test('redirect to another origin drops the bearer token and device headers', () async {
    final source = HttpPatchSource(
      'http://127.0.0.1:${api.port}/mobile',
      headers: () => {'authorization': 'Bearer user-token'},
    );
    final artifact = PatchArtifact(
      url: '../patches/1/arm64-v8a/libapp.so.gz',
      sha256: sha256.convert(payload).toString(),
      size: payload.length,
    );
    final download = await source.openArtifact(request, artifact);
    final dir = await Directory.systemTemp.createTemp('openpush');
    final out = File('${dir.path}/libapp.so');
    await saveVerifiedArtifact(download: download, artifact: artifact, destination: out);

    expect(apiHeaders['authorization'], 'Bearer user-token');
    expect(bucketHeaders['authorization'], isNull);
    expect(bucketHeaders['x-openpush-install-id'], isNull);
    expect(await out.readAsBytes(), List.generate(5000, (i) => i % 251));
    await dir.delete(recursive: true);
  });

  test('a tampered artifact is rejected and nothing is written', () async {
    final source = HttpPatchSource(
      'http://127.0.0.1:${api.port}',
      headers: () => {'authorization': 'Bearer user-token'},
    );
    final artifact = PatchArtifact(url: 'x.gz', sha256: '00' * 32, size: payload.length);
    final dir = await Directory.systemTemp.createTemp('openpush');
    final out = File('${dir.path}/libapp.so');
    await expectLater(
      saveVerifiedArtifact(
        download: await source.openArtifact(request, artifact),
        artifact: artifact,
        destination: out,
      ),
      throwsA(isA<ArtifactMismatch>()),
    );
    expect(out.existsSync(), isFalse);
    expect(dir.listSync(), isEmpty);
    await dir.delete(recursive: true);
  });
}
