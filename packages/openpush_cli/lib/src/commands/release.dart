import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:openpush_protocol/openpush_protocol.dart';
import 'package:path/path.dart' as p;

import '../build.dart';
import '../flutter_sdk.dart';
import '../project.dart';

class ReleaseCommand extends Command<int> {
  ReleaseCommand() {
    addBuildOptions(argParser);
    argParser.addFlag('aab', help: 'Build an Android App Bundle for Google Play instead of an APK.');
  }

  @override
  String get name => 'release';
  @override
  String get description =>
      'Build the APK you will ship to the store and register it as a release. Extra arguments go to `flutter build apk`.';

  @override
  Future<int> run() async {
    final project = await Project.load();
    final flutter = FlutterSdk.fromEnvironment();
    final version = await flutter.version();
    final aab = argResults!['aab'] as bool;
    final out = await buildAndExtract(project: project, flutter: flutter, args: argResults!, version: version, appBundle: aab);

    final release = ReleaseRecord(
      appId: project.appId,
      releaseId: out.releaseId,
      flutterVersion: version.flutterVersion,
      engineRevision: version.engineRevision,
      frameworkRevision: version.frameworkRevision,
      abis: out.libraries.byAbi.keys.toList()..sort(),
      createdAt: DateTime.now(),
    );

    // Keep the base libraries: v1 will diff patches against them.
    final dir = Directory(p.join(project.workDir.path, 'releases', out.releaseId));
    await dir.create(recursive: true);
    await File(p.join(dir.path, 'release.json')).writeAsString(jsonEncode(release.toJson()));
    for (final entry in out.libraries.byAbi.entries) {
      final file = File(p.join(dir.path, entry.key, 'libapp.so'));
      await file.parent.create(recursive: true);
      await file.writeAsBytes(entry.value);
    }

    final registry = project.openRegistry();
    try {
      await registry.putRelease(release);
    } finally {
      registry.close();
    }

    stdout
      ..writeln('')
      ..writeln('release ${out.releaseId} registered for ${project.appId} in ${registry.storage.describe()}')
      ..writeln('  flutter ${version.flutterVersion}, engine ${version.engineRevision}')
      ..writeln('  abis: ${release.abis.join(', ')}')
      ..writeln('  base libraries saved under ${dir.path}')
      ..writeln('')
      ..writeln(aab
          ? 'upload build/app/outputs/bundle/release/app-release.aab to Google Play.'
          : 'ship build/app/outputs/flutter-apk/app-release.apk.')
      ..writeln('note: `openpush patch` overwrites build outputs; ship this build before patching.');
    return 0;
  }
}
