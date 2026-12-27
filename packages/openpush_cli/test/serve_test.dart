import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:openpush_cli/src/commands/serve.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('openpush-serve'));
  tearDown(() => dir.delete(recursive: true));

  Request req(String method, String path, {String? body, Map<String, String>? headers}) =>
      Request(method, Uri.parse('http://x/$path'), body: body, headers: headers);

  test('put then get round-trips under /v1', () async {
    final handler = fileHandler(dir);
    expect(
      (await handler(req('PUT', 'v1/apps/a/releases/1/channels/stable/manifest', body: '{"x":1}'))).statusCode,
      201,
    );
    final got = await handler(req('GET', 'v1/apps/a/releases/1/channels/stable/manifest'));
    expect(got.statusCode, 200);
    expect(jsonDecode(await got.readAsString()), {'x': 1});
    expect(got.headers['content-type'], 'application/json');
  });

  test('binary body streamed as Uint8List chunks is stored intact', () async {
    final handler = fileHandler(dir);
    final bytes = List<int>.generate(70000, (i) => i % 256);
    final request = Request(
      'PUT',
      Uri.parse('http://x/v1/a/patches/1/arm64-v8a/libapp.so.gz'),
      body: Stream.fromIterable([
        Uint8List.fromList(bytes.sublist(0, 30000)),
        Uint8List.fromList(bytes.sublist(30000)),
      ]),
    );
    expect((await handler(request)).statusCode, 201);
    final got = await handler(req('GET', 'v1/a/patches/1/arm64-v8a/libapp.so.gz'));
    expect(await got.read().expand((c) => c).toList(), bytes);
  });

  test('read token guards downloads and cache headers follow the object type', () async {
    final handler = fileHandler(dir, readToken: 'r');
    await handler(req('PUT', 'v1/a/channels/stable/manifest', body: '{}'));
    await handler(req('PUT', 'v1/a/patches/1/x86_64/libapp.so.gz', body: 'gz'));
    expect((await handler(req('GET', 'v1/a/channels/stable/manifest'))).statusCode, 401);
    final auth = {'authorization': 'Bearer r'};
    final manifest = await handler(req('GET', 'v1/a/channels/stable/manifest', headers: auth));
    expect(manifest.statusCode, 200);
    expect(manifest.headers['cache-control'], 'public, max-age=60');
    final artifact = await handler(req('GET', 'v1/a/patches/1/x86_64/libapp.so.gz', headers: auth));
    expect(artifact.headers['cache-control'], contains('immutable'));
  });

  test('missing file is 404, traversal is refused, token is enforced', () async {
    final handler = fileHandler(dir, token: 's3cret');
    expect((await handler(req('GET', 'v1/nothing'))).statusCode, 404);
    expect((await handler(req('PUT', '../escape', body: 'x'))).statusCode, 403);
    expect((await handler(req('PUT', 'v1/x', body: 'x'))).statusCode, 403);
    expect((await handler(req('PUT', 'v1/x', body: 'x', headers: {'authorization': 'Bearer s3cret'}))).statusCode, 201);
  });
}
