import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;

import '../errors.dart';
import '../keystore.dart';
import '../project.dart';

class InitCommand extends Command<int> {
  InitCommand() {
    argParser
      ..addOption(
        'server',
        help: 'openpush-server (or `openpush serve`) URL, used for both upload and download.',
        defaultsTo: 'http://127.0.0.1:8080',
      )
      ..addOption('s3-bucket', help: 'Upload to this S3-compatible bucket instead of an openpush server.')
      ..addOption('s3-endpoint', help: 'S3-compatible endpoint (R2, MinIO, GCS...). Omit for AWS S3.')
      ..addOption('s3-region', defaultsTo: 'us-east-1', help: 'Bucket region (`auto` for Cloudflare R2).')
      ..addOption('download-url', help: 'Public base URL devices download from (CDN, public bucket or your API).')
      ..addOption('app-id', help: 'Android applicationId; detected from android/app/build.gradle(.kts) when omitted.');
  }

  @override
  String get name => 'init';
  @override
  String get description => 'Create openpush.yaml and a signing key pair for this app.';

  @override
  Future<int> run() async {
    final root = Directory.current;
    final config = File(p.join(root.path, 'openpush.yaml'));
    if (config.existsSync()) throw OpenPushError('${config.path} already exists');
    if (!File(p.join(root.path, 'pubspec.yaml')).existsSync()) {
      throw const OpenPushError('run this inside a Flutter project');
    }
    final appId =
        argResults!['app-id'] as String? ??
        Project.detectApplicationId(root) ??
        (throw const OpenPushError('could not detect applicationId; pass --app-id'));

    final keystore = Keystore();
    final key = await keystore.create(appId);
    final args = argResults!;
    final bucket = args['s3-bucket'] as String?;
    final String uploadSection;
    final String downloadUrl;
    if (bucket != null) {
      downloadUrl =
          args['download-url'] as String? ??
          (throw const OpenPushError('with --s3-bucket, also pass --download-url (the public URL devices read from)'));
      final endpoint = args['s3-endpoint'] as String?;
      uploadSection = [
        'upload:',
        '  type: s3',
        '  bucket: $bucket',
        '  region: ${args['s3-region']}',
        if (endpoint != null) '  endpoint: $endpoint',
        '  # credentials: OPENPUSH_S3_ACCESS_KEY_ID / OPENPUSH_S3_SECRET_ACCESS_KEY (or AWS_*) in the environment',
      ].join('\n');
    } else {
      final server = args['server'] as String;
      downloadUrl = args['download-url'] as String? ?? server;
      uploadSection =
          'upload:\n  type: http\n  url: $server\n  # token: OPENPUSH_TOKEN in the environment, if the server requires one';
    }
    await config.writeAsString('''
# openpush configuration. Safe to commit: it holds no secrets.
app_id: $appId
public_key: ${key.publicKeyBase64()}

# Where devices download manifests and patches from. Baked into every build.
download_url: $downloadUrl

# Where the CLI writes them (your machine or CI).
$uploadSection
''');
    final gitignore = File(p.join(root.path, '.gitignore'));
    if (gitignore.existsSync() && !(await gitignore.readAsString()).contains('.openpush/')) {
      await gitignore.writeAsString('\n# openpush local build data\n.openpush/\n', mode: FileMode.append);
    }

    stdout
      ..writeln('wrote ${config.path}')
      ..writeln('private key: ${keystore.pathFor(appId)}  (keep it; back it up; never commit it)')
      ..writeln('')
      ..writeln('next:')
      ..writeln('  flutter pub add openpush')
      ..writeln('  call OpenPush.initialize() in main()')
      ..writeln('  openpush release        # build the store version')
      ..writeln('  openpush patch          # after changing Dart code')
      ..writeln('')
      ..writeln('CI: `openpush ci` writes GitHub Actions workflows; you only add the secrets.');
    return 0;
  }
}
