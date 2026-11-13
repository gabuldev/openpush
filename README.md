# openpush

**Open source code push for Flutter.**

Ship Dart fixes to apps that are already installed, without waiting for a store
review. Android first; iOS is on the roadmap.

> Status: early development. Nothing here is ready for production yet.

## How it works (Android)

A Flutter release compiles your Dart code to a native library, `libapp.so`,
which the Flutter engine loads at startup. openpush builds a new `libapp.so`
from your patched Dart code with the **same Flutter SDK** as the release,
ships it to devices, and tells the engine to load it instead of the one
bundled in the APK. If anything goes wrong, the engine falls back to the
bundled library and the app keeps working.

```
┌──────────┐   openpush patch   ┌──────────┐   check / download   ┌───────────┐
│ your     │ ─────────────────► │ private  │ ◄──── your API ────► │ app with  │
│ Dart     │   signed libapp.so │ bucket   │   (your auth)        │ openpush  │
│ code     │   (from CI)        │ (S3)     │   signed manifest    │ plugin    │
└──────────┘                    └──────────┘                      └───────────┘
```

What a patch can change: **Dart code**. Not native code, not plugins, not
assets, not permissions, not the Flutter version. Anything beyond Dart still
needs a store release.

## Repository layout

| Path | What |
|------|------|
| `packages/openpush` | Flutter plugin: Dart API + Android loader, verification, rollback |
| `packages/openpush_cli` | `openpush` CLI: `release`, `patch`, `serve` |
| `packages/openpush_protocol` | Manifest / release / patch models shared by plugin, CLI and server |
| `packages/openpush/example` | Demo app used to develop and test patches |
| `examples/download_api` | Reference download API: auth + private bucket + presigned redirects |
| `docs` | Architecture and design notes |

## How patches travel

- **Upload** happens in your CI: `openpush patch` builds, **signs** and writes to
  any S3-compatible bucket (AWS S3, Cloudflare R2, GCS, MinIO...). The bucket
  stays private.
- **Download** goes through **your own API**: two routes you add to the
  backend you already have, with your auth. See
  [docs/DOWNLOAD_API.md](docs/DOWNLOAD_API.md).
- **The app verifies everything**: Ed25519 signature with the public key
  compiled into the release, then size and SHA-256 of the file. A compromised
  server, API or CDN cannot install code.

## Quick start

```sh
dart pub global activate --source path packages/openpush_cli   # until it is on pub.dev

cd your_flutter_app
openpush init --s3-bucket my-patches --download-url https://api.example.com/mobile
flutter pub add openpush
```

```dart
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await OpenPush.initialize(
    source: HttpPatchSource(
      const String.fromEnvironment('OPENPUSH_DOWNLOAD_URL'),
      headers: () async => {'authorization': 'Bearer ${await auth.token()}'},
    ),
    // Patch lifecycle events, ready for your analytics:
    onEvent: (e) => Posthog().capture(eventName: e.name, properties: e.properties),
  );
  runApp(const MyApp());
}
```

```sh
export OPENPUSH_S3_ACCESS_KEY_ID=... OPENPUSH_S3_SECRET_ACCESS_KEY=...
openpush release          # build + register the store release; ship this build
# change some Dart code
openpush patch            # build + sign + upload patch 1
```

Open the app: it downloads the patch. Close it and open it again: it runs
the patch. If the patched app fails to boot twice in a row, the plugin
removes the patch, never installs it again, and the previous code runs, with
no network needed.

For local development without a bucket, `openpush init --server
http://127.0.0.1:8080` plus `openpush serve` does upload and download in one
process.

## Events

| `event.name` | When | Extra properties |
|---|---|---|
| `openpush_patch_downloaded` | patch verified and staged | `openpush_patch_number` |
| `openpush_patch_activated` | patch booted and confirmed healthy | `openpush_patch_number` |
| `openpush_patch_rolled_back` | patch removed (crash on boot, revoke, app request) | `openpush_patch_number`, `openpush_reason` |
| `openpush_check_failed` | check or download failed | `openpush_error` |

All events include `openpush_release_id` and `openpush_install_id`. Rollbacks
that happen natively, before Dart starts, are delivered on the next start.

## CLI

| Command | |
|---|---|
| `openpush init` | create `openpush.yaml` and the signing key |
| `openpush release` | build the store release and register it |
| `openpush patch [--rollout 10]` | build, sign and upload a patch |
| `openpush rollout <n> <pct>` | change a patch's rollout |
| `openpush revoke <n>` | revoke a patch; devices running it go back to the shipped code |
| `openpush refresh` | re-sign the manifest with a fresh expiry (schedule it in CI) |
| `openpush serve` | reference server for local development |

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the full design.

## License

MIT
