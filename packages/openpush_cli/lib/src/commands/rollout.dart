import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:openpush_protocol/openpush_protocol.dart';

import '../errors.dart';
import '../keystore.dart';
import '../project.dart';
import '../validity.dart';

/// Re-signs the current manifest of a channel with a changed field.
Future<PatchManifest> _amend(
  Project project,
  String channel,
  int? patchNumber,
  Duration validity,
  PatchManifest Function(PatchManifest) change,
) async {
  final (buildName, buildNumber) = await project.pubspecVersion();
  final releaseId = '$buildName+$buildNumber';
  final client = project.openRegistry();
  try {
    final envelope = await client.getManifest(project.appId, releaseId, channel) ??
        (throw OpenPushError('no manifest on $channel for $releaseId'));
    final manifest = await envelope.verify(project.publicKey);
    if (patchNumber != null && manifest.patchNumber != patchNumber) {
      throw OpenPushError('the current manifest on $channel is patch ${manifest.patchNumber}, not $patchNumber');
    }
    final key = await Keystore().loadOrFail(project.appId);
    final updated = change(manifest).resigned(validity: validity);
    await client.putManifest(project.appId, releaseId, channel, await SignedEnvelope.sign(updated, key));
    return updated;
  } finally {
    client.close();
  }
}

class RolloutCommand extends Command<int> {
  RolloutCommand() {
    argParser.addOption('channel', defaultsTo: 'stable');
    addValidityOption(argParser);
  }

  @override
  String get name => 'rollout';
  @override
  String get description => 'Change the rollout percentage of a patch: openpush rollout <patch> <percent>';

  @override
  Future<int> run() async {
    if (argResults!.rest.length != 2) throw UsageException('expected <patch> <percent>', usage);
    final patch = int.tryParse(argResults!.rest[0]) ?? (throw UsageException('bad patch number', usage));
    final percent = int.tryParse(argResults!.rest[1]) ?? (throw UsageException('bad percent', usage));
    if (percent < 0 || percent > 100) throw UsageException('percent must be 0..100', usage);
    final project = await Project.load();
    await _amend(project, argResults!['channel'] as String, patch, parseValidity(argResults!), (m) => m.copyWith(rollout: percent));
    stdout.writeln('patch $patch now at $percent%');
    return 0;
  }
}

class RevokeCommand extends Command<int> {
  RevokeCommand() {
    argParser.addOption('channel', defaultsTo: 'stable');
    addValidityOption(argParser);
  }

  @override
  String get name => 'revoke';
  @override
  String get description => 'Revoke a patch: devices running it return to the bundled code on next start.';

  @override
  Future<int> run() async {
    if (argResults!.rest.length != 1) throw UsageException('expected <patch>', usage);
    final patch = int.tryParse(argResults!.rest[0]) ?? (throw UsageException('bad patch number', usage));
    final project = await Project.load();
    await _amend(project, argResults!['channel'] as String, patch, parseValidity(argResults!), (m) => m.copyWith(revoked: true));
    stdout.writeln('patch $patch revoked');
    return 0;
  }
}

/// Re-signs the current manifest with a new expiry and nothing else changed.
/// Run it on a schedule (CI cron) so manifests never expire on devices.
class RefreshCommand extends Command<int> {
  RefreshCommand() {
    argParser.addOption('channel', defaultsTo: 'stable');
    addValidityOption(argParser);
  }

  @override
  String get name => 'refresh';
  @override
  String get description => 'Re-sign the current manifest with a fresh expiry (run it from a scheduled CI job).';

  @override
  Future<int> run() async {
    final project = await Project.load();
    final updated = await _amend(project, argResults!['channel'] as String, null, parseValidity(argResults!), (m) => m);
    stdout.writeln('patch ${updated.patchNumber} re-signed, valid until ${updated.expiresAt.toIso8601String()}');
    return 0;
  }
}
