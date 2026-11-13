import 'dart:io';

import 'package:openpush_protocol/openpush_protocol.dart';
import 'package:path/path.dart' as p;

import 'errors.dart';

/// Private keys live in `~/.openpush/keys/<app_id>.key`, or in the
/// `OPENPUSH_PRIVATE_KEY` environment variable on CI. Never in the project.
class Keystore {
  Keystore({Directory? home}) : _dir = Directory(p.join((home ?? _homeDir()).path, '.openpush', 'keys'));

  final Directory _dir;

  File _file(String appId) => File(p.join(_dir.path, '$appId.key'));

  Future<OpenPushKeyPair> loadOrFail(String appId) async {
    final fromEnv = Platform.environment['OPENPUSH_PRIVATE_KEY'];
    if (fromEnv != null && fromEnv.isNotEmpty) return OpenPushKeyPair.fromPrivateKeyBase64(fromEnv.trim());
    final file = _file(appId);
    if (!file.existsSync()) {
      throw OpenPushError('no private key for $appId at ${file.path} and OPENPUSH_PRIVATE_KEY is not set');
    }
    return OpenPushKeyPair.fromPrivateKeyBase64((await file.readAsString()).trim());
  }

  Future<OpenPushKeyPair> create(String appId) async {
    final file = _file(appId);
    if (file.existsSync()) throw OpenPushError('a key for $appId already exists at ${file.path}');
    final key = await OpenPushKeyPair.generate();
    await _dir.create(recursive: true);
    await file.writeAsString(await key.privateKeyBase64());
    if (!Platform.isWindows) await Process.run('chmod', ['600', file.path]);
    return key;
  }

  String pathFor(String appId) => _file(appId).path;

  static Directory _homeDir() =>
      Directory(Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? '.');
}
