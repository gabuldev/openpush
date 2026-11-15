import 'dart:async';
import 'dart:io';

import 'package:openpush_cli/storage.dart' show OpenPushError;
import 'package:openpush_server/openpush_server.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

Future<void> main(List<String> args) async {
  if (args.firstOrNull == 'healthcheck') exit(await _healthcheck());

  final ServerConfig config;
  final OpenPushServer server;
  try {
    config = ServerConfig.fromEnvironment();
    server = buildServer(config);
  } on ConfigError catch (e) {
    stderr.writeln('openpush-server: $e');
    exit(78); // EX_CONFIG
  } on OpenPushError catch (e) {
    stderr.writeln('openpush-server: ${e.message}');
    exit(78);
  }

  final handler = const Pipeline().addMiddleware(_log).addHandler(server.handler);
  final http = await shelf_io.serve(handler, config.host, config.port);
  http.autoCompress = false; // artifacts are already gzip

  stdout
    ..writeln('openpush-server listening on ${config.host}:${http.port}')
    ..writeln('  storage:        ${server.store.describe()}')
    ..writeln('  download auth:  ${server.downloadAuth.describe()}')
    ..writeln('  apps:           ${config.allowedApps.isEmpty ? 'any' : config.allowedApps.join(', ')}')
    ..writeln(
      '  events:         ${[if (config.logEvents) 'log', if (config.posthogApiKey != null) 'posthog'].join(' + ').ifEmpty('off')}',
    );
  if (config.downloadAuth == DownloadAuthKind.none) {
    stdout.writeln(
      '  note: downloads are open. Patches are still signed, so nobody can alter them, '
      'but anyone with a URL can read them. Set OPENPUSH_DOWNLOAD_AUTH to restrict.',
    );
  }

  final done = Completer<void>();
  for (final signal in [ProcessSignal.sigint, ProcessSignal.sigterm]) {
    signal.watch().listen((_) {
      if (!done.isCompleted) done.complete();
    });
  }
  await done.future;
  stdout.writeln('shutting down');
  await http.close();
  await server.events?.close();
  exit(0);
}

/// For Docker's HEALTHCHECK: the image has no shell or curl.
Future<int> _healthcheck() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
  try {
    final port = Platform.environment['PORT'] ?? '8080';
    final response = await (await client.getUrl(Uri.parse('http://127.0.0.1:$port/healthz'))).close();
    await response.drain<void>();
    return response.statusCode == 200 ? 0 : 1;
  } catch (_) {
    return 1;
  } finally {
    client.close(force: true);
  }
}

/// One line per request, without query strings or headers (tokens live there).
Handler _log(Handler inner) => (request) async {
  final watch = Stopwatch()..start();
  final response = await inner(request);
  if (request.url.path != 'healthz') {
    stdout.writeln(
      '${DateTime.now().toUtc().toIso8601String()} ${request.method} /${request.url.path} '
      '${response.statusCode} ${watch.elapsedMilliseconds}ms',
    );
  }
  return response;
};

extension on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}
