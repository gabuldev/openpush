import 'package:args/args.dart';
import 'package:openpush_cli/src/build.dart';
import 'package:test/test.dart';

void main() {
  ArgResults parse(List<String> args) {
    final parser = ArgParser();
    addBuildOptions(parser);
    return parser.parse(args);
  }

  test('flavor, target, defines and trailing args reach flutter build', () {
    final args = parse([
      '--flavor',
      'prod',
      '-t',
      'lib/main_prod.dart',
      '--dart-define=API=https://x',
      '--dart-define',
      'ENV=prod',
      '--',
      '--obfuscate',
      '--split-debug-info=build/symbols',
    ]);
    expect(forwardedBuildArgs(args), [
      '--flavor',
      'prod',
      '-t',
      'lib/main_prod.dart',
      '--dart-define=API=https://x',
      '--dart-define=ENV=prod',
      '--obfuscate',
      '--split-debug-info=build/symbols',
    ]);
  });

  test('build name and number come from forwarded args, else pubspec', () {
    expect(versionFrom(['--build-name', '2.0.0', '--build-number=9'], ('1.0.0', '1')), ('2.0.0', '9'));
    expect(versionFrom([], ('1.0.0', '1')), ('1.0.0', '1'));
  });
}
