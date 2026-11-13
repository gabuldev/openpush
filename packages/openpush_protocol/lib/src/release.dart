/// A store build registered with the server. Patches are made against it.
class ReleaseRecord {
  const ReleaseRecord({
    required this.appId,
    required this.releaseId,
    required this.flutterVersion,
    required this.engineRevision,
    required this.frameworkRevision,
    required this.abis,
    required this.createdAt,
  });

  final String appId;

  /// `versionName+versionCode`, e.g. `1.2.0+42`.
  final String releaseId;
  final String flutterVersion;
  final String engineRevision;
  final String frameworkRevision;
  final List<String> abis;
  final DateTime createdAt;

  factory ReleaseRecord.fromJson(Map<String, Object?> json) => ReleaseRecord(
        appId: json['app_id'] as String,
        releaseId: json['release_id'] as String,
        flutterVersion: json['flutter_version'] as String,
        engineRevision: json['engine_revision'] as String,
        frameworkRevision: json['framework_revision'] as String,
        abis: (json['abis'] as List).cast<String>(),
        createdAt: DateTime.parse(json['created_at'] as String),
      );

  Map<String, Object?> toJson() => {
        'app_id': appId,
        'release_id': releaseId,
        'flutter_version': flutterVersion,
        'engine_revision': engineRevision,
        'framework_revision': frameworkRevision,
        'abis': abis,
        'created_at': createdAt.toUtc().toIso8601String(),
      };
}
