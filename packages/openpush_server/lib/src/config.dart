import 'dart:io';

/// A configuration problem the operator must fix before the server starts.
class ConfigError implements Exception {
  const ConfigError(this.message);
  final String message;
  @override
  String toString() => message;
}

enum StorageKind { disk, s3 }

enum DownloadAuthKind { none, apiKey, jwt }

/// Everything the server reads from the environment. See README.md for the
/// full list; nothing is read from files, so the same image runs anywhere.
class ServerConfig {
  const ServerConfig({
    required this.uploadToken,
    this.host = '0.0.0.0',
    this.port = 8080,
    this.storage = StorageKind.disk,
    this.dataDir = '/data',
    this.s3Bucket,
    this.s3Region = 'us-east-1',
    this.s3Endpoint,
    this.s3Prefix = '',
    this.s3ProxyArtifacts = false,
    this.allowedApps = const {},
    this.downloadAuth = DownloadAuthKind.none,
    this.apiKeys = const {},
    this.jwtJwksUrl,
    this.jwtSecret,
    this.jwtIssuer,
    this.jwtAudience,
    this.posthogApiKey,
    this.posthogHost = 'https://us.i.posthog.com',
    this.logEvents = true,
    this.maxUploadBytes = 200 * 1024 * 1024,
  });

  final String host;
  final int port;

  /// Bearer token the CLI sends (as `OPENPUSH_TOKEN`) to upload and to read
  /// release records back. Required: an open upload endpoint would let anyone
  /// fill the disk, even though they could not forge a patch.
  final String uploadToken;

  final StorageKind storage;
  final String dataDir;
  final String? s3Bucket;
  final String s3Region;
  final String? s3Endpoint;
  final String s3Prefix;

  /// Stream artifacts through the server instead of redirecting devices to a
  /// presigned URL. For buckets devices cannot reach directly.
  final bool s3ProxyArtifacts;

  /// When not empty, only these application ids are accepted.
  final Set<String> allowedApps;

  final DownloadAuthKind downloadAuth;
  final Set<String> apiKeys;
  final String? jwtJwksUrl;
  final String? jwtSecret;
  final String? jwtIssuer;
  final String? jwtAudience;

  final String? posthogApiKey;
  final String posthogHost;
  final bool logEvents;
  final int maxUploadBytes;

  static ServerConfig fromEnvironment([Map<String, String>? environment]) {
    final env = environment ?? Platform.environment;
    String? read(String name) {
      final value = env[name]?.trim();
      return value == null || value.isEmpty ? null : value;
    }

    Set<String> list(String name) =>
        (read(name) ?? '').split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toSet();

    bool flag(String name, bool fallback) => switch (read(name)?.toLowerCase()) {
      null => fallback,
      '1' || 'true' || 'yes' || 'on' => true,
      '0' || 'false' || 'no' || 'off' => false,
      final other => throw ConfigError('$name must be true or false, got "$other"'),
    };

    final uploadToken =
        read('OPENPUSH_UPLOAD_TOKEN') ??
        (throw const ConfigError(
          'OPENPUSH_UPLOAD_TOKEN is required. Generate one with `openssl rand -hex 32`, '
          'and give the same value to CI as OPENPUSH_TOKEN.',
        ));
    if (uploadToken.length < 16) throw const ConfigError('OPENPUSH_UPLOAD_TOKEN must have at least 16 characters');

    final storage = switch (read('OPENPUSH_STORAGE') ?? 'disk') {
      'disk' => StorageKind.disk,
      's3' => StorageKind.s3,
      final other => throw ConfigError('OPENPUSH_STORAGE must be disk or s3, got "$other"'),
    };
    final bucket = read('OPENPUSH_S3_BUCKET');
    if (storage == StorageKind.s3 && bucket == null) {
      throw const ConfigError('OPENPUSH_STORAGE=s3 needs OPENPUSH_S3_BUCKET');
    }

    final auth = switch (read('OPENPUSH_DOWNLOAD_AUTH') ?? 'none') {
      'none' => DownloadAuthKind.none,
      'api-key' => DownloadAuthKind.apiKey,
      'jwt' => DownloadAuthKind.jwt,
      final other => throw ConfigError('OPENPUSH_DOWNLOAD_AUTH must be none, api-key or jwt, got "$other"'),
    };
    final apiKeys = list('OPENPUSH_API_KEYS');
    if (auth == DownloadAuthKind.apiKey && apiKeys.isEmpty) {
      throw const ConfigError('OPENPUSH_DOWNLOAD_AUTH=api-key needs OPENPUSH_API_KEYS (comma separated)');
    }
    final jwks = read('OPENPUSH_JWT_JWKS_URL');
    final secret = read('OPENPUSH_JWT_SECRET');
    if (auth == DownloadAuthKind.jwt && (jwks == null) == (secret == null)) {
      throw const ConfigError(
        'OPENPUSH_DOWNLOAD_AUTH=jwt needs exactly one of OPENPUSH_JWT_JWKS_URL or OPENPUSH_JWT_SECRET',
      );
    }
    if (jwks != null &&
        !jwks.startsWith('https://') &&
        !jwks.startsWith('http://localhost') &&
        !jwks.startsWith('http://127.0.0.1')) {
      throw const ConfigError('OPENPUSH_JWT_JWKS_URL must be https');
    }

    return ServerConfig(
      uploadToken: uploadToken,
      host: read('HOST') ?? '0.0.0.0',
      port: int.tryParse(read('PORT') ?? '8080') ?? (throw const ConfigError('PORT must be a number')),
      storage: storage,
      dataDir: read('OPENPUSH_DATA_DIR') ?? '/data',
      s3Bucket: bucket,
      s3Region: read('OPENPUSH_S3_REGION') ?? 'us-east-1',
      s3Endpoint: read('OPENPUSH_S3_ENDPOINT'),
      s3Prefix: read('OPENPUSH_S3_PREFIX') ?? '',
      s3ProxyArtifacts: flag('OPENPUSH_S3_PROXY_ARTIFACTS', false),
      allowedApps: list('OPENPUSH_APPS'),
      downloadAuth: auth,
      apiKeys: apiKeys,
      jwtJwksUrl: jwks,
      jwtSecret: secret,
      jwtIssuer: read('OPENPUSH_JWT_ISSUER'),
      jwtAudience: read('OPENPUSH_JWT_AUDIENCE'),
      posthogApiKey: read('POSTHOG_API_KEY'),
      posthogHost: read('POSTHOG_HOST') ?? 'https://us.i.posthog.com',
      logEvents: flag('OPENPUSH_LOG_EVENTS', true),
      maxUploadBytes: (int.tryParse(read('OPENPUSH_MAX_UPLOAD_MB') ?? '200') ?? 200) * 1024 * 1024,
    );
  }
}
