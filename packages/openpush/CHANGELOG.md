## 0.1.0

First public release. Android only.

- Boots a patched `libapp.so` through `FlutterLoader`; crash-safe rollback to the bundled code, blocklist for dropped patches.
- Verifies the Ed25519-signed manifest, its expiry and the artifact SHA-256 before staging a patch.
- `PatchSource` contract with `HttpPatchSource` (custom headers, API key via `OPENPUSH_API_KEY`).
- Rollout buckets, revoke, and lifecycle events (`onEvent`), with `HttpEventReporter` for openpush-server.
