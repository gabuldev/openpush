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
import 'src/version.dart';

/// Runs the `openpush` command line with [args] and returns the process exit code.
///
/// Errors the user can act on are printed to stderr without a stack trace.
Future<int> runOpenPush(List<String> args) async {
  final runner =
      CommandRunner<int>('openpush', 'Open source code push for Flutter.')
        ..addCommand(InitCommand())
        ..addCommand(ReleaseCommand())
        ..addCommand(PatchCommand())
        ..addCommand(RolloutCommand())
        ..addCommand(RevokeCommand())
        ..addCommand(RefreshCommand())
        ..addCommand(ServeCommand())
        ..addCommand(CiCommand());
  runner.argParser.addFlag('version', negatable: false, help: 'Print the CLI version.');
  try {
    final parsed = runner.parse(args);
    if (parsed['version'] as bool) {
      stdout.writeln('openpush $openpushCliVersion');
      return 0;
    }
    return await runner.runCommand(parsed) ?? 0;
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
