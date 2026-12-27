/// Something that happened to a patch on this device, for your analytics.
///
/// Every event has a stable [name] and flat [properties] (strings and ints
/// only), so forwarding is one line:
///
/// ```dart
/// OpenPush.initialize(onEvent: (e) => Posthog().capture(eventName: e.name, properties: e.properties));
/// ```
///
/// Events recorded by the native side while Dart was not running (a patch
/// dropped after crashing on boot) are delivered on the next start. Delivery
/// is at-least-once: an event is marked delivered only after [onEvent]
/// returns, so a crash inside your handler may repeat it.
sealed class OpenPushEvent {
  const OpenPushEvent({required this.releaseId, required this.installId, required this.at});

  final String releaseId;
  final String installId;
  final DateTime at;

  String get name;

  Map<String, Object> get extra => const {};

  Map<String, Object> get properties => {'openpush_release_id': releaseId, 'openpush_install_id': installId, ...extra};

  @override
  String toString() => '$name $properties';
}

/// A patch was downloaded, verified and will boot on the next cold start.
class PatchDownloaded extends OpenPushEvent {
  const PatchDownloaded({
    required this.patchNumber,
    required super.releaseId,
    required super.installId,
    required super.at,
  });
  final int patchNumber;
  @override
  String get name => 'openpush_patch_downloaded';
  @override
  Map<String, Object> get extra => {'openpush_patch_number': patchNumber};
}

/// A patch booted and reported healthy: the update reached this device.
class PatchActivated extends OpenPushEvent {
  const PatchActivated({
    required this.patchNumber,
    required super.releaseId,
    required super.installId,
    required super.at,
  });
  final int patchNumber;
  @override
  String get name => 'openpush_patch_activated';
  @override
  Map<String, Object> get extra => {'openpush_patch_number': patchNumber};
}

/// A patch was removed: it crashed on boot, was revoked, or the app asked.
class PatchRolledBack extends OpenPushEvent {
  const PatchRolledBack({
    required this.patchNumber,
    required this.reason,
    required super.releaseId,
    required super.installId,
    required super.at,
  });
  final int patchNumber;
  final String reason;
  @override
  String get name => 'openpush_patch_rolled_back';
  @override
  Map<String, Object> get extra => {'openpush_patch_number': patchNumber, 'openpush_reason': reason};
}

/// Checking for or downloading a patch failed. The app keeps running what it has.
class PatchCheckFailed extends OpenPushEvent {
  const PatchCheckFailed({required this.error, required super.releaseId, required super.installId, required super.at});
  final String error;
  @override
  String get name => 'openpush_check_failed';
  @override
  Map<String, Object> get extra => {'openpush_error': error};
}
