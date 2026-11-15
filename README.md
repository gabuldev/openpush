# openpush

**Open source code push for Flutter.**

Ship Dart fixes to apps that are already installed, without waiting for a
store review or reinstalling the APK. Self-hosted: patches live in your
bucket and reach devices through your own API.

> **Status: v0, Android only.** Verified end to end on real devices, not yet
> battle-tested in production. iOS is on the roadmap.

- [How it works](#how-it-works)
- [What a patch can and cannot change](#what-a-patch-can-and-cannot-change)
- [Setup](#setup)
- [Shipping: Google Play (AAB) and sideloaded APKs](#shipping)
- [CI](#ci)
- [Analytics events](#analytics-events)
- [Security model](#security-model)
- [Reference](#reference)
- [Troubleshooting](#troubleshooting)
- [FAQ](#faq)

## How it works

A Flutter release compiles your Dart code to a native library, `libapp.so`,
which the engine loads at startup. openpush builds a new `libapp.so` from
your changed Dart code **with the same Flutter SDK** as the release, signs
it, and makes the engine load it instead of the one inside the APK.

```
   CI / your machine              private bucket               your API                     app
 ─────────────────────            ──────────────               ────────                     ───
 openpush patch      ──S3 PUT──►  signed manifest  ◄──reads──  GET …/manifest    ◄──auth──  openpush plugin
  • flutter build                 libapp.so.gz     ◄─presign─  GET …/libapp.so.gz ──302──►  • verifies signature
  • signs (Ed25519)                                                                          • verifies sha256
                                                                                             • boots it next start
```

On the device:

1. On every start the plugin asks **your API** for the latest signed manifest.
2. If there is a newer patch for this exact release, it downloads it, checks
   the signature and SHA-256, and stores it.
3. On the **next cold start** the engine boots the patch.
4. A few seconds after the first frame the plugin confirms the patch is
   healthy. If the app dies before that **twice in a row**, the patch is
   removed, never installed again on that device, and the previous code runs.
   This happens natively, before Dart starts, with no network.

## What a patch can and cannot change

| ✅ Can change (Dart) | ❌ Needs a new store release |
|---|---|
| Widgets, screens, navigation | Plugins and their versions |
| Business logic, bug fixes | Kotlin/Java code, `AndroidManifest.xml`, Gradle |
| Copy, colors, layouts | Assets declared in `pubspec.yaml` |
| New Dart classes and files | The Flutter version |
| Pure-Dart packages already in the release | Permissions, `applicationId`, `versionCode` |

A patch targets one release (`versionName+versionCode`). When you publish a
new store version, register it with `openpush release`; patches for the old
version keep working for users who have not updated.

## Setup

You need: a Flutter Android app, Flutter on the exact version you will keep
using for that release, an S3-compatible bucket (AWS S3, Cloudflare R2,
Google Cloud Storage, MinIO, Backblaze...), and a backend you can add two
routes to.

### 1. Install the CLI

```sh
dart pub global activate --source git https://github.com/gabuldev/openpush.git --git-path packages/openpush_cli
openpush --help
```

### 2. Add the plugin

```yaml
# pubspec.yaml
dependencies:
  openpush:
    git:
      url: https://github.com/gabuldev/openpush.git
      path: packages/openpush
      ref: main   # pin a commit for production
```

### 3. Create the config and signing key

First pick where patches live. The app and the protocol are the same in all
three, so you can switch later (only `download_url` is baked into builds):

| Option | You need | CI uploads to | Devices download from |
|---|---|---|---|
| **Your bucket + your API** (below) | an S3-compatible bucket, two routes in your backend | the bucket | your API, with your auth |
| **[openpush-server](packages/openpush_server)** | one container (Docker, Fly.io, Railway...) | the server | the server: open, API key, or your app's JWT |
| **`openpush serve`** | nothing | local process | local process (development only) |

With openpush-server, `openpush init --server https://openpush.example.com`
and skip step 5. Otherwise, inside your Flutter project:

```sh
openpush init \
  --s3-bucket my-app-patches \
  --s3-endpoint https://<account>.r2.cloudflarestorage.com --s3-region auto \
  --download-url https://api.example.com/mobile
```

This writes `openpush.yaml` (commit it, it has no secrets) and the private
key to `~/.openpush/keys/<app_id>.key`.

> **Back up the private key now** (password manager, CI secret). It signs
> every patch. If you lose it, existing installs can never receive a patch
> again; if it leaks, rotate by shipping a new store release with a new key.

```yaml
# openpush.yaml
app_id: com.example.app
public_key: QQBflCumRX_GYbB0sVfgl2Py4y_AYzl7sQOattl-xow=
download_url: https://api.example.com/mobile   # baked into builds; devices use it
upload:                                        # used by the CLI / CI only
  type: s3
  bucket: my-app-patches
  region: auto
  endpoint: https://<account>.r2.cloudflarestorage.com   # omit for AWS S3
```

Use a private bucket. Nothing needs public read access.

### 4. Initialize the plugin

```dart
import 'package:openpush/openpush.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await OpenPush.initialize(
    source: HttpPatchSource(
      const String.fromEnvironment('OPENPUSH_DOWNLOAD_URL'), // from download_url
      headers: () async => {'authorization': 'Bearer ${await auth.token()}'},
    ),
    onEvent: (e) => Posthog().capture(eventName: e.name, properties: e.properties),
  );
  runApp(const MyApp());
}
```

`headers` runs before every request, so it can return a fresh token. If your
app uses its own API client (Dio with interceptors, GraphQL...), implement
`PatchSource` instead; it is two methods.

Builds made without the CLI (e.g. `flutter run`) have no public key compiled
in, and the plugin stays disabled. That is expected.

The plugin adds the `INTERNET` permission and a `ContentProvider` to your
manifest through Gradle's manifest merge. You do not touch `MainActivity` or
`Application`.

### 5. Add the download routes to your API

(Skip this with [openpush-server](packages/openpush_server).) Two `GET` routes: one returns the manifest from the bucket, the other
redirects to a presigned URL. Your auth, your infra. The full contract, a
Node/Express example and a runnable Dart example are in
**[docs/DOWNLOAD_API.md](docs/DOWNLOAD_API.md)**.

### 6. Release, then patch

```sh
export OPENPUSH_S3_ACCESS_KEY_ID=... OPENPUSH_S3_SECRET_ACCESS_KEY=...

openpush release            # builds, registers 1.0.0+1; ship THIS build
# ...change Dart code...
openpush patch              # builds, signs, uploads patch 1
```

Then open the app (it downloads the patch), close it completely, and open it
again: it runs the patch.

Pass the **same** build options to `release` and `patch`: `--flavor`, `-t`,
`--dart-define`, `--dart-define-from-file`, and anything after `--` (e.g.
`-- --obfuscate --split-debug-info=build/symbols`). The CLI injects its own
`OPENPUSH_*` defines.

## Shipping

### Google Play (AAB)

```sh
openpush release --aab      # → build/app/outputs/bundle/release/app-release.aab
```

Upload that AAB. Play re-signs and splits it per device; that does not
affect patches, because patches replace the Dart library at runtime from the
app's private storage.

### Sideloaded APKs (MDM, POS terminals, enterprise stores)

```sh
openpush release            # → build/app/outputs/flutter-apk/app-release.apk
```

Distribute that APK as usual. Notes for POS terminals and kiosks:

- 32-bit devices (`armeabi-v7a`) are supported; every patch carries all
  ABIs of the release and each device downloads only its own.
- The manifest has an expiry (30 days by default). A device whose **clock**
  is far off may refuse a valid manifest; make sure terminals sync time.
- Devices check on every app start. A terminal whose app stays open for days
  only applies patches when the app is restarted (`OpenPush.instance.checkForUpdate()`
  can be called on a schedule, but the patch still boots on the next cold start).

### Never ship a build made by `openpush patch`

`patch` writes to the same build output folder as `release`. The build you
distribute must come from `openpush release`; otherwise the "bundled" code
is already the patched code and rollbacks go to the wrong version.

## CI

Generate GitHub Actions workflows for your project:

```sh
openpush ci                         # same build options as your releases:
openpush ci --flavor prod -t lib/main_prod.dart --dart-define-from-file=env/prod.json
```

It writes four workflows to `.github/workflows/`, already set to your
Flutter version, app folder (monorepos work) and upload type:

| Workflow | Trigger | What it does |
|---|---|---|
| `openpush release` | manual | builds the store version (AAB or APK), registers it, keeps the build as an artifact |
| `openpush patch` | manual, from the branch with the fix | builds, signs and uploads the next patch (`rollout` input) |
| `openpush manage` | manual | `rollout` or `revoke` the current patch |
| `openpush refresh` | weekly + manual | re-signs manifests so they never expire |

Then create the secrets it prints. Nothing else to configure:

| Secret | |
|---|---|
| `OPENPUSH_PRIVATE_KEY` | `gh secret set OPENPUSH_PRIVATE_KEY < ~/.openpush/keys/<app_id>.key` |
| `OPENPUSH_S3_ACCESS_KEY_ID`, `OPENPUSH_S3_SECRET_ACCESS_KEY` | bucket write credentials (`OPENPUSH_TOKEN` for `upload.type: http`) |
| `GIT_DEPS_TOKEN` | only while openpush (or another git dependency) is private: a token that can read it |
| `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_PASSWORD`, `ANDROID_KEY_ALIAS` | optional: sign store builds in CI (written as `android/key.properties`, the layout from the Flutter docs) |

And, optionally, the repository **variable** `OPENPUSH_LIVE_RELEASES`
(e.g. `1.4.0+40 1.5.0+41`): the releases the weekly refresh keeps signed.
When empty, it refreshes the version in `pubspec.yaml`.

A safe rollout: run **openpush patch** with `rollout: 10`, watch
`openpush_patch_rolled_back` in your analytics, then **openpush manage** →
`rollout` → `100`.

Not on GitHub? The workflows are plain shell around the CLI; the same
commands run anywhere with Flutter, Java 17 and the environment variables
below.

## Analytics events

`onEvent` receives:

| `event.name` | When | Extra properties |
|---|---|---|
| `openpush_patch_downloaded` | patch verified and stored | `openpush_patch_number` |
| `openpush_patch_activated` | patch booted and confirmed healthy | `openpush_patch_number` |
| `openpush_patch_rolled_back` | patch removed: crash on boot, revoke, or app request | `openpush_patch_number`, `openpush_reason` |
| `openpush_check_failed` | check or download failed | `openpush_error` |

Every event also has `openpush_release_id` and `openpush_install_id`.
With openpush-server, `onEvent: HttpEventReporter.fromConfig().call` sends
them to the server, which logs them and can forward them to PostHog with the
key kept server side.
Rollbacks done natively before Dart starts are delivered on the next start.
Delivery is at-least-once.

## Security model

- **The bucket is private.** Only CI writes; only your API reads.
- **Your API decides who downloads.** Devices never hold bucket credentials;
  artifact URLs are presigned and short-lived. The plugin drops your auth
  headers when following a redirect to another origin.
- **The signature decides what runs.** Manifests are signed with Ed25519 by
  the CLI; the app verifies them with the public key compiled into the
  release, then verifies each file's size and SHA-256. A compromised API,
  CDN or bucket can withhold a patch but cannot change one or inject code.
- **Manifests expire** (`expires_at`, signed). A stale or compromised
  backend cannot replay an old manifest to devices that do not have that
  patch.
- **Known limit:** a device already running a patch learns about a revoke
  only from a fresh manifest. If your API stops answering, devices keep what
  they have; forcing a rollback offline would also remove good patches.

## Reference

### CLI

| Command | |
|---|---|
| `openpush init` | create `openpush.yaml` and the signing key |
| `openpush release [--aab]` | build the store release and register it |
| `openpush patch [--rollout N]` | build, sign and upload the next patch |
| `openpush rollout <n> <pct>` | change a patch's rollout percentage |
| `openpush revoke <n>` | revoke a patch; devices running it go back to the shipped code |
| `openpush refresh` | re-sign the current manifest with a fresh expiry |
| `openpush serve` | local server for development (upload + download in one process) |
| `openpush ci` | write GitHub Actions workflows for release, patch, manage and refresh |

`release`, `patch`: `--flavor`, `-t/--target`, `--dart-define` (repeatable),
`--dart-define-from-file`, `--channel` (default `stable`), `--apk <path>`,
`--no-build`, and `-- <flutter build args>`.
`patch`, `rollout`, `revoke`, `refresh`: `--validity <days>` (default 30).
`rollout`, `revoke`, `refresh`: `--release <id>` (repeatable for `refresh`);
`refresh --skip-missing` ignores releases without a manifest.

### Environment variables

| Variable | Used by | |
|---|---|---|
| `OPENPUSH_PRIVATE_KEY` | CLI | signing key (instead of `~/.openpush/keys`) |
| `OPENPUSH_S3_ACCESS_KEY_ID`, `OPENPUSH_S3_SECRET_ACCESS_KEY`, `OPENPUSH_S3_SESSION_TOKEN` | CLI | S3 credentials (`AWS_*` also accepted) |
| `OPENPUSH_TOKEN` | CLI, `serve` | bearer token for `upload.type: http` (openpush-server's `OPENPUSH_UPLOAD_TOKEN`) |
| `OPENPUSH_API_KEY` | plugin, as `--dart-define` | key the default source sends to openpush-server in `api-key` mode |
| `OPENPUSH_FLUTTER` | CLI | `flutter` executable to use |

### Plugin API

| | |
|---|---|
| `OpenPush.initialize({config, source, onEvent})` | start; checks for a patch right away |
| `OpenPush.instance.checkForUpdate()` | check again |
| `OpenPush.instance.status` | `ValueListenable<OpenPushStatus>` (checking, downloading, staged...) |
| `OpenPush.instance.state` | `ValueListenable<PatchState?>` (active, staged, blocked patches) |
| `OpenPush.instance.runningPatch` | patch running now, or null for the shipped code |
| `OpenPush.instance.rollback()` | drop the patch; next start runs the shipped code |
| `OpenPush.instance.markBootSuccessful()` | confirm health yourself (with `confirmBootAutomatically: false`) |
| `HttpEventReporter.fromConfig()` | `onEvent` that posts events to openpush-server (logs / PostHog) |

### One app id per config

`openpush.yaml` describes one `applicationId`. If your flavors have different
ids (`applicationIdSuffix`), keep one project directory per id for now.

## Troubleshooting

Watch the device log:

```sh
adb logcat -s openpush flutter
```

| Symptom | Cause |
|---|---|
| status `disabled: no OPENPUSH_PUBLIC_KEY…` | app was not built with the CLI |
| `failed: SocketException… Operation not permitted` | app lacks `INTERNET` permission (the plugin adds it; check manifest merge) |
| `not applicable: patch built with engine X, app has Y` | Flutter version differs from the release; use the release's version |
| `not applicable: manifest is for release …` | app's `versionName+versionCode` differs from the patch's release |
| `not applicable: manifest expired` | run `openpush refresh`; check the device clock |
| `not applicable: patch N was rolled back on this device` | that patch crashed here before; publish a new patch |
| patch staged but old code keeps running | the app was not fully closed; swipe it away from recents |
| `FlutterInjector was already read` in logcat | something touched `FlutterInjector` before the openpush provider ran |

## FAQ

**Is this allowed on Google Play?** Google Play's policy forbids
downloading executable code from outside Play, except code that "runs in a
virtual machine or an interpreter". `libapp.so` is a Dart AOT snapshot run
by the Dart VM, which is the same argument commercial code push tools for
Flutter rely on. It has not been tested in a Play appeal that we know of.
Read the policy and decide for your app; this is not legal advice.

**How big is a patch?** The full `libapp.so`, gzip-compressed: about 1.5–2
MB per ABI for a small app. Binary diffs are planned.

**How is this different from Shorebird?** Shorebird ships a forked engine
and supports iOS. openpush uses the stock Flutter engine through a supported
`FlutterLoader` option, is fully self-hosted, and is Android only for now.

## Repository layout

| Path | |
|---|---|
| `packages/openpush` | Flutter plugin (Dart API + Android loader, verification, rollback) |
| `packages/openpush_cli` | `openpush` CLI |
| `packages/openpush_protocol` | manifest, signature and path definitions shared by all parts |
| `packages/openpush/example` | demo app used to test patches |
| `packages/openpush_server` | self-hosted server: uploads from CI, downloads with api-key/JWT auth, events to PostHog |
| `examples/download_api` | reference download API: auth + private bucket + presigned redirects |
| `docs/` | [architecture](docs/ARCHITECTURE.md), [download API contract](docs/DOWNLOAD_API.md) |

## Roadmap

- **v1**: binary diffs, Kotlin unit tests for the boot protocol, pub.dev release.
- **v2**: iOS (needs an interpreter for changed Dart functions; separate design).

## License

MIT
