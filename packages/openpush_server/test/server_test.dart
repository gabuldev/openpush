import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openpush_cli/storage.dart';
import 'package:openpush_protocol/openpush_protocol.dart';
import 'package:openpush_server/openpush_server.dart';
import 'package:pointycastle/export.dart' as pc;
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

const uploadToken = 'ci-token-0123456789abcdef';
const app = 'com.example.app';
const releasePath = '/v1/apps/$app/releases/1.0.0%2B1';

class MemorySink implements EventSink {
  final events = <DeviceEvent>[];
  @override
  Future<void> add(List<DeviceEvent> e) async => events.addAll(e);
  @override
  Future<void> close() async {}
}

void main() {
  late Directory dir;
  late MemorySink sink;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('openpush_server_test');
    sink = MemorySink();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Handler serverWith(DownloadAuth auth, {Set<String> apps = const {}}) =>
      OpenPushServer(
        store: DiskStore(dir.path),
        uploadToken: uploadToken,
        downloadAuth: auth,
        events: sink,
        allowedApps: apps,
      ).handler;

  Future<Response> send(Handler h, String method, String path, {Object? body, Map<String, String>? headers}) async =>
      await h(Request(method, Uri.parse('http://localhost$path'), body: body, headers: headers));

  Map<String, String> ci() => {'authorization': 'Bearer $uploadToken'};

  Future<String> signedManifest() async {
    final keys = await OpenPushKeyPair.generate();
    final envelope = await SignedEnvelope.sign(
      PatchManifest(
        appId: app,
        releaseId: '1.0.0+1',
        engineRevision: 'e',
        flutterVersion: '3.47.9',
        channel: 'stable',
        patchNumber: 1,
        rollout: 100,
        revoked: false,
        artifacts: const {},
        createdAt: DateTime.utc(2026, 11, 15),
        expiresAt: DateTime.utc(2026, 12, 15),
      ),
      keys,
    );
    return jsonEncode(envelope.toJson());
  }

  Future<void> publish(Handler h) async {
    expect(
      (await send(h, 'PUT', '$releasePath/release.json', body: '{"app_id":"$app"}', headers: ci())).statusCode,
      201,
    );
    expect(
      (await send(
        h,
        'PUT',
        '$releasePath/channels/stable/manifest',
        body: await signedManifest(),
        headers: ci(),
      )).statusCode,
      201,
    );
    expect(
      (await send(
        h,
        'PUT',
        '$releasePath/patches/1/arm64-v8a/libapp.so.gz',
        body: gzip.encode([1, 2, 3]),
        headers: ci(),
      )).statusCode,
      201,
    );
  }

  group('uploads', () {
    test('need the upload token', () async {
      final h = serverWith(const NoDownloadAuth());
      expect((await send(h, 'PUT', '$releasePath/release.json', body: '{}')).statusCode, 401);
      expect(
        (await send(
          h,
          'PUT',
          '$releasePath/release.json',
          body: '{}',
          headers: {'authorization': 'Bearer nope'},
        )).statusCode,
        401,
      );
    });

    test('store the release id decoded, like S3', () async {
      final h = serverWith(const NoDownloadAuth());
      await publish(h);
      expect(File('${dir.path}/v1/apps/$app/releases/1.0.0+1/release.json').existsSync(), isTrue);
    });

    test('CI reads records back; devices cannot', () async {
      final h = serverWith(const NoDownloadAuth());
      await publish(h);
      final asCi = await send(h, 'GET', '$releasePath/release.json', headers: ci());
      expect(asCi.statusCode, 200);
      expect(await asCi.readAsString(), contains(app));
      expect((await send(h, 'GET', '$releasePath/release.json')).statusCode, 404);
    });

    test('reject artifacts that are not gzip and manifests that are not envelopes', () async {
      final h = serverWith(const NoDownloadAuth());
      expect(
        (await send(
          h,
          'PUT',
          '$releasePath/patches/1/arm64-v8a/libapp.so.gz',
          body: 'hello',
          headers: ci(),
        )).statusCode,
        400,
      );
      expect(
        (await send(h, 'PUT', '$releasePath/channels/stable/manifest', body: '{"x":1}', headers: ci())).statusCode,
        400,
      );
    });

    test('reject paths outside the layout and traversal', () async {
      final h = serverWith(const NoDownloadAuth());
      expect((await send(h, 'PUT', '/v1/apps/$app/other.txt', body: 'x', headers: ci())).statusCode, 404);
      // Dot segments are normalized away before routing; encoded slashes reach the store and are refused.
      expect(
        (await send(h, 'PUT', '/v1/apps/$app/releases/%2E%2E/release.json', body: '{}', headers: ci())).statusCode,
        404,
      );
      expect(
        (await send(
          h,
          'PUT',
          '/v1/apps/$app/releases/x%2F..%2F..%2F..%2Fescape/release.json',
          body: '{}',
          headers: ci(),
        )).statusCode,
        400,
      );
      expect(File('${dir.path}/v1/escape/release.json').existsSync(), isFalse);
      expect(Directory('${dir.path}/v1/apps/$app').existsSync(), isFalse);
    });

    test('enforce the app allowlist', () async {
      final h = serverWith(const NoDownloadAuth(), apps: {'com.other.app'});
      expect((await send(h, 'PUT', '$releasePath/release.json', body: '{}', headers: ci())).statusCode, 404);
    });
  });

  group('downloads', () {
    test('open: manifest and artifact', () async {
      final h = serverWith(const NoDownloadAuth());
      await publish(h);
      final manifest = await send(h, 'GET', '$releasePath/channels/stable/manifest');
      expect(manifest.statusCode, 200);
      expect(manifest.headers['cache-control'], 'private, max-age=60');
      SignedEnvelope.fromJson(jsonDecode(await manifest.readAsString()) as Map<String, Object?>);
      final artifact = await send(h, 'GET', '$releasePath/patches/1/arm64-v8a/libapp.so.gz');
      expect(gzip.decode(await artifact.read().expand((b) => b).toList()), [1, 2, 3]);
      expect((await send(h, 'GET', '$releasePath/channels/beta/manifest')).statusCode, 404);
    });

    test('api-key: header or bearer', () async {
      final h = serverWith(ApiKeyDownloadAuth({'k1', 'k2'}));
      await publish(h);
      final path = '$releasePath/channels/stable/manifest';
      expect((await send(h, 'GET', path)).statusCode, 401);
      expect((await send(h, 'GET', path, headers: {'x-openpush-api-key': 'wrong'})).statusCode, 401);
      expect((await send(h, 'GET', path, headers: {'x-openpush-api-key': 'k2'})).statusCode, 200);
      expect((await send(h, 'GET', path, headers: {'authorization': 'Bearer k1'})).statusCode, 200);
    });

    group('jwt (shared secret)', () {
      const secret = 'a-shared-secret-of-sufficient-length';
      final path = '$releasePath/channels/stable/manifest';
      String token({
        Map<String, Object> claims = const {},
        Duration exp = const Duration(minutes: 5),
        String key = secret,
      }) => JWT({'sub': 'user-1', ...claims}).sign(SecretKey(key), expiresIn: exp);

      test('accepts a valid token, rejects bad ones', () async {
        final h = serverWith(JwtDownloadAuth.secret(secret, issuer: 'me', audience: 'app'));
        await publish(h);
        Future<int> get(String t) async =>
            (await send(h, 'GET', path, headers: {'authorization': 'Bearer $t'})).statusCode;
        expect(await get(token(claims: {'iss': 'me', 'aud': 'app'})), 200);
        expect(await get(token(claims: {'iss': 'other', 'aud': 'app'})), 401);
        expect(await get(token(claims: {'iss': 'me', 'aud': 'other'})), 401);
        expect(await get(token(claims: {'iss': 'me', 'aud': 'app'}, key: 'another-secret-entirely-xxxxxxxx')), 401);
        expect(await get(token(claims: {'iss': 'me', 'aud': 'app'}, exp: const Duration(seconds: -5))), 401);
        expect((await send(h, 'GET', path)).statusCode, 401);
      });

      test('requires exp and refuses alg none', () async {
        final h = serverWith(JwtDownloadAuth.secret(secret));
        await publish(h);
        final noExp = JWT({'sub': 'x'}).sign(SecretKey(secret));
        expect((await send(h, 'GET', path, headers: {'authorization': 'Bearer $noExp'})).statusCode, 401);
        String b64(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
        final none = '${b64({'alg': 'none', 'typ': 'JWT'})}.${b64({'sub': 'x', 'exp': 9999999999})}.';
        expect((await send(h, 'GET', path, headers: {'authorization': 'Bearer $none'})).statusCode, 401);
      });
    });

    test('jwt (JWKS): verifies ES256 by kid, refetches on rotation, refuses HS256', () async {
      final (privateA, jwkA) = _ecKey('key-a');
      final (privateB, jwkB) = _ecKey('key-b');
      var published = [jwkA];
      var fetches = 0;
      final client = MockClient((request) async {
        fetches++;
        return http.Response(jsonEncode({'keys': published}), 200);
      });
      var now = DateTime.now();
      final auth = JwtDownloadAuth.jwks(Uri.parse('https://idp.example/jwks'), client: client, clock: () => now);
      final h = serverWith(auth);
      await publish(h);
      final path = '$releasePath/channels/stable/manifest';
      String sign(ECPrivateKey key, String kid) => JWT(
        {'sub': 'u'},
        header: {'kid': kid},
      ).sign(key, algorithm: JWTAlgorithm.ES256, expiresIn: const Duration(minutes: 5));
      Future<int> get(String t) async =>
          (await send(h, 'GET', path, headers: {'authorization': 'Bearer $t'})).statusCode;

      expect(await get(sign(privateA, 'key-a')), 200);
      expect(fetches, 1);
      expect(await get(sign(privateA, 'key-a')), 200);
      expect(fetches, 1, reason: 'cached');

      // The provider rotates to key-b. Unknown kids refetch, rate limited.
      published = [jwkA, jwkB];
      now = now.add(const Duration(minutes: 1));
      expect(await get(sign(privateB, 'key-b')), 200);
      expect(fetches, 2);

      // HS256 signed with the public key material must not pass.
      final hs = JWT(
        {'sub': 'u'},
        header: {'kid': 'key-a'},
      ).sign(SecretKey(jsonEncode(jwkA)), algorithm: JWTAlgorithm.HS256, expiresIn: const Duration(minutes: 5));
      expect(await get(hs), 401);
    });

    test('auth also guards events', () async {
      final h = serverWith(ApiKeyDownloadAuth({'k'}));
      final body = jsonEncode({'name': 'openpush_patch_activated', 'properties': {}});
      expect((await send(h, 'POST', '/v1/apps/$app/events', body: body)).statusCode, 401);
    });
  });

  group('events', () {
    test('accepted one at a time or in a batch', () async {
      final h = serverWith(const NoDownloadAuth());
      final one = {
        'name': 'openpush_patch_activated',
        'at': '2026-11-15T10:00:00Z',
        'properties': {'openpush_install_id': 'i-1', 'openpush_patch_number': 3},
      };
      expect((await send(h, 'POST', '/v1/apps/$app/events', body: jsonEncode(one))).statusCode, 202);
      expect(
        (await send(
          h,
          'POST',
          '/v1/apps/$app/events',
          body: jsonEncode({
            'events': [one, one],
          }),
        )).statusCode,
        202,
      );
      expect(sink.events, hasLength(3));
      expect(sink.events.first.installId, 'i-1');
      expect(sink.events.first.appId, app);
    });

    test('rejects junk', () async {
      final h = serverWith(const NoDownloadAuth());
      Future<int> post(Object body) async =>
          (await send(h, 'POST', '/v1/apps/$app/events', body: jsonEncode(body))).statusCode;
      expect(await post({'name': 'drop table', 'properties': {}}), 400);
      expect(
        await post({
          'name': 'openpush_x',
          'properties': {
            'nested': {'a': 1},
          },
        }),
        400,
      );
      expect(await post({'name': 'openpush_x'}), 400);
      expect(sink.events, isEmpty);
    });
  });

  test('S3 store redirects artifacts to a presigned URL', () async {
    final s3 = S3Storage(
      bucket: 'b',
      region: 'us-east-1',
      endpoint: Uri.parse('http://minio:9000'),
      credentials: const S3Credentials(accessKeyId: 'id', secretAccessKey: 'secret'),
    );
    final h =
        OpenPushServer(store: S3Store(s3), uploadToken: uploadToken, downloadAuth: const NoDownloadAuth()).handler;
    final response = await send(h, 'GET', '$releasePath/patches/1/arm64-v8a/libapp.so.gz');
    expect(response.statusCode, 302);
    final location = Uri.parse(response.headers['location']!);
    expect(location.path, '/b/v1/apps/$app/releases/1.0.0%2B1/patches/1/arm64-v8a/libapp.so.gz');
    expect(location.queryParameters['X-Amz-Expires'], '300');
    expect(location.queryParameters, contains('X-Amz-Signature'));
  });

  test('config refuses to start without an upload token or with half an auth setup', () {
    expect(() => ServerConfig.fromEnvironment({}), throwsA(isA<ConfigError>()));
    expect(() => ServerConfig.fromEnvironment({'OPENPUSH_UPLOAD_TOKEN': 'short'}), throwsA(isA<ConfigError>()));
    final base = {'OPENPUSH_UPLOAD_TOKEN': uploadToken};
    expect(
      () => ServerConfig.fromEnvironment({...base, 'OPENPUSH_DOWNLOAD_AUTH': 'api-key'}),
      throwsA(isA<ConfigError>()),
    );
    expect(() => ServerConfig.fromEnvironment({...base, 'OPENPUSH_DOWNLOAD_AUTH': 'jwt'}), throwsA(isA<ConfigError>()));
    expect(
      () => ServerConfig.fromEnvironment({
        ...base,
        'OPENPUSH_DOWNLOAD_AUTH': 'jwt',
        'OPENPUSH_JWT_JWKS_URL': 'http://idp.example/jwks',
      }),
      throwsA(isA<ConfigError>()),
    );
    expect(ServerConfig.fromEnvironment(base).downloadAuth, DownloadAuthKind.none);
  });
}

/// A P-256 key pair: the signing key and its public JWK.
(ECPrivateKey, Map<String, dynamic>) _ecKey(String kid) {
  final domain = pc.ECDomainParameters('prime256v1');
  final random = Random.secure();
  final seed =
      pc.FortunaRandom()..seed(pc.KeyParameter(Uint8List.fromList(List.generate(32, (_) => random.nextInt(256)))));
  final generator = pc.ECKeyGenerator()..init(pc.ParametersWithRandom(pc.ECKeyGeneratorParameters(domain), seed));
  final pair = generator.generateKeyPair();
  final private = ECPrivateKey.raw(pair.privateKey);
  final public = ECPublicKey.raw(pair.publicKey);
  return (private, {...public.toJWK(keyID: kid), 'use': 'sig', 'alg': 'ES256'});
}
