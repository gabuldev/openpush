import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openpush/openpush.dart';

void main() {
  test('posts the event with the configured headers', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final received = <(String, String?, Map<String, Object?>)>[];
    server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map<String, Object?>;
      received.add((request.uri.path, request.headers.value('x-openpush-api-key'), body));
      request.response.statusCode = 202;
      await request.response.close();
    });
    final reporter = HttpEventReporter(
      'http://127.0.0.1:${server.port}/mobile',
      appId: 'com.example.app',
      headers: () => {'x-openpush-api-key': 'k'},
    );
    await reporter(
      PatchActivated(patchNumber: 3, releaseId: '1.0.0+1', installId: 'i-1', at: DateTime.utc(2026, 11, 15)),
    );
    reporter.close();
    await server.close();

    expect(received, hasLength(1));
    final (path, key, body) = received.single;
    expect(path, '/mobile/v1/apps/com.example.app/events');
    expect(key, 'k');
    expect(body['name'], 'openpush_patch_activated');
    expect(body['at'], '2026-11-15T00:00:00.000Z');
    expect((body['properties'] as Map)['openpush_patch_number'], 3);
  });

  test('throws on a rejected report', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.statusCode = 401;
      await request.response.close();
    });
    final reporter = HttpEventReporter('http://127.0.0.1:${server.port}', appId: 'com.example.app');
    await expectLater(
      reporter(PatchActivated(patchNumber: 1, releaseId: 'r', installId: 'i', at: DateTime.utc(2026))),
      throwsA(isA<HttpException>()),
    );
    reporter.close();
    await server.close();
  });
}
