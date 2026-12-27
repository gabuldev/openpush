import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;

import '../errors.dart';
import '../flutter_sdk.dart';
import '../keystore.dart';
import '../project.dart';
import '../version.dart';

/// Writes GitHub Actions workflows for this project. After that, the only
/// thing left is creating the repository secrets the command lists.
class CiCommand extends Command<int> {
  CiCommand() {
    argParser
      ..addOption('provider', allowed: ['github'], defaultsTo: 'github')
      ..addOption(
        'flutter-version',
        help: 'Flutter version CI uses. Defaults to the one on this machine; must match your releases.',
      )
      ..addOption('flavor', help: 'Product flavor every build uses.')
      ..addOption('target', abbr: 't', help: 'Entry point every build uses.')
      ..addOption('dart-define-from-file', help: 'Defines file every build uses (committed to the repo).')
      ..addOption(
        'cli-version',
        defaultsTo: openpushCliVersion,
        help: 'openpush_cli version the workflows install from pub.dev.',
      )
      ..addOption(
        'cli-ref',
        help: 'Install the CLI from this git ref of github.com/gabuldev/openpush instead of pub.dev.',
      )
      ..addFlag('force', help: 'Overwrite existing openpush workflows.');
  }

  @override
  String get name => 'ci';
  @override
  String get description => 'Generate GitHub Actions workflows for release, patch, rollout/revoke and refresh.';

  @override
  Future<int> run() async {
    final args = argResults!;
    final project = await Project.load();
    final repoRoot = await _gitRoot(project.root);
    final appDir = p.relative(project.root.path, from: repoRoot.path);
    final flutterVersion =
        args['flutter-version'] as String? ?? (await FlutterSdk.fromEnvironment().version()).flutterVersion;

    final buildArgs = [
      if (args['flavor'] != null) '--flavor ${args['flavor']}',
      if (args['target'] != null) '-t ${args['target']}',
      if (args['dart-define-from-file'] != null) '--dart-define-from-file=${args['dart-define-from-file']}',
    ].join(' ');

    final uploadSecrets = switch (project.upload['type']) {
      's3' => ['OPENPUSH_S3_ACCESS_KEY_ID', 'OPENPUSH_S3_SECRET_ACCESS_KEY'],
      'http' => ['OPENPUSH_TOKEN'],
      _ => <String>[],
    };

    final vars = _Vars(
      appDir: appDir,
      flutterVersion: flutterVersion,
      cliInstall: switch (args['cli-ref'] as String?) {
        final ref? =>
          'dart pub global activate --source git https://github.com/gabuldev/openpush.git '
              '--git-path packages/openpush_cli --git-ref $ref',
        null => 'dart pub global activate openpush_cli ${args['cli-version']}',
      },
      buildArgs: buildArgs,
      uploadEnv: uploadSecrets.map((s) => '  $s: \${{ secrets.$s }}').join('\n'),
    );

    final dir = Directory(p.join(repoRoot.path, '.github', 'workflows'));
    await dir.create(recursive: true);
    final files = {
      'openpush-release.yml': _release,
      'openpush-patch.yml': _patch,
      'openpush-manage.yml': _manage,
      'openpush-refresh.yml': _refresh,
    };
    for (final e in files.entries) {
      final file = File(p.join(dir.path, e.key));
      if (file.existsSync() && !(args['force'] as bool)) {
        throw OpenPushError('${p.relative(file.path)} already exists; pass --force to overwrite');
      }
    }
    for (final e in files.entries) {
      await File(p.join(dir.path, e.key)).writeAsString(vars.apply(e.value));
      stdout.writeln('wrote ${p.relative(p.join(dir.path, e.key))}');
    }

    final keyPath = Keystore().pathFor(project.appId);
    stdout
      ..writeln('')
      ..writeln('Create these repository secrets (Settings → Secrets and variables → Actions):')
      ..writeln('')
      ..writeln('  OPENPUSH_PRIVATE_KEY            gh secret set OPENPUSH_PRIVATE_KEY < $keyPath');
    for (final s in uploadSecrets) {
      stdout.writeln('  ${s.padRight(32)}gh secret set $s');
    }
    stdout
      ..writeln('')
      ..writeln('')
      ..writeln('Optional:')
      ..writeln(
        '  GIT_DEPS_TOKEN                  only if the app has private git dependencies: a token that can read them',
      )
      ..writeln('  ANDROID_KEYSTORE_BASE64, ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_PASSWORD, ANDROID_KEY_ALIAS')
      ..writeln('      sign store builds in CI (writes android/key.properties, Flutter docs layout)')
      ..writeln(
        '  variable OPENPUSH_LIVE_RELEASES   releases the weekly refresh keeps signed, e.g. "1.4.0+40 1.5.0+41"',
      )
      ..writeln('')
      ..writeln('Then: Actions → "openpush release" to build the store version, "openpush patch" for fixes.');
    return 0;
  }

  static Future<Directory> _gitRoot(Directory from) async {
    final result = await Process.run('git', ['rev-parse', '--show-toplevel'], workingDirectory: from.path);
    if (result.exitCode != 0) return from;
    return Directory((result.stdout as String).trim());
  }
}

class _Vars {
  _Vars({
    required this.appDir,
    required this.flutterVersion,
    required this.cliInstall,
    required this.buildArgs,
    required this.uploadEnv,
  });
  final String appDir;
  final String flutterVersion;
  final String cliInstall;
  final String buildArgs;
  final String uploadEnv;

  String apply(String template) => template
      .replaceAll('__APP_DIR__', appDir)
      .replaceAll('__FLUTTER_VERSION__', flutterVersion)
      .replaceAll('__CLI_INSTALL__', cliInstall)
      .replaceAll(' __BUILD_ARGS__', buildArgs.isEmpty ? '' : ' $buildArgs')
      .replaceAll('__UPLOAD_ENV__\n', uploadEnv.isEmpty ? '' : '$uploadEnv\n');
}

// ---------------------------------------------------------------- templates

const _header = r'''# Generated by `openpush ci`. Safe to edit.
''';

const _setupFlutter = r'''      - uses: actions/checkout@v7
      - name: Access private git dependencies
        if: env.GIT_DEPS_TOKEN != ''
        run: git config --global url."https://x-access-token:${GIT_DEPS_TOKEN}@github.com/".insteadOf "https://github.com/"
      - uses: actions/setup-java@v6
        with:
          distribution: temurin
          java-version: "17"
      - uses: subosito/flutter-action@v2
        with:
          flutter-version: ${{ env.FLUTTER_VERSION }}
          channel: stable
          cache: true
      - name: Install openpush CLI
        run: |
          __CLI_INSTALL__
          echo "$HOME/.pub-cache/bin" >> "$GITHUB_PATH"
''';

const _setupDart = r'''      - uses: actions/checkout@v7
      - name: Access private git dependencies
        if: env.GIT_DEPS_TOKEN != ''
        run: git config --global url."https://x-access-token:${GIT_DEPS_TOKEN}@github.com/".insteadOf "https://github.com/"
      - uses: dart-lang/setup-dart@v1
      - name: Install openpush CLI
        run: |
          __CLI_INSTALL__
          echo "$HOME/.pub-cache/bin" >> "$GITHUB_PATH"
''';

const _env = r'''env:
  # Patches must be built with the exact Flutter version of their release.
  FLUTTER_VERSION: "__FLUTTER_VERSION__"
  OPENPUSH_PRIVATE_KEY: ${{ secrets.OPENPUSH_PRIVATE_KEY }}
__UPLOAD_ENV__
  GIT_DEPS_TOKEN: ${{ secrets.GIT_DEPS_TOKEN }}
''';

const _release =
    _header +
    r'''name: openpush release

# Builds the store version, registers it with openpush and keeps the build
# as a workflow artifact. Ship THAT file; patches are made against it.
on:
  workflow_dispatch:
    inputs:
      format:
        description: Store build format
        type: choice
        options: [aab, apk]
        default: aab
      channel:
        description: Channel this build asks for patches on
        default: stable

permissions:
  contents: read

''' +
    _env +
    r'''  ANDROID_KEYSTORE_BASE64: ${{ secrets.ANDROID_KEYSTORE_BASE64 }}

jobs:
  release:
    runs-on: ubuntu-latest
    defaults:
      run:
        working-directory: __APP_DIR__
    steps:
''' +
    _setupFlutter +
    r'''      - name: Android signing
        if: env.ANDROID_KEYSTORE_BASE64 != ''
        env:
          ANDROID_KEYSTORE_PASSWORD: ${{ secrets.ANDROID_KEYSTORE_PASSWORD }}
          ANDROID_KEY_PASSWORD: ${{ secrets.ANDROID_KEY_PASSWORD }}
          ANDROID_KEY_ALIAS: ${{ secrets.ANDROID_KEY_ALIAS }}
        run: |
          echo "$ANDROID_KEYSTORE_BASE64" | base64 --decode > android/app/openpush-upload.jks
          cat > android/key.properties <<EOF
          storePassword=$ANDROID_KEYSTORE_PASSWORD
          keyPassword=$ANDROID_KEY_PASSWORD
          keyAlias=$ANDROID_KEY_ALIAS
          storeFile=openpush-upload.jks
          EOF
      - name: openpush release
        env:
          FORMAT: ${{ inputs.format }}
          CHANNEL: ${{ inputs.channel }}
        run: |
          format_arg=()
          if [ "$FORMAT" = aab ]; then format_arg=(--aab); fi
          openpush release "${format_arg[@]}" --channel "$CHANNEL" __BUILD_ARGS__
      - uses: actions/upload-artifact@v7
        with:
          name: store-build-${{ github.run_number }}
          if-no-files-found: error
          path: |
            __APP_DIR__/build/app/outputs/bundle/**/*.aab
            __APP_DIR__/build/app/outputs/flutter-apk/*-release.apk
''';

const _patch =
    _header +
    r'''name: openpush patch

# Builds the Dart code of the selected branch as a patch for the release in
# its pubspec.yaml version, signs it and uploads it. Run it from the branch
# that has the fix ("Use workflow from").
on:
  workflow_dispatch:
    inputs:
      rollout:
        description: Percentage of devices that get the patch (start small, then use "openpush manage")
        default: "100"
      channel:
        description: Channel
        default: stable

permissions:
  contents: read

# Two patches at once would race for the same patch number.
concurrency:
  group: openpush-patch-${{ inputs.channel }}
  cancel-in-progress: false

''' +
    _env +
    r'''
jobs:
  patch:
    runs-on: ubuntu-latest
    defaults:
      run:
        working-directory: __APP_DIR__
    steps:
''' +
    _setupFlutter +
    r'''      - name: openpush patch
        env:
          ROLLOUT: ${{ inputs.rollout }}
          CHANNEL: ${{ inputs.channel }}
        run: openpush patch --rollout "$ROLLOUT" --channel "$CHANNEL" __BUILD_ARGS__
''';

const _manage =
    _header +
    r'''name: openpush manage

# Change the rollout of the current patch, or revoke it.
on:
  workflow_dispatch:
    inputs:
      action:
        description: What to do
        type: choice
        options: [rollout, revoke]
      patch:
        description: Patch number (must be the current patch of the channel)
        required: true
      percent:
        description: New rollout percentage (rollout only)
        default: "100"
      release:
        description: Release id, e.g. 1.4.0+40 (empty = version in pubspec.yaml)
        default: ""
      channel:
        description: Channel
        default: stable

permissions:
  contents: read

concurrency:
  group: openpush-patch-${{ inputs.channel }}
  cancel-in-progress: false

''' +
    _env +
    r'''
jobs:
  manage:
    runs-on: ubuntu-latest
    defaults:
      run:
        working-directory: __APP_DIR__
    steps:
''' +
    _setupDart +
    r'''      - name: openpush ${{ inputs.action }}
        env:
          ACTION: ${{ inputs.action }}
          PATCH: ${{ inputs.patch }}
          PERCENT: ${{ inputs.percent }}
          RELEASE: ${{ inputs.release }}
          CHANNEL: ${{ inputs.channel }}
        run: |
          release_arg=()
          if [ -n "$RELEASE" ]; then release_arg=(--release "$RELEASE"); fi
          if [ "$ACTION" = rollout ]; then
            openpush rollout "$PATCH" "$PERCENT" --channel "$CHANNEL" "${release_arg[@]}"
          else
            openpush revoke "$PATCH" --channel "$CHANNEL" "${release_arg[@]}"
          fi
''';

const _refresh =
    _header +
    r'''name: openpush refresh

# Re-signs the manifests of the releases in use so they never expire on
# devices (they are valid for 30 days). List the releases in the repository
# variable OPENPUSH_LIVE_RELEASES (e.g. "1.4.0+40 1.5.0+41"); when empty, the
# version in pubspec.yaml is refreshed.
on:
  schedule:
    - cron: "0 6 * * 1"
  workflow_dispatch:

permissions:
  contents: read

''' +
    _env +
    r'''  OPENPUSH_LIVE_RELEASES: ${{ vars.OPENPUSH_LIVE_RELEASES }}

jobs:
  refresh:
    runs-on: ubuntu-latest
    defaults:
      run:
        working-directory: __APP_DIR__
    steps:
''' +
    _setupDart +
    r'''      - name: openpush refresh
        run: |
          args=()
          for release in $OPENPUSH_LIVE_RELEASES; do args+=(--release "$release"); done
          openpush refresh --skip-missing "${args[@]}"
''';
