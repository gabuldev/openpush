import 'dart:convert';

/// One installed patch as recorded by the Android side.
class PatchInfo {
  const PatchInfo({required this.patchNumber, required this.releaseId});

  final int patchNumber;
  final String releaseId;

  factory PatchInfo.fromJson(Map<String, Object?> json) => PatchInfo(
        patchNumber: json['patch_number'] as int,
        releaseId: json['release_id'] as String,
      );

  @override
  String toString() => 'patch $patchNumber ($releaseId)';
}

/// Something the native side did to a patch: `staged`, `activated`, `dropped`.
class PatchEvent {
  const PatchEvent({
    required this.type,
    required this.patchNumber,
    required this.detail,
    required this.at,
    this.seq = 0,
    this.releaseId = '',
  });

  final int seq;
  final String releaseId;
  final String type;
  final int patchNumber;
  final String detail;
  final DateTime at;

  factory PatchEvent.fromJson(Map<String, Object?> json) => PatchEvent(
        type: json['type'] as String,
        patchNumber: json['patch_number'] as int,
        detail: (json['detail'] as String?) ?? '',
        at: DateTime.fromMillisecondsSinceEpoch(json['at'] as int),
        seq: (json['seq'] as int?) ?? 0,
        releaseId: (json['release_id'] as String?) ?? '',
      );
}

/// Mirror of `<filesDir>/openpush/state.json`.
class PatchState {
  const PatchState({
    required this.installId,
    required this.active,
    required this.staged,
    required this.booting,
    required this.bootAttempts,
    required this.bootFailures,
    required this.events,
    this.badPatches = const [],
    this.reportedSeq = 0,
  });

  /// Highest event [PatchEvent.seq] already delivered to the app.
  final int reportedSeq;

  final String installId;

  /// Patches this device dropped and will never stage again.
  final List<PatchInfo> badPatches;

  bool isBad(int patchNumber, String releaseId) =>
      badPatches.any((p) => p.patchNumber == patchNumber && p.releaseId == releaseId);

  /// Patch that booted at least once and was confirmed healthy.
  final PatchInfo? active;

  /// Patch downloaded and verified, waiting for the next cold start.
  final PatchInfo? staged;

  /// Patch the engine loaded in this process, if any.
  final PatchInfo? booting;
  final int bootAttempts;
  final int bootFailures;
  final List<PatchEvent> events;

  /// Patch currently running in this process (null = bundled code).
  PatchInfo? get running => booting;

  factory PatchState.fromJsonString(String json) => PatchState.fromJson(jsonDecode(json) as Map<String, Object?>);

  factory PatchState.fromJson(Map<String, Object?> json) {
    PatchInfo? patch(String key) {
      final value = json[key];
      return value is Map<String, Object?> ? PatchInfo.fromJson(value) : null;
    }

    return PatchState(
      installId: json['install_id'] as String,
      active: patch('active'),
      staged: patch('staged'),
      booting: patch('booting'),
      bootAttempts: (json['boot_attempts'] as int?) ?? 0,
      bootFailures: (json['boot_failures'] as int?) ?? 0,
      events: ((json['events'] as List?) ?? const [])
          .cast<Map<String, Object?>>()
          .map(PatchEvent.fromJson)
          .toList(),
      reportedSeq: (json['reported_seq'] as int?) ?? 0,
      badPatches: ((json['bad_patches'] as List?) ?? const [])
          .cast<Map<String, Object?>>()
          .map(PatchInfo.fromJson)
          .toList(),
    );
  }
}
