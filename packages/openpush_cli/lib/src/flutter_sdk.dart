import 'dart:convert';
import 'dart:io';

import 'errors.dart';

/// The `flutter` tool the CLI drives. Patches must be built with the same
/// engine as their release, so the version is read before every build.
class FlutterSdk {
  FlutterSdk(this.executable);

  final String executable;

  static FlutterSdk fromEnvironment() => FlutterSdk(Platform.environment['OPENPUSH_FLUTTER'] ?? 'flutter');

  Future<FlutterVersion> version() async {
    final result = await Process.run(executable, ['--version', '--machine']);
    if (result.exitCode != 0) {
      throw OpenPushError('`$executable --version` failed: ${result.stderr}');
    }
    final stdoutText = result.stdout as String;
    // The tool may print upgrade notices before the JSON object.
    final json = jsonDecode(stdoutText.substring(stdoutText.indexOf('{'))) as Map<String, Object?>;
    return FlutterVersion(
      flutterVersion: json['frameworkVersion'] as String,
      engineRevision: json['engineRevision'] as String,
      frameworkRevision: json['frameworkRevision'] as String,
    );
  }

  /// Runs `flutter build apk|appbundle --release` with openpush's dart-defines, streaming output.
  Future<void> build({
    required String target,
    required Directory projectRoot,
    required Map<String, String> defines,
    required List<String> extraArgs,
  }) async {
    final args = [
      'build',
      target,
      '--release',
      for (final e in defines.entries) '--dart-define=${e.key}=${e.value}',
      ...extraArgs,
    ];
    stdout.writeln('\$ $executable ${args.join(' ')}');
    final process = await Process.start(
      executable,
      args,
      workingDirectory: projectRoot.path,
      mode: ProcessStartMode.inheritStdio,
    );
    final code = await process.exitCode;
    if (code != 0) throw OpenPushError('flutter build failed with exit code $code');
  }
}

class FlutterVersion {
  const FlutterVersion({required this.flutterVersion, required this.engineRevision, required this.frameworkRevision});
  final String flutterVersion;
  final String engineRevision;
  final String frameworkRevision;
}
