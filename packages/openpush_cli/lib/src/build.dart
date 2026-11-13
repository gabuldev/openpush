import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;

import 'apk.dart';
import 'flutter_sdk.dart';
import 'project.dart';

/// Options shared by `release` and `patch`: both run the same `flutter build`.
void addBuildOptions(ArgParser parser) {
  parser
    ..addOption('channel', defaultsTo: 'stable', help: 'Channel this build will ask for patches on.')
    ..addOption('apk', help: 'APK to read instead of build/app/outputs/flutter-apk/app-release.apk.')
    ..addFlag('build', defaultsTo: true, help: 'Run `flutter build`; --no-build only reads --apk.');
}

class BuildOutput {
  const BuildOutput({required this.version, required this.libraries, required this.releaseId});
  final FlutterVersion version;
  final ApkLibraries libraries;
  final String releaseId;
}

/// Runs the build with openpush's dart-defines and reads the libraries back.
Future<BuildOutput> buildAndExtract({
  required Project project,
  required FlutterSdk flutter,
  required ArgResults args,
  required FlutterVersion version,
  bool appBundle = false,
}) async {
  final (buildName, buildNumber) = _versionFrom(args.rest, await project.pubspecVersion());
  final releaseId = '$buildName+$buildNumber';

  if (args['build'] as bool) {
    await flutter.build(
      target: appBundle ? 'appbundle' : 'apk',
      projectRoot: project.root,
      defines: {
        'OPENPUSH_DOWNLOAD_URL': project.downloadUrl,
        'OPENPUSH_PUBLIC_KEY': project.publicKey,
        'OPENPUSH_ENGINE_REVISION': version.engineRevision,
        'OPENPUSH_CHANNEL': args['channel'] as String,
      },
      extraArgs: args.rest,
    );
  }
  final defaultOutput = appBundle
      ? p.join(project.root.path, 'build', 'app', 'outputs', 'bundle', 'release', 'app-release.aab')
      : p.join(project.root.path, 'build', 'app', 'outputs', 'flutter-apk', 'app-release.apk');
  final apk = File(args['apk'] as String? ?? defaultOutput);
  return BuildOutput(version: version, libraries: await ApkLibraries.read(apk), releaseId: releaseId);
}

/// Honors `--build-name` / `--build-number` when forwarded to flutter.
(String, String) _versionFrom(List<String> extraArgs, (String, String) fromPubspec) {
  String? pick(String flag) {
    for (var i = 0; i < extraArgs.length; i++) {
      if (extraArgs[i] == flag && i + 1 < extraArgs.length) return extraArgs[i + 1];
      if (extraArgs[i].startsWith('$flag=')) return extraArgs[i].substring(flag.length + 1);
    }
    return null;
  }

  return (pick('--build-name') ?? fromPubspec.$1, pick('--build-number') ?? fromPubspec.$2);
}
