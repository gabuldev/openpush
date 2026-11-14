import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:http/http.dart' as http;

import 'src/commands/ci.dart';
import 'src/commands/init.dart';
import 'src/commands/patch.dart';
import 'src/commands/release.dart';
import 'src/commands/rollout.dart';
import 'src/commands/serve.dart';
import 'src/errors.dart';

Future<int> runOpenPush(List<String> args) async {
  final runner = CommandRunner<int>('openpush', 'Open source code push for Flutter.')
    ..addCommand(InitCommand())
    ..addCommand(ReleaseCommand())
    ..addCommand(PatchCommand())
    ..addCommand(RolloutCommand())
    ..addCommand(RevokeCommand())
    ..addCommand(RefreshCommand())
    ..addCommand(ServeCommand())
    ..addCommand(CiCommand());
  try {
    return await runner.run(args) ?? 0;
  } on UsageException catch (e) {
    stderr.writeln(e);
    return 64;
  } on OpenPushError catch (e) {
    stderr.writeln('error: ${e.message}');
    return 1;
  } on http.ClientException catch (e) {
    stderr.writeln('error: network request failed: ${e.message}${e.uri == null ? '' : ' (${e.uri})'}');
    return 1;
  } on SocketException catch (e) {
    stderr.writeln('error: network request failed: ${e.message}');
    return 1;
  }
}
