import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:openpush_protocol/openpush_protocol.dart';

import 'config.dart';
import 'downloader.dart';
import 'events.dart';
import 'native.dart';
import 'source.dart';
import 'state.dart';
import 'status.dart';

/// Entry point of the plugin.
///
/// ```dart
/// await OpenPush.initialize(
///   source: HttpPatchSource(
///     'https://api.example.com/mobile',
///     headers: () async => {'authorization': 'Bearer ${await auth.token()}'},
///   ),
///   onEvent: (e) => Posthog().capture(eventName: e.name, properties: e.properties),
/// );
/// ```
///
/// On every start the plugin asks the [PatchSource] for the latest signed
/// manifest, verifies it, downloads and verifies the patch, and stages it for
/// the next cold start. If a booted patch does not reach a healthy state, the
/// native side rolls it back on its own.
class OpenPush {
  OpenPush._(this.config, this._source, this._native, this._onEvent);

  static OpenPush? _instance;

  /// The initialized instance. Throws if [initialize] was not called.
  static OpenPush get instance =>
      _instance ?? (throw StateError('OpenPush.initialize() has not been called'));

  final OpenPushConfig config;
  final PatchSource? _source;
  final OpenPushNative _native;
  final FutureOr<void> Function(OpenPushEvent event)? _onEvent;

  final ValueNotifier<OpenPushStatus> _status = ValueNotifier(const Idle());

  /// What the plugin is doing; listen to it to show progress in the UI.
  ValueListenable<OpenPushStatus> get status => _status;

  final ValueNotifier<PatchState?> _state = ValueNotifier(null);

  /// Latest patch state recorded by the native side; updates whenever the
  /// plugin stages, activates or drops a patch.
  ValueListenable<PatchState?> get state => _state;

  NativeInfo? _info;

  /// Facts about the running app, available after [initialize] completes.
  NativeInfo? get info => _info;

  /// Patch running in this process, or null when running the bundled code.
  PatchInfo? get runningPatch => _info?.state.running;

  /// Prepares the plugin. Safe to call before `runApp`.
  ///
  /// [source] is how the plugin reaches your backend. When omitted, an
  /// [HttpPatchSource] on [OpenPushConfig.downloadUrl] is used.
  /// [onEvent] receives patch lifecycle events for your analytics.
  static Future<OpenPush> initialize({
    OpenPushConfig config = const OpenPushConfig.fromEnvironment(),
    PatchSource? source,
    FutureOr<void> Function(OpenPushEvent event)? onEvent,
    @visibleForTesting OpenPushNative native = const OpenPushNative(),
  }) async {
    if (_instance != null) return _instance!;
    final resolved = source ??
        (config.downloadUrl.isEmpty
            ? null
            : HttpPatchSource(config.downloadUrl, headers: config.apiKey.isEmpty ? null : () => config.defaultHeaders));
    final plugin = OpenPush._(config, resolved, native, onEvent);
    _instance = plugin;
    await plugin._start();
    return plugin;
  }

  Future<void> _start() async {
    if (!Platform.isAndroid) {
      _status.value = const Disabled('openpush only supports Android for now');
      return;
    }
    _info = await _native.getInfo();
    _setState(_info!.state);
    if (!config.canVerify) {
      _status.value = const Disabled('no OPENPUSH_PUBLIC_KEY / OPENPUSH_ENGINE_REVISION; build with the openpush CLI');
      return;
    }
    if (_source == null) {
      _status.value = const Disabled('no PatchSource and no OPENPUSH_DOWNLOAD_URL');
      return;
    }
    if (config.confirmBootAutomatically && _info!.state.booting != null) {
      _confirmBootAfterFirstFrame();
    }
    if (config.checkOnStart) {
      unawaited(checkForUpdate());
    }
  }

  void _confirmBootAfterFirstFrame() {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      Timer(config.healthyAfter, () => unawaited(markBootSuccessful()));
    });
  }

  /// Tells the native side that the booted patch works. Called for you after
  /// the first frame unless [OpenPushConfig.confirmBootAutomatically] is
  /// false. Calling it when no patch booted is harmless.
  Future<PatchState> markBootSuccessful() async => _setState(await _native.markBootSuccessful());

  /// Latest state as recorded by the native side.
  Future<PatchState> getState() async => _setState(await _native.getState());

  /// Removes a patch so the next cold start runs the bundled code. The patch
  /// is never staged again on this device.
  Future<PatchState> rollback({int? patchNumber, String reason = 'requested by app'}) async =>
      _setState(await _native.rollback(patchNumber: patchNumber, reason: reason));

  Future<OpenPushStatus>? _inFlight;

  /// Asks the [PatchSource] for the latest patch and stages it if it applies
  /// to this device. Concurrent calls share one run.
  Future<OpenPushStatus> checkForUpdate() => _inFlight ??= _check().whenComplete(() => _inFlight = null);

  Future<OpenPushStatus> _check() async {
    if (_status.value is Disabled) return _status.value;
    final info = _info ??= await _native.getInfo();
    _status.value = const Checking();
    try {
      final result = await _evaluate(info);
      _status.value = result;
      return result;
    } catch (e, s) {
      debugPrint('openpush: check failed: $e\n$s');
      _status.value = Failed(e);
      await _emit(PatchCheckFailed(
        error: e.toString(),
        releaseId: info.releaseId,
        installId: info.state.installId,
        at: DateTime.now(),
      ));
      return _status.value;
    }
  }

  Future<OpenPushStatus> _evaluate(NativeInfo info) async {
    final source = _source!;
    final state = await getState();
    final installed = state.staged ?? state.active;
    final request = PatchRequest(
      appId: info.applicationId,
      releaseId: info.releaseId,
      channel: config.channel,
      abi: info.abi,
      installId: state.installId,
      currentPatch: installed?.patchNumber,
    );

    final envelope = await source.fetchManifest(request);
    if (envelope == null) return const UpToDate();

    // Order matters; see docs/ARCHITECTURE.md §4.
    final manifest = await envelope.verify(config.publicKey);
    if (manifest.appId != info.applicationId) {
      return NotApplicable('manifest is for ${manifest.appId}');
    }
    if (manifest.releaseId != info.releaseId) {
      return NotApplicable('manifest is for release ${manifest.releaseId}, app is ${info.releaseId}');
    }
    if (manifest.engineRevision != config.engineRevision) {
      return NotApplicable('patch built with engine ${manifest.engineRevision}, app has ${config.engineRevision}');
    }
    if (manifest.isExpired(DateTime.now())) {
      return NotApplicable('manifest expired at ${manifest.expiresAt.toIso8601String()}');
    }
    if (manifest.revoked) {
      if (installed != null && installed.patchNumber == manifest.patchNumber) {
        await rollback(patchNumber: manifest.patchNumber, reason: 'revoked by server');
      }
      return const NotApplicable('latest patch is revoked');
    }
    if (installed != null && installed.patchNumber >= manifest.patchNumber) {
      return const UpToDate();
    }
    if (state.isBad(manifest.patchNumber, manifest.releaseId)) {
      return NotApplicable('patch ${manifest.patchNumber} was rolled back on this device');
    }
    final bucket = rolloutBucket(
      installId: state.installId,
      releaseId: manifest.releaseId,
      patchNumber: manifest.patchNumber,
    );
    if (bucket >= manifest.rollout) {
      return NotApplicable('rollout at ${manifest.rollout}%, this device is in bucket $bucket');
    }
    final artifact = manifest.artifacts[info.abi];
    if (artifact == null) {
      return NotApplicable('no artifact for ${info.abi}');
    }

    final destination = File('${info.tmpDir}/patch-${manifest.patchNumber}.so');
    await saveVerifiedArtifact(
      download: await source.openArtifact(request, artifact),
      artifact: artifact,
      destination: destination,
      onProgress: (received, total) => _status.value = Downloading(
        patchNumber: manifest.patchNumber,
        received: received,
        total: total,
      ),
    );

    final staged = _setState(await _native.stagePatch(
      patchNumber: manifest.patchNumber,
      releaseId: manifest.releaseId,
      path: destination.path,
    ));
    return Staged(staged.staged!);
  }

  PatchState _setState(PatchState state) {
    _state.value = state;
    final info = _info;
    if (info != null) {
      _info = NativeInfo(
        applicationId: info.applicationId,
        releaseId: info.releaseId,
        abi: info.abi,
        tmpDir: info.tmpDir,
        state: state,
      );
    }
    unawaited(_deliverEvents(state));
    return state;
  }

  // ------------------------------------------------------------------ events

  bool _delivering = false;

  /// Turns native events the app has not seen yet into [OpenPushEvent]s.
  Future<void> _deliverEvents(PatchState state) async {
    final onEvent = _onEvent;
    if (onEvent == null || _delivering) return;
    final pending = state.events.where((e) => e.seq > state.reportedSeq).toList()
      ..sort((a, b) => a.seq.compareTo(b.seq));
    if (pending.isEmpty) return;
    _delivering = true;
    try {
      var acked = state.reportedSeq;
      for (final e in pending) {
        final event = _toEvent(e, state.installId);
        if (event != null) {
          try {
            await onEvent(event);
          } catch (error) {
            debugPrint('openpush: onEvent threw for ${event.name}: $error');
          }
        }
        acked = e.seq;
      }
      _state.value = await _native.ackEvents(acked);
    } finally {
      _delivering = false;
    }
  }

  OpenPushEvent? _toEvent(PatchEvent e, String installId) => switch (e.type) {
        'staged' => PatchDownloaded(patchNumber: e.patchNumber, releaseId: e.releaseId, installId: installId, at: e.at),
        'activated' => PatchActivated(patchNumber: e.patchNumber, releaseId: e.releaseId, installId: installId, at: e.at),
        'dropped' => PatchRolledBack(
            patchNumber: e.patchNumber,
            reason: e.detail,
            releaseId: e.releaseId,
            installId: installId,
            at: e.at,
          ),
        _ => null,
      };

  Future<void> _emit(OpenPushEvent event) async {
    try {
      await _onEvent?.call(event);
    } catch (error) {
      debugPrint('openpush: onEvent threw for ${event.name}: $error');
    }
  }

  @visibleForTesting
  static void reset() => _instance = null;
}
