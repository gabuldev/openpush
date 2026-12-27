import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

import '../storage/storage.dart';

/// The reference server: a directory on disk behind the v1 API.
///
/// Every `PUT` writes the request body to `<dir>/<path>`; every `GET` reads
/// it back. Nothing is interpreted, because nothing needs to be: manifests
/// are signed by the CLI and verified by devices. Set `OPENPUSH_TOKEN` (or
/// --token) to require a bearer token on writes.
class ServeCommand extends Command<int> {
  ServeCommand() {
    argParser
      ..addOption('dir', defaultsTo: '.openpush/server', help: 'Where to keep releases, patches and manifests.')
      ..addOption('port', defaultsTo: '8080')
      ..addOption('host', defaultsTo: '0.0.0.0')
      ..addOption('token', help: 'Bearer token required for PUT. Defaults to \$OPENPUSH_TOKEN; empty disables auth.')
      ..addOption(
        'read-token',
        help: 'Bearer token required for GET, to try authenticated downloads. Defaults to \$OPENPUSH_READ_TOKEN.',
      );
  }

  @override
  String get name => 'serve';
  @override
  String get description => 'Run a local openpush server backed by a directory.';

  @override
  Future<int> run() async {
    final dir = Directory(argResults!['dir'] as String).absolute;
    await dir.create(recursive: true);
    final token = argResults!['token'] as String? ?? Platform.environment['OPENPUSH_TOKEN'];
    final readToken = argResults!['read-token'] as String? ?? Platform.environment['OPENPUSH_READ_TOKEN'];
    final port = int.parse(argResults!['port'] as String);

    final handler = const Pipeline()
        .addMiddleware(logRequests())
        .addHandler(fileHandler(dir, token: token, readToken: readToken));
    final server = await shelf_io.serve(handler, argResults!['host'] as String, port);
    stdout
      ..writeln('openpush server on http://${server.address.host}:${server.port}')
      ..writeln('storing files under ${dir.path}')
      ..writeln(
        token == null || token.isEmpty
            ? 'writes are open (set OPENPUSH_TOKEN to protect them)'
            : 'writes require the bearer token',
      )
      ..writeln(readToken == null || readToken.isEmpty ? 'reads are open' : 'reads require the read bearer token');
    await ProcessSignal.sigint.watch().first;
    await server.close();
    return 0;
  }
}

Handler fileHandler(Directory dir, {String? token, String? readToken}) {
  return (Request request) async {
    final relative = p.normalize(request.url.path);
    if (relative.startsWith('..') || p.isAbsolute(relative)) return Response.forbidden('bad path');
    final file = File(p.join(dir.path, relative));

    switch (request.method) {
      case 'GET':
        if (readToken != null && readToken.isNotEmpty && request.headers['authorization'] != 'Bearer $readToken') {
          return Response(401, body: 'missing or bad read token');
        }
        if (!file.existsSync()) return Response.notFound('not found');
        final isManifest = relative.endsWith('/manifest');
        final isArtifact = relative.endsWith('.gz');
        return Response.ok(
          file.openRead(),
          headers: {
            'content-type': isManifest || relative.endsWith('.json') ? 'application/json' : 'application/octet-stream',
            'content-length': '${file.lengthSync()}',
            'cache-control':
                isManifest ? CachePolicy.manifest : (isArtifact ? CachePolicy.artifact : CachePolicy.metadata),
          },
        );
      case 'PUT':
        if (token != null && token.isNotEmpty && request.headers['authorization'] != 'Bearer $token') {
          return Response.forbidden('bad token');
        }
        if (!relative.startsWith('v1/')) return Response.forbidden('only /v1 paths are writable');
        await file.parent.create(recursive: true);
        final tmp = File('${file.path}.tmp');
        final sink = tmp.openWrite();
        await sink.addStream(request.read());
        await sink.close();
        await tmp.rename(file.path);
        return Response(201);
      default:
        return Response(405);
    }
  };
}
