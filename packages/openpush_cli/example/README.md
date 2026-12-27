# Example

Inside a Flutter app:

```sh
dart pub global activate openpush_cli
flutter pub add openpush

openpush init --server https://openpush.example.com
openpush ci                   # optional: GitHub Actions workflows

openpush release --aab        # ship this build to Play
# ...fix some Dart code...
openpush patch --rollout 10   # 10% of installs
openpush rollout 1 100        # everyone
```

See the [full guide](https://github.com/gabuldev/openpush#readme).
