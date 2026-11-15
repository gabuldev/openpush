import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// One patch lifecycle event reported by a device (see the plugin's
/// `OpenPushEvent`): `openpush_patch_downloaded`, `_activated`,
/// `_rolled_back`, `openpush_check_failed`.
class DeviceEvent {
  DeviceEvent({required this.appId, required this.name, required this.properties, required this.at});

  final String appId;
  final String name;
  final Map<String, Object?> properties;
  final DateTime at;

  String? get installId => properties['openpush_install_id'] as String?;

  static final _name = RegExp(r'^openpush_[a-z_]{1,64}$');

  /// Validates untrusted input; throws [FormatException] when it is not an event.
  static DeviceEvent parse(String appId, Object? json) {
    if (json is! Map) throw const FormatException('event must be an object');
    final name = json['name'];
    if (name is! String || !_name.hasMatch(name)) throw const FormatException('bad event name');
    final props = json['properties'];
    if (props is! Map) throw const FormatException('properties must be an object');
    final clean = <String, Object?>{};
    for (final entry in props.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key is! String || key.length > 64) throw const FormatException('bad property name');
      if (value is String) {
        clean[key] = value.length > 1000 ? value.substring(0, 1000) : value;
      } else if (value is num || value is bool || value == null) {
        clean[key] = value;
      } else {
        throw const FormatException('properties must be flat');
      }
    }
    if (clean.length > 32) throw const FormatException('too many properties');
    final at = DateTime.tryParse('${json['at']}')?.toUtc() ?? DateTime.now().toUtc();
    return DeviceEvent(appId: appId, name: name, properties: clean, at: at);
  }

  Map<String, Object?> toJson() => {
    'app_id': appId,
    'name': name,
    'at': at.toIso8601String(),
    'properties': properties,
  };
}

abstract class EventSink {
  Future<void> add(List<DeviceEvent> events);
  Future<void> close() async {}
}

/// JSON lines on stdout, for `docker logs`, Loki, CloudWatch...
class LogEventSink implements EventSink {
  @override
  Future<void> add(List<DeviceEvent> events) async {
    for (final e in events) {
      stdout.writeln(jsonEncode({'type': 'event', ...e.toJson()}));
    }
  }

  @override
  Future<void> close() async {}
}

/// Batches events to PostHog's `/batch/` endpoint. Delivery is best effort:
/// failures are logged, never surfaced to devices.
class PostHogEventSink implements EventSink {
  PostHogEventSink({
    required this.apiKey,
    required String host,
    http.Client? client,
    this.flushEvery = const Duration(seconds: 5),
  }) : batchUrl = Uri.parse('${host.replaceAll(RegExp(r'/+$'), '')}/batch/'),
       _http = client ?? http.Client() {
    _timer = Timer.periodic(flushEvery, (_) => flush());
  }

  final String apiKey;
  final Uri batchUrl;
  final Duration flushEvery;
  final http.Client _http;
  final List<DeviceEvent> _pending = [];
  late final Timer _timer;

  static const maxPending = 10000;

  @override
  Future<void> add(List<DeviceEvent> events) async {
    _pending.addAll(events);
    if (_pending.length > maxPending) _pending.removeRange(0, _pending.length - maxPending);
    if (_pending.length >= 100) await flush();
  }

  Future<void> flush() async {
    if (_pending.isEmpty) return;
    final batch = List.of(_pending);
    _pending.clear();
    try {
      final response = await _http.post(
        batchUrl,
        headers: {'content-type': 'application/json'},
        body: jsonEncode({
          'api_key': apiKey,
          'batch': [
            for (final e in batch)
              {
                'event': e.name,
                'distinct_id': e.installId ?? 'openpush-unknown',
                'timestamp': e.at.toIso8601String(),
                'properties': {...e.properties, 'openpush_app_id': e.appId, r'$process_person_profile': false},
              },
          ],
        }),
      );
      if (response.statusCode >= 300) {
        stderr.writeln('posthog: ${response.statusCode} ${response.body}');
      }
    } catch (e) {
      stderr.writeln('posthog: $e');
    }
  }

  @override
  Future<void> close() async {
    _timer.cancel();
    await flush();
  }
}

class MultiEventSink implements EventSink {
  MultiEventSink(this.sinks);
  final List<EventSink> sinks;
  @override
  Future<void> add(List<DeviceEvent> events) => Future.wait(sinks.map((s) => s.add(events)));
  @override
  Future<void> close() => Future.wait(sinks.map((s) => s.close()));
}
