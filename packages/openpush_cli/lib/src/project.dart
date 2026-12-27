import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'errors.dart';
import 'registry.dart';
import 'storage/http_storage.dart';
import 'storage/s3_storage.dart';
import 'storage/storage.dart';

/// `openpush.yaml` plus what the CLI derives from the Flutter project around it.
class Project {
  Project({
    required this.root,
    required this.appId,
    required this.downloadUrl,
    required this.publicKey,
    required this.upload,
  });

  final Directory root;
  final String appId;

  /// Base URL devices download from. Baked into builds as OPENPUSH_DOWNLOAD_URL.
  final String downloadUrl;
  final String publicKey;

  /// The `upload:` section of openpush.yaml.
  final Map<String, Object?> upload;

  /// Opens the storage the CLI writes to, from the `upload:` section.
  Registry openRegistry() => Registry(_openStorage());

  Storage _openStorage() {
    String need(String key) =>
        (upload[key] as String?) ??
        (throw OpenPushError('openpush.yaml `upload.$key` is required for type ${upload['type']}'));
    switch (upload['type']) {
      case 'http':
        return HttpStorage(need('url'));
      case 's3':
        final endpoint = upload['endpoint'] as String?;
        return S3Storage(
          bucket: need('bucket'),
          region: (upload['region'] as String?) ?? 'us-east-1',
          endpoint: endpoint == null ? null : Uri.parse(endpoint),
          prefix: (upload['prefix'] as String?) ?? '',
          credentials: S3Credentials.fromEnvironment(),
        );
      default:
        throw OpenPushError('openpush.yaml `upload.type` must be `s3` or `http`, got `${upload['type']}`');
    }
  }

  File get configFile => File(p.join(root.path, 'openpush.yaml'));
  File get pubspec => File(p.join(root.path, 'pubspec.yaml'));

  /// Local, git-ignored working data: release records and base libraries.
  Directory get workDir => Directory(p.join(root.path, '.openpush'));

  static Future<Project> load([Directory? from]) async {
    final root = _findRoot(from ?? Directory.current);
    final file = File(p.join(root.path, 'openpush.yaml'));
    if (!file.existsSync()) {
      throw const OpenPushError('openpush.yaml not found; run `openpush init` in your Flutter project');
    }
    final yaml = loadYaml(await file.readAsString()) as YamlMap;
    String need(String key) => (yaml[key] as String?) ?? (throw OpenPushError('openpush.yaml is missing `$key`'));

    // `server:` is the single-URL shorthand: openpush serve for both directions.
    final legacy = yaml['server'] as String?;
    final uploadYaml = yaml['upload'] as YamlMap?;
    final upload =
        uploadYaml != null
            ? {for (final e in uploadYaml.entries) e.key as String: e.value?.toString()}
            : legacy != null
            ? <String, Object?>{'type': 'http', 'url': legacy}
            : throw const OpenPushError('openpush.yaml needs an `upload:` section');
    return Project(
      root: root,
      appId: need('app_id'),
      publicKey: need('public_key'),
      downloadUrl: (yaml['download_url'] as String?) ?? legacy ?? need('download_url'),
      upload: upload,
    );
  }

  static Directory _findRoot(Directory start) {
    var dir = start.absolute;
    while (true) {
      if (File(p.join(dir.path, 'pubspec.yaml')).existsSync()) return dir;
      final parent = dir.parent;
      if (parent.path == dir.path) {
        throw const OpenPushError('not inside a Flutter project (no pubspec.yaml found)');
      }
      dir = parent;
    }
  }

  /// `version: 1.2.0+42` from pubspec, as (buildName, buildNumber).
  Future<(String, String)> pubspecVersion() async {
    final yaml = loadYaml(await pubspec.readAsString()) as YamlMap;
    final version = yaml['version']?.toString();
    if (version == null) throw const OpenPushError('pubspec.yaml has no `version:`');
    final parts = version.split('+');
    return (parts[0], parts.length > 1 ? parts[1] : '1');
  }

  /// `applicationId` from `android/app/build.gradle(.kts)`.
  static String? detectApplicationId(Directory root) {
    for (final name in ['build.gradle.kts', 'build.gradle']) {
      final file = File(p.join(root.path, 'android', 'app', name));
      if (!file.existsSync()) continue;
      final match = RegExp(r'''applicationId\s*=?\s*["']([^"']+)["']''').firstMatch(file.readAsStringSync());
      if (match != null) return match.group(1);
    }
    return null;
  }
}
