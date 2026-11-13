import 'package:flutter/services.dart';

import 'state.dart';

/// Facts about the running app that only the native side knows.
class NativeInfo {
  const NativeInfo({
    required this.applicationId,
    required this.releaseId,
    required this.abi,
    required this.tmpDir,
    required this.state,
  });

  final String applicationId;
  final String releaseId;
  final String abi;
  final String tmpDir;
  final PatchState state;
}

/// Thin wrapper over the `dev.openpush/openpush` method channel.
class OpenPushNative {
  const OpenPushNative();

  static const _channel = MethodChannel('dev.openpush/openpush');

  Future<NativeInfo> getInfo() async {
    final map = (await _channel.invokeMapMethod<String, Object?>('getInfo'))!;
    return NativeInfo(
      applicationId: map['application_id'] as String,
      releaseId: map['release_id'] as String,
      abi: map['abi'] as String,
      tmpDir: map['tmp_dir'] as String,
      state: PatchState.fromJsonString(map['state'] as String),
    );
  }

  Future<PatchState> getState() async =>
      PatchState.fromJsonString((await _channel.invokeMethod<String>('getState'))!);

  Future<PatchState> markBootSuccessful() async =>
      PatchState.fromJsonString((await _channel.invokeMethod<String>('markBootSuccessful'))!);

  Future<PatchState> stagePatch({required int patchNumber, required String releaseId, required String path}) async =>
      PatchState.fromJsonString((await _channel.invokeMethod<String>('stagePatch', {
        'patch_number': patchNumber,
        'release_id': releaseId,
        'path': path,
      }))!);

  Future<PatchState> ackEvents(int seq) async =>
      PatchState.fromJsonString((await _channel.invokeMethod<String>('ackEvents', {'seq': seq}))!);

  Future<PatchState> rollback({int? patchNumber, required String reason}) async =>
      PatchState.fromJsonString((await _channel.invokeMethod<String>('rollback', {
        'patch_number': patchNumber,
        'reason': reason,
      }))!);
}
