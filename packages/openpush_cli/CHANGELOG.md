## 0.1.0

First public release.

- `init`, `release` (APK or `--aab`), `patch`, `rollout`, `revoke`, `refresh`, `serve`.
- Uploads to S3-compatible storage (SigV4) or an openpush server over HTTP.
- `ci`: generates GitHub Actions workflows for release, patch, rollout/revoke and weekly refresh.
- Forwards flavors, targets, dart-defines and extra build flags identically to releases and patches.
