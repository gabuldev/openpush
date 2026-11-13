/// How the plugin finds its server and verifies what it downloads.
///
/// The default, [OpenPushConfig.fromEnvironment], reads values that the
/// `openpush` CLI passes to `flutter build` as `--dart-define`s. A build made
/// without the CLI has none of them, and the plugin stays inactive.
class OpenPushConfig {
  const OpenPushConfig({
    this.downloadUrl = '',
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
        publicKey = const String.fromEnvironment('OPENPUSH_PUBLIC_KEY'),
        engineRevision = const String.fromEnvironment('OPENPUSH_ENGINE_REVISION');

  /// Base URL of the download API, used by the default [HttpPatchSource].
  /// Not needed when you pass your own `PatchSource` to `OpenPush.initialize`.
  final String downloadUrl;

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
