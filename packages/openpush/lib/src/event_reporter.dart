import 'dart:convert';
import 'dart:io';

import 'config.dart';
import 'events.dart';
import 'openpush.dart';
import 'source.dart';

/// Sends patch lifecycle events to an openpush server
/// (`POST {baseUrl}/v1/apps/{app}/events`), which logs them and can forward
/// them to PostHog. Use it as `onEvent`, alone or next to your own analytics:
///
/// ```dart
/// final report = HttpEventReporter.fromConfig();
/// await OpenPush.initialize(onEvent: report.call);
///
/// // or both:
/// await OpenPush.initialize(onEvent: (e) async {
///   await report(e);
///   Posthog().capture(eventName: e.name, properties: e.properties);
/// });
/// ```
///
/// A failed POST throws; the plugin logs it and moves on, so analytics never
/// get in the way of the app.
class HttpEventReporter {
  HttpEventReporter(String baseUrl, {this.appId, this.headers, HttpClient? client})
    : baseUrl = Uri.parse(baseUrl),
      _client = client ?? HttpClient();

  /// Uses `OPENPUSH_DOWNLOAD_URL` and `OPENPUSH_API_KEY` from the build, the
  /// same values as the default [HttpPatchSource].
  factory HttpEventReporter.fromConfig([OpenPushConfig config = const OpenPushConfig.fromEnvironment()]) =>
      HttpEventReporter(config.downloadUrl, headers: config.apiKey.isEmpty ? null : () => config.defaultHeaders);

  final Uri baseUrl;

  /// Android applicationId. Defaults to the running app's.
  final String? appId;
  final HeadersProvider? headers;
  final HttpClient _client;

  Uri urlFor(String app) {
    final base = baseUrl.path.endsWith('/') ? baseUrl.path.substring(0, baseUrl.path.length - 1) : baseUrl.path;
    return baseUrl.replace(path: '$base/v1/apps/$app/events');
  }

  Future<void> call(OpenPushEvent event) async {
    final app = appId ?? OpenPush.instance.info?.applicationId;
    if (app == null || baseUrl.toString().isEmpty) return;
    final request = await _client.postUrl(urlFor(app));
    request.headers.contentType = ContentType.json;
    (await headers?.call() ?? const {}).forEach(request.headers.set);
    request.write(
      jsonEncode({'name': event.name, 'at': event.at.toUtc().toIso8601String(), 'properties': event.properties}),
    );
    final response = await request.close();
    await response.drain<void>();
    if (response.statusCode >= 300) {
      throw HttpException('event report returned ${response.statusCode}', uri: urlFor(app));
    }
  }

  void close() => _client.close();
}
