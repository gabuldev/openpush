# openpush

Flutter plugin for [openpush](https://github.com/gabuldev/openpush), open
source code push for Flutter. Android only for now.

```dart
await OpenPush.initialize(
  source: HttpPatchSource(
    const String.fromEnvironment('OPENPUSH_DOWNLOAD_URL'),
    headers: () async => {'authorization': 'Bearer ${await auth.token()}'},
  ),
  onEvent: (e) => analytics.track(e.name, e.properties),
);
```

Build your app with the `openpush` CLI (`openpush release` / `openpush patch`);
it passes the public key and engine revision the plugin needs. See the
[repository README](../../README.md) and [docs](../../docs).
