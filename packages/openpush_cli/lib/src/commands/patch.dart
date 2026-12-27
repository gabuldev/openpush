import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:args/command_runner.dart';
import 'package:crypto/crypto.dart';
import 'package:openpush_protocol/openpush_protocol.dart';
import 'package:path/path.dart' as p;

import '../build.dart';
import '../errors.dart';
import '../flutter_sdk.dart';
import '../keystore.dart';
import '../project.dart';
import '../validity.dart';

class PatchCommand extends Command<int> {
  PatchCommand() {
    addBuildOptions(argParser);
    argParser.addOption('rollout', defaultsTo: '100', help: 'Percentage of devices that take the patch.');
    addValidityOption(argParser);
  }

  @override
  String get name => 'patch';
  @override
  String get description =>
      'Build the current Dart code as a patch for the matching release and publish it. Use the same --flavor, -t and --dart-define as the release; anything after -- goes to `flutter build`.';

  @override
  Future<int> run() async {
    final project = await Project.load();
    final rollout = int.tryParse(argResults!['rollout'] as String);
    if (rollout == null || rollout < 0 || rollout > 100) throw const OpenPushError('--rollout must be 0..100');
    final channel = argResults!['channel'] as String;

    final flutter = FlutterSdk.fromEnvironment();
    final version = await flutter.version();
    final (buildName, buildNumber) = versionFrom(forwardedBuildArgs(argResults!), await project.pubspecVersion());
    final releaseId = '$buildName+$buildNumber';

    final validity = parseValidity(argResults!);
    final client = project.openRegistry();
    try {
      final release =
          await client.getRelease(project.appId, releaseId) ??
          (throw OpenPushError('no release $releaseId registered for ${project.appId}; run `openpush release` first'));
      if (release.engineRevision != version.engineRevision) {
        throw OpenPushError(
          'release $releaseId was built with Flutter ${release.flutterVersion} (engine ${release.engineRevision}),\n'
          'but the current Flutter is ${version.flutterVersion} (engine ${version.engineRevision}).\n'
          'A patch must use the exact same Flutter SDK as its release. Switch SDKs and try again.',
        );
      }

      final out = await buildAndExtract(project: project, flutter: flutter, args: argResults!, version: version);
      final missing = release.abis.where((abi) => !out.libraries.byAbi.containsKey(abi));
      if (missing.isNotEmpty) throw OpenPushError('patch build lacks ABIs the release has: ${missing.join(', ')}');

      final current = await client.getManifest(project.appId, releaseId, channel);
      final patchNumber = current == null ? 1 : (await current.verify(project.publicKey)).patchNumber + 1;
      final key = await Keystore().loadOrFail(project.appId);

      final artifacts = <String, PatchArtifact>{};
      for (final abi in release.abis) {
        final compressed = Uint8List.fromList(gzip.encode(out.libraries.byAbi[abi]!));
        stdout.writeln('uploading $abi: ${(compressed.length / 1024 / 1024).toStringAsFixed(1)} MB');
        await client.putArtifact(project.appId, releaseId, patchNumber, abi, compressed);
        artifacts[abi] = PatchArtifact(
          url: p.url.relative(
            ServerPaths.artifact(project.appId, releaseId, patchNumber, abi),
            from: p.url.dirname(ServerPaths.manifest(project.appId, releaseId, channel)),
          ),
          sha256: sha256.convert(compressed).toString(),
          size: compressed.length,
        );
      }

      final manifest = PatchManifest(
        appId: project.appId,
        releaseId: releaseId,
        engineRevision: version.engineRevision,
        flutterVersion: version.flutterVersion,
        channel: channel,
        patchNumber: patchNumber,
        rollout: rollout,
        revoked: false,
        artifacts: artifacts,
        createdAt: DateTime.now().toUtc(),
        expiresAt: DateTime.now().toUtc().add(validity),
      );
      final envelope = await SignedEnvelope.sign(manifest, key);
      await client.putManifest(project.appId, releaseId, channel, envelope);

      final record = File(p.join(project.workDir.path, 'releases', releaseId, 'patches', '$patchNumber.json'));
      await record.parent.create(recursive: true);
      await record.writeAsString(jsonEncode(manifest.toJson()));

      stdout
        ..writeln('')
        ..writeln('patch $patchNumber published on $channel for $releaseId at $rollout% rollout')
        ..writeln('devices pick it up on their next check and boot it on the following cold start.')
        ..writeln(
          'manifest valid until ${manifest.expiresAt.toIso8601String()}; run `openpush refresh` before then (e.g. from a CI cron).',
        );
      return 0;
    } finally {
      client.close();
    }
  }
}
