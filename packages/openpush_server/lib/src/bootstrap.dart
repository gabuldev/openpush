import 'package:openpush_cli/storage.dart';

import 'auth.dart';
import 'config.dart';
import 'events.dart';
import 'server.dart';
import 'store.dart';

/// Builds a server from a [ServerConfig].
OpenPushServer buildServer(ServerConfig config) {
  final BlobStore store = switch (config.storage) {
    StorageKind.disk => DiskStore(config.dataDir),
    StorageKind.s3 => S3Store(
      S3Storage(
        bucket: config.s3Bucket!,
        region: config.s3Region,
        endpoint: config.s3Endpoint == null ? null : Uri.parse(config.s3Endpoint!),
        prefix: config.s3Prefix,
        credentials: S3Credentials.fromEnvironment(),
      ),
      proxyArtifacts: config.s3ProxyArtifacts,
    ),
  };

  final DownloadAuth auth = switch (config.downloadAuth) {
    DownloadAuthKind.none => const NoDownloadAuth(),
    DownloadAuthKind.apiKey => ApiKeyDownloadAuth(config.apiKeys),
    DownloadAuthKind.jwt =>
      config.jwtSecret != null
          ? JwtDownloadAuth.secret(config.jwtSecret!, issuer: config.jwtIssuer, audience: config.jwtAudience)
          : JwtDownloadAuth.jwks(Uri.parse(config.jwtJwksUrl!), issuer: config.jwtIssuer, audience: config.jwtAudience),
  };

  final sinks = <EventSink>[
    if (config.logEvents) LogEventSink(),
    if (config.posthogApiKey != null) PostHogEventSink(apiKey: config.posthogApiKey!, host: config.posthogHost),
  ];

  return OpenPushServer(
    store: store,
    uploadToken: config.uploadToken,
    downloadAuth: auth,
    events: sinks.isEmpty ? null : MultiEventSink(sinks),
    allowedApps: config.allowedApps,
    maxUploadBytes: config.maxUploadBytes,
  );
}
