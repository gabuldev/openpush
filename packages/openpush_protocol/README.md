# openpush_protocol

Shared definitions for [openpush](https://github.com/gabuldev/openpush), open source code push for Flutter:
patch manifests, signed envelopes (Ed25519 over canonical JSON), rollout
buckets, and the server path layout.

The plugin, the CLI and openpush-server all depend on it, so they cannot
drift apart. You only need it directly if you write your own download API or
tooling in Dart. See [docs/ARCHITECTURE.md](https://github.com/gabuldev/openpush/blob/main/docs/ARCHITECTURE.md)
and [docs/DOWNLOAD_API.md](https://github.com/gabuldev/openpush/blob/main/docs/DOWNLOAD_API.md).
