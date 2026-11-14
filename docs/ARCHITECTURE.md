# openpush architecture

This document is the contract between the three parts of openpush: the
Flutter plugin that runs on the device, the CLI that produces releases and
patches, and the server that distributes them. If the code and this document
disagree, one of them has a bug.

## 1. The mechanism

In release mode Flutter compiles all Dart code to a native shared library:

- Android: `lib/<abi>/libapp.so` inside the APK (one per ABI).

The engine does **not** link against this library. It `dlopen()`s it at
startup using a path from the shell arguments:

```
--aot-shared-library-name=<path or name>
```

The argument may be repeated. The engine tries each value in order and keeps
the first one it can open and whose snapshot is valid. On Android,
`FlutterLoader.ensureInitializationComplete(context, args)` builds the final
argument list as:

```
[ args passed by the caller ... ]
--aot-shared-library-name=libapp.so
--aot-shared-library-name=<nativeLibraryDir>/libapp.so
```

So a caller-supplied `--aot-shared-library-name=/data/user/0/<pkg>/files/openpush/...` is
tried **first**, and the bundled library remains the fallback.

openpush installs its own `FlutterLoader` subclass through
`FlutterInjector.setInstance(...)` from a `ContentProvider`, which Android
initialises before `Application.onCreate()` and therefore before any
`FlutterEngine` exists. The subclass prepends the patch argument when, and
only when, a verified patch is ready to boot. The app's `MainActivity`,
`Application` and `main.dart` are untouched.

### Constraints that follow from the mechanism

1. **Same engine, same compiler.** `libapp.so` is a Dart AOT snapshot. The
   Dart VM refuses a snapshot produced by a different `gen_snapshot`
   (version hash mismatch). A patch must be built with the exact Flutter SDK
   revision of the release it targets. The CLI enforces this; the device
   re-checks it against the manifest.
2. **Dart only.** Native code, plugins, Gradle config, `AndroidManifest`,
   assets declared at build time and the Flutter version cannot change.
3. **Per ABI.** A patch carries one `libapp.so` per ABI the release shipped
   (`arm64-v8a`, `armeabi-v7a`, `x86_64`). The device downloads only its own.
4. **Next cold start.** The engine loads the library once per process. A
   patch becomes active on the next launch, never mid-session.

## 2. Vocabulary

| Term | Meaning |
|------|---------|
| **App** | One `applicationId`. Has an Ed25519 key pair; the public key is embedded in every release, the private key stays with the developer/CI. |
| **Release** | One store build: `applicationId` + `versionName` + `versionCode`, built from a known Flutter revision. Identified by `release_id`. The base `libapp.so` per ABI is kept server side. |
| **Patch** | A new `libapp.so` set for one release. Monotonic `patch_number` within the release, starting at 1. |
| **Channel** | Routing label (`stable`, `beta`, ...). An app build asks for patches on one channel. |
| **Manifest** | Signed JSON the device downloads to learn about the latest patch. |
| **Rollout** | Percentage `0..100`. A device computes a stable bucket from its install id and takes the patch if `bucket < rollout`. |

## 3. Patch lifecycle on the device

```
                 check()                verify()               next cold start
 ┌──────┐  ───────────────►  ┌─────────────┐  ──────────►  ┌─────────┐  ─────────►  ┌─────────┐
 │ none │                    │ downloading │               │ staged  │              │ booting │
 └──────┘  ◄───────────────  └─────────────┘  ◄──────────  └─────────┘              └────┬────┘
            failure / abort                   bad signature                               │
                                               or hash                   first frame OK   │   process died twice
                                                                        ┌─────────────────┴───────────────┐
                                                                        ▼                                 ▼
                                                                   ┌────────┐                       ┌──────────┐
                                                                   │ active │                       │ rolled   │
                                                                   └────────┘                       │ back     │
                                                                                                    └──────────┘
```

State lives in `<filesDir>/openpush/state.json`, written atomically
(write temp + rename). Patch files live in
`<filesDir>/openpush/patches/<patch_number>/<abi>/libapp.so`.

### Boot protocol (crash-safe rollback)

Handled entirely in Kotlin so that it works even when Dart never starts.

1. Loader reads `state.json`. If `staged` or `active` patch exists and
   `boot_failures < 2`, it increments `boot_attempts`, writes the file, and
   prepends the patch path.
2. The Dart side, after the first frame (or the app explicitly via
   `OpenPush.markBootSuccessful()`), asks the plugin to mark the boot as
   healthy: `boot_attempts = 0`, `state = active`.
3. If the process dies before step 2, the next launch sees
   `boot_attempts > 0`, counts it as a failure, and after the second failure
   deletes the patch and boots the bundled library. No network needed.

A patch is also dropped, before boot, when the manifest's `release_id` or
`engine_revision` does not match the running app.

## 4. Manifest

Served at `GET /v1/apps/{app_id}/releases/{release_id}/channels/{channel}/manifest`.
The body is a JSON object with two top-level keys: the canonical payload and
its signature.

```json
{
  "payload": "<base64url of the canonical JSON below>",
  "signature": "<base64url Ed25519 signature of payload bytes>"
}
```

Canonical payload (keys sorted, no whitespace):

```json
{
  "app_id": "com.example.app",
  "release_id": "1.2.0+42",
  "engine_revision": "abcdef1234...",
  "flutter_version": "3.38.0",
  "channel": "stable",
  "patch_number": 3,
  "rollout": 100,
  "revoked": false,
  "artifacts": {
    "arm64-v8a":   { "url": "...", "sha256": "...", "size": 12345678 },
    "armeabi-v7a": { "url": "...", "sha256": "...", "size": 11111111 },
    "x86_64":      { "url": "...", "sha256": "...", "size": 13333333 }
  },
  "created_at": "2026-11-04T12:00:00Z",
  "expires_at": "2026-12-04T12:00:00Z"
}
```

Device checks, in this order, and stops at the first failure:

1. Signature verifies with the public key compiled into the app.
2. `app_id` equals the running `applicationId`.
3. `release_id` equals `versionName+versionCode` of the running app.
4. `engine_revision` equals the engine the app was built with.
5. `expires_at` is in the future (see DOWNLOAD_API.md, "Manifest expiry").
   `revoked` is false. A revoked manifest with `patch_number` equal to the
   active patch triggers a rollback on next launch.
6. `patch_number` is greater than the active one.
7. The patch is not in this device's `bad_patches` (dropped before).
   Rollout bucket admits this device.
8. After download: `sha256` and `size` of the artifact match.

The download URL, public key, channel and `engine_revision` reach the app as
`--dart-define`s (`OPENPUSH_DOWNLOAD_URL`, `OPENPUSH_PUBLIC_KEY`, `OPENPUSH_CHANNEL`,
`OPENPUSH_ENGINE_REVISION`) that the CLI passes to `flutter build`. The
plugin reads them with `String.fromEnvironment`; a build made without the
CLI has none and the plugin stays inactive. No generated files, no secrets
in the project.

The `sha256` check is what protects the download. The signature protects
the manifest. The artifact URL may therefore be a plain CDN or static file
server with no auth.

## 5. CLI

```
openpush init                 # creates openpush.yaml and the key pair
openpush release [--aab]      # flutter build apk|appbundle with the dart-defines; registers release + keeps base libapp.so per ABI
openpush patch   [--channel] [--rollout] # same build; checks engine matches the release; uploads; signs manifest
openpush rollout <n> <pct>    # re-signs the manifest with a new rollout percentage
openpush revoke  <n>          # re-signs the manifest as revoked
openpush serve   [--dir]      # reference server over a directory
```

`--flavor`, `-t`, `--dart-define` and `--dart-define-from-file` are
forwarded to `flutter build`, as is anything after `--` (`--obfuscate`,
`--build-number`, ...). A patch must use the same values as its release.

`openpush.yaml` (committed):

```yaml
app_id: com.example.app
public_key: <base64url>
download_url: https://api.example.com/mobile   # devices (your API, see DOWNLOAD_API.md)
upload:                                        # CLI / CI
  type: s3                                     # or: http (openpush serve)
  bucket: my-patches
  region: auto
  endpoint: https://<account>.r2.cloudflarestorage.com   # omit for AWS
```

S3 credentials come from `OPENPUSH_S3_ACCESS_KEY_ID` /
`OPENPUSH_S3_SECRET_ACCESS_KEY` (or the standard `AWS_*`, including
`AWS_SESSION_TOKEN` for CI OIDC). Upload and download are separate on
purpose: CI writes with private credentials; devices read through your API.

The Flutter revision is not pinned in the file: `openpush release` records
the engine revision of the build in the release record, and `openpush patch`
refuses to run with a different one.

The private key is stored in `~/.openpush/keys/<app_id>.pem` and may be
provided via `OPENPUSH_PRIVATE_KEY` in CI.

### Why the CLI rebuilds instead of diffing source

The only artifact that matters is `libapp.so`, and the only way to get a
valid one is to run `flutter build` with the pinned SDK. The CLI's job is to
make sure the inputs are identical to the release except for Dart source.

### Size

v0 ships the full `libapp.so`, gzip-compressed (typically 3–8 MB per ABI).
Binary diffs against the release base (`bsdiff`-style) are planned for v1
and will reduce this to hundreds of KB; the manifest format already has
room for `diff_from` / `diff_url` fields.

## 6. Storage and download

Storage is intentionally dumb: it holds objects and signs nothing. Signing
happens in the CLI, so a compromised bucket or API cannot push code.

Object keys (shared by `openpush serve`, S3 and the download API):

```
v1/apps/{app}/releases/{release}/release.json                      release record   cache: no-cache
v1/apps/{app}/releases/{release}/patches/{n}/{abi}/libapp.so.gz    artifact         cache: immutable
v1/apps/{app}/releases/{release}/channels/{ch}/manifest            signed manifest  cache: max-age=60
```

Devices fetch through a `PatchSource`. The default `HttpPatchSource`
implements the HTTP contract in [DOWNLOAD_API.md](DOWNLOAD_API.md): your
API authenticates the request, returns the manifest and redirects artifact
downloads to presigned URLs. Apps with their own API client implement
`PatchSource` directly.

`openpush serve` implements the same paths over a directory, with optional
bearer tokens for writes (`--token`) and reads (`--read-token`), for local
development.

## 7. Store policy

Google Play's Device and Network Abuse policy forbids downloading executable
code (dex, JAR, .so) from outside Play, except for code "that runs in a
virtual machine or an interpreter". `libapp.so` is a Dart AOT snapshot
executed by the Dart VM, which is the same argument commercial code push
products for Flutter rely on. It has not been tested in court or in a Play
appeal that we know of. Users of openpush should read the policy and decide
for themselves; this project does not give legal advice.

## 8. Roadmap

- **v0 (now)**: Android, full `libapp.so` per patch, local dev server,
  signed manifests, rollout, revoke, crash-safe rollback. Example app.
- **v0 also**: S3-compatible upload, download through your API
  (`PatchSource`), manifest expiry, analytics events.
- **v1**: binary diffs, Play-compatible release flow (AAB + bundletool to
  extract per-ABI bases), CI recipes, hosted reference server.
- **v2**: iOS. Requires an interpreter for changed Dart functions inside the
  engine; a separate design document will cover it.
