# openpush-server

A small, self-hosted server for openpush. CI uploads to it, devices download from it. It is meant for teams that have no S3 bucket at hand, or that don't want to add download routes to their own backend.

- **One container, ~20 MB.** It has no shell and runs as a non-root user.
- **No database.** Releases, patches and manifests are files, kept on a volume or in an S3-compatible bucket.
- **Download auth is pluggable:** `none`, `api-key`, or `jwt` (the app's own login token, via JWKS: Firebase, Supabase, Auth0, Cognito, Keycloak...).
- **Device events** go to the logs as JSON lines, and to PostHog if configured.

You don't need it when:
- You already have an S3 bucket plus a download route in your API. See [`docs/DOWNLOAD_API.md`](../../docs/DOWNLOAD_API.md).
- A CDN or public bucket is fine for you.

The protocol is the same in every setup, so you can move between them later without rebuilding the app. The `download_url` does change, though, because it is baked in at build time.

## What it trusts, and what it doesn't

Patches are signed in CI with your private key, which **never** goes to the server. Devices verify the signature and the SHA-256 before installing anything. So the server and its storage are **not trusted for integrity**: someone who takes over the server can withhold patches, but cannot ship code to your users.

The auth settings only decide who can *read* patches.

## Run it

From the repository root:

```bash
cp packages/openpush_server/deploy/.env.example packages/openpush_server/deploy/.env
# edit .env: at least OPENPUSH_UPLOAD_TOKEN and the download auth
docker compose -f packages/openpush_server/deploy/docker-compose.yml up -d --build
curl localhost:8080/readyz   # → ready
```

Put it behind HTTPS (a reverse proxy, a load balancer, or a platform that does it for you). Devices send their tokens to it.

### Fly.io (≈ free tier, São Paulo region)

```bash
fly launch --no-deploy -c packages/openpush_server/deploy/fly.toml --copy-config --name my-openpush
fly volumes create openpush_data --size 1 -c packages/openpush_server/deploy/fly.toml
fly secrets set OPENPUSH_UPLOAD_TOKEN=$(openssl rand -hex 32) OPENPUSH_API_KEYS=$(openssl rand -hex 16) \
  -c packages/openpush_server/deploy/fly.toml
fly deploy -c packages/openpush_server/deploy/fly.toml --dockerfile packages/openpush_server/Dockerfile
```

Railway, Render, Cloud Run, ECS and Kubernetes work the same way: build `packages/openpush_server/Dockerfile` with the repository root as context, set the environment, and mount a volume at `/data` (or use S3).

> With disk storage, run **one instance**. To run more than one, set `OPENPUSH_STORAGE=s3` so they share the same bucket.

## Wire up the app and CI

**1. `openpush.yaml`**

Use the same URL for upload and download:

```bash
openpush init --server https://openpush.example.com
```

```yaml
download_url: https://openpush.example.com
upload:
  type: http
  url: https://openpush.example.com
```

**2. CI**

Run `openpush ci`, then add the secret `OPENPUSH_TOKEN` with the value of `OPENPUSH_UPLOAD_TOKEN`. Locally, export the same variable before running `openpush release` or `openpush patch`.

**3. The app, by auth mode**

- **`none`:** nothing to add. `OpenPush.initialize()` is enough.
- **`api-key`:** build with the key. Use the same flag for `release` and `patch`:

  ```bash
  openpush release --dart-define=OPENPUSH_API_KEY=<one of OPENPUSH_API_KEYS>
  openpush patch   --dart-define=OPENPUSH_API_KEY=<same key>
  ```

  The default source sends it as `X-OpenPush-Api-Key`. Anyone who unpacks the APK can read the key. It keeps the endpoint from being public, but it does not identify a user.
- **`jwt`:** pass your login token:

  ```dart
  await OpenPush.initialize(
    source: HttpPatchSource(
      const String.fromEnvironment('OPENPUSH_DOWNLOAD_URL'),
      headers: () async => {'authorization': 'Bearer ${await FirebaseAuth.instance.currentUser?.getIdToken()}'},
    ),
  );
  ```

  Patches download only for signed-in users. Before login, the check gets a 401, which is reported as `openpush_check_failed`. The next start tries again.

**4. Events (optional)**

```dart
final report = HttpEventReporter.fromConfig(); // same URL and api key as the build
await OpenPush.initialize(onEvent: report.call);
```

For `jwt`, construct it with headers: `HttpEventReporter(url, headers: ...)`.

## Configuration

All configuration comes from environment variables.

| Variable | Default | |
|---|---|---|
| `OPENPUSH_UPLOAD_TOKEN` | **required** | Bearer token for CI (min. 16 chars). Give the same value to CI as `OPENPUSH_TOKEN`. |
| `OPENPUSH_DOWNLOAD_AUTH` | `none` | `none`, `api-key` or `jwt` |
| `OPENPUSH_API_KEYS` | | Comma separated. Keep several to rotate: add the new key, ship it in a release, and remove the old one later. |
| `OPENPUSH_JWT_JWKS_URL` | | HTTPS URL of the provider's JWKS (RS*, PS*, ES*, EdDSA). Cached 10 min; an unknown `kid` triggers a refetch. |
| `OPENPUSH_JWT_SECRET` | | Use instead of JWKS, for HS256/384/512 tokens (e.g. legacy Supabase). |
| `OPENPUSH_JWT_ISSUER` / `OPENPUSH_JWT_AUDIENCE` | | Checked when set. `exp` is always required. |
| `OPENPUSH_APPS` | any | Allowlist of applicationIds |
| `OPENPUSH_STORAGE` | `disk` | `disk` or `s3` |
| `OPENPUSH_DATA_DIR` | `/data` | For `disk` |
| `OPENPUSH_S3_BUCKET`, `_REGION`, `_ENDPOINT`, `_PREFIX` | | For `s3`. Any S3-compatible store works (AWS, R2, MinIO, GCS HMAC, B2...). |
| `OPENPUSH_S3_ACCESS_KEY_ID`, `_SECRET_ACCESS_KEY` | | or the standard `AWS_*` variables |
| `OPENPUSH_S3_PROXY_ARTIFACTS` | `false` | By default devices get a 302 to a 5-minute presigned URL. Set to `true` to stream through the server when devices can't reach the bucket. |
| `POSTHOG_API_KEY`, `POSTHOG_HOST` | | Forward events (batched every 5 s). `distinct_id` is the install id; no person profiles are created. |
| `OPENPUSH_LOG_EVENTS` | `true` | Events as JSON lines on stdout |
| `OPENPUSH_MAX_UPLOAD_MB` | `200` | |
| `PORT`, `HOST` | `8080`, `0.0.0.0` | |

## API

| Who | Request | |
|---|---|---|
| CI (upload token) | `PUT/GET /v1/apps/{app}/releases/{release}/release.json` | release record |
| CI | `PUT /v1/apps/{app}/releases/{release}/patches/{n}/{abi}/libapp.so.gz` | must be gzip |
| CI | `PUT/GET /v1/apps/{app}/releases/{release}/channels/{channel}/manifest` | must be a signed envelope |
| device (download auth) | `GET .../channels/{channel}/manifest` | `200` envelope, `404` no patch |
| device | `GET .../patches/{n}/{abi}/libapp.so.gz` | bytes, or `302` to S3 |
| device | `POST /v1/apps/{app}/events` | one event, or `{"events": [...]}` (≤ 100) |
| anyone | `GET /healthz`, `GET /readyz` | process up / storage reachable |

Devices never see release records, and nothing outside this layout is served. The disk layout matches the S3 key layout, so you can move from one to the other with `aws s3 sync /data s3://bucket`.
