import 'dart:io';
import 'dart:isolate';

import 'package:openpush_cli/src/version.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

void main() {
  test('openpushCliVersion matches pubspec.yaml', () async {
    // Not relative to Directory.current: other tests change it while running.
    final lib = await Isolate.resolvePackageUri(Uri.parse('package:openpush_cli/openpush_cli.dart'));
    final pubspec = File(p.join(p.dirname(p.dirname(lib!.toFilePath())), 'pubspec.yaml'));
    final yaml = loadYaml(pubspec.readAsStringSync()) as YamlMap;
    expect(yaml['name'], 'openpush_cli');
    expect(openpushCliVersion, yaml['version']);
  });
}
