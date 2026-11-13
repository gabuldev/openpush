import 'canonical_json.dart';

/// One downloadable library for one ABI.
class PatchArtifact {
  const PatchArtifact({
    required this.url,
    required this.sha256,
    required this.size,
    this.encoding = 'gzip',
  });

  /// Absolute URL, or a path relative to the manifest URL.
  final String url;

  /// Hex SHA-256 of the file as served (i.e. of the compressed bytes).
  final String sha256;

  /// Size in bytes of the file as served.
  final int size;

  /// `gzip` or `identity`.
  final String encoding;

  factory PatchArtifact.fromJson(Map<String, Object?> json) => PatchArtifact(
        url: json['url'] as String,
        sha256: json['sha256'] as String,
        size: json['size'] as int,
        encoding: (json['encoding'] as String?) ?? 'gzip',
      );

  Map<String, Object?> toJson() => {
        'url': url,
        'sha256': sha256,
        'size': size,
        'encoding': encoding,
      };
}

/// What a device downloads to learn about the latest patch on a channel.
///
/// Devices verify fields in the order documented in `docs/ARCHITECTURE.md`
/// §4; keep [PatchManifest] free of anything a device does not need to make
/// that decision.
class PatchManifest {
  const PatchManifest({
    required this.appId,
    required this.releaseId,
    required this.engineRevision,
    required this.flutterVersion,
    required this.channel,
    required this.patchNumber,
    required this.rollout,
    required this.revoked,
    required this.artifacts,
    required this.createdAt,
    required this.expiresAt,
  });

  /// Default validity of a signed manifest. `openpush refresh` re-signs it.
  static const defaultValidity = Duration(days: 30);

  final String appId;
  final String releaseId;
  final String engineRevision;
  final String flutterVersion;
  final String channel;
  final int patchNumber;

  /// Percentage of devices that should take this patch, `0..100`.
  final int rollout;
  final bool revoked;

  /// Keyed by Android ABI (`arm64-v8a`, `armeabi-v7a`, `x86_64`).
  final Map<String, PatchArtifact> artifacts;
  final DateTime createdAt;

  /// Devices refuse the manifest after this instant. Stops a stale or
  /// compromised server from replaying an old signed manifest (for example,
  /// one from before a revoke) to devices that do not have the patch yet.
  final DateTime expiresAt;

  bool isExpired(DateTime now) => now.isAfter(expiresAt);

  factory PatchManifest.fromJson(Map<String, Object?> json) => PatchManifest(
        appId: json['app_id'] as String,
        releaseId: json['release_id'] as String,
        engineRevision: json['engine_revision'] as String,
        flutterVersion: json['flutter_version'] as String,
        channel: json['channel'] as String,
        patchNumber: json['patch_number'] as int,
        rollout: json['rollout'] as int,
        revoked: json['revoked'] as bool,
        artifacts: (json['artifacts'] as Map<String, Object?>).map(
          (abi, a) => MapEntry(abi, PatchArtifact.fromJson(a as Map<String, Object?>)),
        ),
        createdAt: DateTime.parse(json['created_at'] as String),
        expiresAt: DateTime.parse(json['expires_at'] as String),
      );

  Map<String, Object?> toJson() => {
        'app_id': appId,
        'release_id': releaseId,
        'engine_revision': engineRevision,
        'flutter_version': flutterVersion,
        'channel': channel,
        'patch_number': patchNumber,
        'rollout': rollout,
        'revoked': revoked,
        'artifacts': artifacts.map((abi, a) => MapEntry(abi, a.toJson())),
        'created_at': createdAt.toUtc().toIso8601String(),
        'expires_at': expiresAt.toUtc().toIso8601String(),
      };

  /// The bytes that get signed.
  String toCanonicalJson() => canonicalJson(toJson());

  /// Same manifest, re-dated: signed now, valid for [validity].
  PatchManifest resigned({Duration validity = defaultValidity, DateTime? now}) {
    final at = (now ?? DateTime.now()).toUtc();
    return copyWith(createdAt: at, expiresAt: at.add(validity));
  }

  PatchManifest copyWith({int? rollout, bool? revoked, DateTime? createdAt, DateTime? expiresAt}) => PatchManifest(
        appId: appId,
        releaseId: releaseId,
        engineRevision: engineRevision,
        flutterVersion: flutterVersion,
        channel: channel,
        patchNumber: patchNumber,
        rollout: rollout ?? this.rollout,
        revoked: revoked ?? this.revoked,
        artifacts: artifacts,
        createdAt: createdAt ?? this.createdAt,
        expiresAt: expiresAt ?? this.expiresAt,
      );
}
