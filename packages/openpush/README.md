# openpush

Open source, self-hosted **code push for Flutter**. Ship Dart fixes to apps that
are already installed, without waiting for a store review. Android only for now.

- **Stock Flutter engine.** No fork. The plugin loads a patched `libapp.so` through a supported `FlutterLoader` option.
- **Signed patches.** Every patch is signed with Ed25519 in your CI and checked (signature + SHA-256) on the device before it runs.
- **Automatic rollback.** If a patch fails to boot, the app goes back to the version it was installed with.
- **Gradual rollout and revoke.** Send a patch to 10% of installs, watch the events, then go to 100% or pull it.
- **Your infrastructure.** Patches live in your S3-compatible bucket behind your own API, or on [openpush-server](https://github.com/gabuldev/openpush/tree/main/packages/openpush_server) (one container).

## Quick start

**1. Install the CLI**

```sh
dart pub global activate openpush_cli
```

**2. Add the plugin**

```sh
flutter pub add openpush
```

**3. Create the config and signing key**

```sh
openpush init --server https://openpush.example.com   # or --s3-bucket ... --download-url ...
```

This writes `openpush.yaml` (commit it) and the private key to `~/.openpush/keys/`.
**Back the key up**: it signs every patch.

**4. Initialize at startup**

```dart
import 'package:openpush/openpush.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await OpenPush.initialize();
  runApp(const MyApp());
}
```

To send your own auth with each check, pass a source:

```dart
await OpenPush.initialize(
  source: HttpPatchSource(
    const String.fromEnvironment('OPENPUSH_DOWNLOAD_URL'),
    headers: () async => {'authorization': 'Bearer ${await auth.token()}'},
  ),
  onEvent: (e) => analytics.track(e.name, e.properties),
);
```

**5. Release, then patch**

```sh
openpush release            # build and register 1.0.0+1; ship THIS build (add --aab for Play)
# ...fix some Dart code...
openpush patch              # build, sign and upload patch 1
```

The app downloads the patch on the next start and runs it on the start after that.

Builds made without the CLI (for example `flutter run`) have no public key
compiled in, so the plugin stays disabled. That is expected.

## What a patch can change

| ✅ Dart code | ❌ Needs a store release |
|---|---|
| Widgets, screens, navigation, business logic | Plugins, Kotlin/Java, `AndroidManifest.xml`, Gradle |
| New Dart files and classes | Assets declared in `pubspec.yaml` |
| Pure-Dart packages already in the release | The Flutter version |

## Learn more

- [Full guide](https://github.com/gabuldev/openpush#readme): setup, CI workflows (`openpush ci`), Play and POS/APK distribution, analytics events, troubleshooting
- [Architecture](https://github.com/gabuldev/openpush/blob/main/docs/ARCHITECTURE.md) and [download API contract](https://github.com/gabuldev/openpush/blob/main/docs/DOWNLOAD_API.md)
- [openpush-server](https://github.com/gabuldev/openpush/tree/main/packages/openpush_server): self-hosted upload and download server

Read Google Play's policy on code downloaded after installation and decide for your app.
