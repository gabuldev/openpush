import 'state.dart';

/// What the plugin is doing right now; observe through [OpenPush.status].
sealed class OpenPushStatus {
  const OpenPushStatus();
}

/// Nothing in flight.
class Idle extends OpenPushStatus {
  const Idle();
}

/// Config has no server, key or engine revision; the plugin does nothing.
class Disabled extends OpenPushStatus {
  const Disabled(this.reason);
  final String reason;
}

class Checking extends OpenPushStatus {
  const Checking();
}

class Downloading extends OpenPushStatus {
  const Downloading({required this.patchNumber, required this.received, required this.total});
  final int patchNumber;
  final int received;
  final int total;
  double get progress => total == 0 ? 0 : received / total;
}

/// A patch is on disk and will boot on the next cold start.
class Staged extends OpenPushStatus {
  const Staged(this.patch);
  final PatchInfo patch;
}

/// The server has nothing newer for this device.
class UpToDate extends OpenPushStatus {
  const UpToDate();
}

/// The latest patch does not apply to this device, and why.
class NotApplicable extends OpenPushStatus {
  const NotApplicable(this.reason);
  final String reason;
}

class Failed extends OpenPushStatus {
  const Failed(this.error);
  final Object error;
}
