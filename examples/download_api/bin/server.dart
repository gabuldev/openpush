// Reference implementation of the openpush download contract
// (docs/DOWNLOAD_API.md), the way it would live inside an existing backend.
//
//   GET /mobile/v1/apps/<app>/releases/<release>/channels/<channel>/manifest
//       → the signed manifest, read from the private bucket
//   GET /mobile/v1/apps/<app>/releases/<release>/patches/<n>/<abi>/libapp.so.gz
//       → 302 to a presigned URL that expires in a few minutes
//
// Authentication is whatever the backend already uses; here, a bearer token.
// The bucket stays private: devices never get bucket credentials and never
// see a permanent URL.
//
//   OPENPUSH_S3_BUCKET=openpush OPENPUSH_S3_ENDPOINT=http://127.0.0.1:9000 \
//   OPENPUSH_S3_ACCESS_KEY_ID=... OPENPUSH_S3_SECRET_ACCESS_KEY=... \
//   API_TOKEN=demo-user-token dart run bin/server.dart
import 'dart:convert';
import 'dart:io';

import 'package:openpush_cli/storage.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

Future<void> main() async {
  final env = Platform.environment;
  final endpoint = env['OPENPUSH_S3_ENDPOINT'];
  final s3 = S3Storage(
    bucket: env['OPENPUSH_S3_BUCKET'] ?? 'openpush',
    region: env['OPENPUSH_S3_REGION'] ?? 'us-east-1',
    endpoint: endpoint == null ? null : Uri.parse(endpoint),
    credentials: S3Credentials.fromEnvironment(),
  );
  final token = env['API_TOKEN'] ?? 'demo-user-token';
  final port = int.parse(env['PORT'] ?? '8081');

  final manifestRoute = RegExp(
    r'^mobile/(v1/apps/[^/]+/releases/[^/]+/channels/[^/]+/manifest)$',
  );
  final artifactRoute = RegExp(
    r'^mobile/(v1/apps/[^/]+/releases/[^/]+/patches/\d+/[a-z0-9_-]+/libapp\.so\.gz)$',
  );

  Future<Response> handler(Request request) async {
    // 1. Your authentication. Anything works: sessions, JWT, API keys...
    if (request.headers['authorization'] != 'Bearer $token') {
      return Response(401, body: 'unauthorized');
    }
    // 2. Optional: your own targeting, using the device headers.
    final installId = request.headers['x-openpush-install-id'];
    stdout.writeln(
      '${request.method} /${request.url.path} install=$installId patch=${request.headers['x-openpush-current-patch']}',
    );

    final path = request.url.path;
    final manifest = manifestRoute.firstMatch(path);
    if (manifest != null) {
      final bytes = await s3.get('/${manifest.group(1)}');
      if (bytes == null) return Response.notFound('no patch');
      // Pass the signed envelope through unchanged: devices verify the signature.
      return Response.ok(
        bytes,
        headers: {
          'content-type': 'application/json',
          'cache-control': 'private, max-age=60',
        },
      );
    }
    final artifact = artifactRoute.firstMatch(path);
    if (artifact != null) {
      return Response.found(
        s3
            .presignGet(
              '/${artifact.group(1)}',
              expires: const Duration(minutes: 5),
            )
            .toString(),
      );
    }
    return Response.notFound(jsonEncode({'error': 'not found'}));
  }

  final server = await shelf_io.serve(
    const Pipeline().addHandler(handler),
    InternetAddress.anyIPv4,
    port,
  );
  stdout.writeln(
    'download API on http://${server.address.host}:${server.port}/mobile (bucket ${s3.describe()})',
  );
}
