# openpush_cli

The `openpush` command for [openpush](https://github.com/gabuldev/openpush), open source code push for Flutter.

It builds releases and patches with your Flutter SDK, signs manifests with
Ed25519, uploads them to an S3-compatible bucket or to
[openpush-server](https://github.com/gabuldev/openpush/tree/main/packages/openpush_server), and writes
GitHub Actions workflows for your project.

```sh
dart pub global activate openpush_cli
openpush --help
```

| Command | |
|---|---|
| `openpush init` | create `openpush.yaml` and the signing key |
| `openpush release` | build the store version (APK, or AAB with `--aab`) and register it |
| `openpush patch` | build, sign and upload the next patch (`--rollout 10` for a partial rollout) |
| `openpush rollout <patch> <percent>` | change the rollout of a patch |
| `openpush revoke <patch>` | stop serving a patch; devices roll back to the release |
| `openpush refresh` | re-sign manifests before they expire |
| `openpush ci` | write GitHub Actions workflows for all of the above |
| `openpush serve` | local server for development |

Pass the same build options to `release` and `patch`: `--flavor`, `-t`,
`--dart-define`, `--dart-define-from-file`, and anything after `--`.

See the [full guide](https://github.com/gabuldev/openpush#readme).
