# Download API contract

Devices get patches from **your backend**, through routes you add to the API
you already run. Your authentication, your infrastructure, no new service.
The files themselves stay in a **private** bucket that only your CI (upload)
and your API (download) can reach.

```
   CI                         private bucket                 your API                    app
 ──────                       ──────────────                 ────────                    ───
 openpush patch ──S3 PUT──►  manifest + libapp.so.gz  ◄─read─  GET …/manifest   ◄──auth──  PatchSource
 (signs with the                                      ◄presign GET …/libapp.so.gz ─302──►  (follows to the
  private key)                                                                              presigned URL)
```

## Why this is safe even if the API is compromised

Two independent layers:

1. **Your API decides who may download.** Any auth: session, JWT, API key,
   mTLS. Devices never hold bucket credentials or permanent URLs.
2. **The signature decides what may be installed.** The manifest is signed
   by the private key that lives only in CI. The app verifies it with the
   public key compiled into the release, then checks the artifact's size and
   SHA-256 against the signed manifest. A compromised API, CDN or bucket can
   withhold a patch; it cannot change one or install its own.

## Routes

`{base}` is whatever you set as `download_url` in `openpush.yaml`, e.g.
`https://api.example.com/mobile`. Paths below are fixed by the protocol.

### 1. Manifest

```
GET {base}/v1/apps/{app_id}/releases/{release_id}/channels/{channel}/manifest
```

`release_id` is `versionName+versionCode`, URL-encoded (`1.2.0%2B42`).

Respond with the object stored at the same key in the bucket
(`v1/apps/{app_id}/releases/{release_id}/channels/{channel}/manifest`,
with `release_id` decoded), **byte for byte**:

| Status | Meaning |
|---|---|
| `200` + `{"payload": "...", "signature": "..."}` | latest signed manifest |
| `204` or `404` | no patch for this release/channel |
| `401` / `403` | not allowed; the app keeps what it has and retries next start |

Do not edit the payload: any change breaks the signature and the device
rejects it. To give different devices different patches (betas, per-tenant
rollouts), keep several channels and choose which manifest to return.

### 2. Artifact

```
GET {base}/v1/apps/{app_id}/releases/{release_id}/patches/{n}/{abi}/libapp.so.gz
```

Either stream the object, or (recommended) answer `302` with a presigned
GET URL that expires in a few minutes. The app drops your `Authorization`
and `X-OpenPush-*` headers when a redirect leaves your API's origin, so
your tokens never reach the bucket or CDN.

### Request headers the app sends

Besides whatever your `headers` callback returns:

| Header | Example |
|---|---|
| `X-OpenPush-App-Id` | `com.example.app` |
| `X-OpenPush-Release-Id` | `1.2.0+42` |
| `X-OpenPush-Channel` | `stable` |
| `X-OpenPush-Abi` | `arm64-v8a` |
| `X-OpenPush-Install-Id` | random UUID per install |
| `X-OpenPush-Current-Patch` | `3` (absent when none) |

## In the app

```dart
await OpenPush.initialize(
  source: HttpPatchSource(
    const String.fromEnvironment('OPENPUSH_DOWNLOAD_URL'), // set by the CLI from download_url
    headers: () async => {'authorization': 'Bearer ${await auth.currentToken()}'},
  ),
);
```

If your app talks to its API through its own client (Dio with interceptors,
GraphQL, gRPC...), implement `PatchSource` instead: two methods, one returns
the envelope, the other the artifact bytes. The plugin verifies everything
either way.

## Examples

- Dart (shelf), runnable: [`examples/download_api`](../examples/download_api/bin/server.dart)
- Node (Express + AWS SDK v3), the same two routes:

```js
import { S3Client, GetObjectCommand } from '@aws-sdk/client-s3';
import { getSignedUrl } from '@aws-sdk/s3-request-presigner';

const s3 = new S3Client({});                     // your usual config
const Bucket = process.env.OPENPUSH_BUCKET;
const key = (req) => decodeURIComponent(req.path.replace(/^\/mobile\//, ''));

app.get(/^\/mobile\/v1\/apps\/[^/]+\/releases\/[^/]+\/channels\/[^/]+\/manifest$/, requireUser, async (req, res) => {
  try {
    const obj = await s3.send(new GetObjectCommand({ Bucket, Key: key(req) }));
    res.type('application/json').set('cache-control', 'private, max-age=60').send(await obj.Body.transformToString());
  } catch (e) {
    if (e.name === 'NoSuchKey') return res.sendStatus(404);
    throw e;
  }
});

app.get(/^\/mobile\/v1\/apps\/[^/]+\/releases\/[^/]+\/patches\/\d+\/[a-z0-9_-]+\/libapp\.so\.gz$/, requireUser, async (req, res) => {
  res.redirect(302, await getSignedUrl(s3, new GetObjectCommand({ Bucket, Key: key(req) }), { expiresIn: 300 }));
});
```

## Manifest expiry

Every manifest carries a signed `expires_at` (30 days by default, `--validity`
to change). Devices refuse an expired manifest, so a stale or compromised
backend cannot replay an old manifest (for example one from before a revoke)
to devices that do not have that patch yet. Re-sign on a schedule:

```yaml
# .github/workflows/openpush-refresh.yml
on: { schedule: [{ cron: '0 6 * * 1' }] }   # weekly
jobs:
  refresh:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - run: dart pub global activate openpush_cli && openpush refresh
        env:
          OPENPUSH_PRIVATE_KEY: ${{ secrets.OPENPUSH_PRIVATE_KEY }}
          OPENPUSH_S3_ACCESS_KEY_ID: ${{ secrets.OPENPUSH_S3_ACCESS_KEY_ID }}
          OPENPUSH_S3_SECRET_ACCESS_KEY: ${{ secrets.OPENPUSH_S3_SECRET_ACCESS_KEY }}
```

What expiry does **not** do: a device already running a patch only learns of
a revoke when it receives a fresh manifest. If your backend stops answering,
devices keep the patch they have. Forcing a rollback when the backend is
unreachable would also strip good patches from offline users, so openpush
does not do it.
