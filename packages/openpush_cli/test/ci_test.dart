import 'dart:io';

import 'package:openpush_cli/openpush_cli.dart';
import 'package:openpush_cli/src/version.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

void main() {
  test('openpush ci writes valid workflows wired to the project', () async {
    final repo = await Directory.systemTemp.createTemp('openpush-ci');
    addTearDown(() => repo.delete(recursive: true));
    final app = Directory(p.join(repo.path, 'apps', 'pos'))..createSync(recursive: true);
    File(p.join(app.path, 'pubspec.yaml')).writeAsStringSync('name: pos\nversion: 1.0.0+1\n');
    File(p.join(app.path, 'openpush.yaml')).writeAsStringSync('''
app_id: com.example.pos
public_key: abc
download_url: https://api.example.com/mobile
upload:
  type: s3
  bucket: b
''');
    await Process.run('git', ['init', '-q'], workingDirectory: repo.path);

    final previous = Directory.current;
    Directory.current = app;
    addTearDown(() => Directory.current = previous);
    expect(await runOpenPush(['ci', '--flutter-version', '3.47.9', '--flavor', 'prod']), 0);

    final dir = p.join(repo.path, '.github', 'workflows');
    for (final name in ['release', 'patch', 'manage', 'refresh']) {
      final text = File(p.join(dir, 'openpush-$name.yml')).readAsStringSync();
      expect(text, isNot(contains('__')), reason: '$name has an unreplaced placeholder');
      final yaml = loadYaml(text) as YamlMap;
      final env = yaml['env'] as YamlMap;
      expect(env['FLUTTER_VERSION'], '3.47.9');
      expect(env['OPENPUSH_S3_SECRET_ACCESS_KEY'], r'${{ secrets.OPENPUSH_S3_SECRET_ACCESS_KEY }}');
      final job = (yaml['jobs'] as YamlMap).values.single as YamlMap;
      expect(job['defaults']['run']['working-directory'], 'apps/pos');
    }
    final patch = File(p.join(dir, 'openpush-patch.yml')).readAsStringSync();
    expect(patch, contains('openpush patch --rollout "\$ROLLOUT" --channel "\$CHANNEL" --flavor prod'));
    expect(patch, contains('dart pub global activate openpush_cli $openpushCliVersion'));
    expect(await runOpenPush(['ci', '--flutter-version', '3.47.9']), 1, reason: 'refuses to overwrite without --force');
  });
}
