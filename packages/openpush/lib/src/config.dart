/// How the plugin finds its server and verifies what it downloads.
///
/// The default, [OpenPushConfig.fromEnvironment], reads values that the
/// `openpush` CLI passes to `flutter build` as `--dart-define`s. A build made
/// without the CLI has none of them, and the plugin stays inactive.
class OpenPushConfig {
  const OpenPushConfig({
    this.downloadUrl = '',
    this.apiKey = '',
    required this.publicKey,
    required this.engineRevision,
    this.channel = 'stable',
    this.checkOnStart = true,
    this.confirmBootAutomatically = true,
    this.healthyAfter = const Duration(seconds: 5),
  });

  /// Values baked in at build time by `openpush build` / `openpush patch`.
  const OpenPushConfig.fromEnvironment({
    this.channel = const String.fromEnvironment('OPENPUSH_CHANNEL', defaultValue: 'stable'),
    this.checkOnStart = true,
    this.confirmBootAutomatically = true,
    this.healthyAfter = const Duration(seconds: 5),
  })  : downloadUrl = const String.fromEnvironment('OPENPUSH_DOWNLOAD_URL'),
        apiKey = const String.fromEnvironment('OPENPUSH_API_KEY'),
        publicKey = const String.fromEnvironment('OPENPUSH_PUBLIC_KEY'),
        engineRevision = const String.fromEnvironment('OPENPUSH_ENGINE_REVISION');

  /// Base URL of the download API, used by the default [HttpPatchSource].
  /// Not needed when you pass your own `PatchSource` to `OpenPush.initialize`.
  final String downloadUrl;

  /// Sent as `X-OpenPush-Api-Key` by the default [HttpPatchSource], for an
  /// openpush server running with `OPENPUSH_DOWNLOAD_AUTH=api-key`. Pass it
  /// with `--dart-define=OPENPUSH_API_KEY=...` on both release and patch
  /// builds. It is not a secret (anyone can read it from the APK); it only
  /// keeps the download endpoint from being fully public.
  final String apiKey;

  /// Headers for the default source and the event reporter.
  Map<String, String> get defaultHeaders => apiKey.isEmpty ? const {} : {'x-openpush-api-key': apiKey};

  /// Base64url Ed25519 public key of this app. Manifests must be signed by
  /// the matching private key.
  final String publicKey;

  /// Flutter engine revision this binary was built with. A patch built with
  /// any other engine is refused before download.
  final String engineRevision;

  final String channel;

  /// Check for a patch right after [OpenPush.initialize].
  final bool checkOnStart;

  /// Report a booted patch as healthy [healthyAfter] the first frame. Set to
  /// false to call [OpenPush.markBootSuccessful] yourself, e.g. after your
  /// home screen loads.
  final bool confirmBootAutomatically;
  final Duration healthyAfter;

  bool get canVerify => publicKey.isNotEmpty && engineRevision.isNotEmpty;
}
