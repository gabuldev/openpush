import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Ed25519 key pair for one app. The public half is compiled into releases;
/// the private half never leaves the developer's machine or CI.
class OpenPushKeyPair {
  OpenPushKeyPair._(this._pair, this.publicKey);

  final SimpleKeyPair _pair;
  final SimplePublicKey publicKey;

  static final _algorithm = Ed25519();

  static Future<OpenPushKeyPair> generate() async {
    final pair = await _algorithm.newKeyPair();
    return OpenPushKeyPair._(pair, await pair.extractPublicKey());
  }

  /// Restores a key pair from the 32-byte seed produced by [privateKeyBase64].
  static Future<OpenPushKeyPair> fromPrivateKeyBase64(String seed) async {
    final pair = await _algorithm.newKeyPairFromSeed(base64Url.decode(_pad(seed)));
    return OpenPushKeyPair._(pair, await pair.extractPublicKey());
  }

  Future<String> privateKeyBase64() async => base64Url.encode(await _pair.extractPrivateKeyBytes());

  String publicKeyBase64() => base64Url.encode(publicKey.bytes);

  Future<Uint8List> sign(List<int> message) async {
    final signature = await _algorithm.sign(message, keyPair: _pair);
    return Uint8List.fromList(signature.bytes);
  }

  /// Verifies [signature] over [message] with a base64url public key.
  static Future<bool> verify({
    required String publicKeyBase64,
    required List<int> message,
    required List<int> signature,
  }) {
    final key = SimplePublicKey(base64Url.decode(_pad(publicKeyBase64)), type: KeyPairType.ed25519);
    return _algorithm.verify(message, signature: Signature(signature, publicKey: key));
  }
}

String _pad(String base64) => base64.padRight((base64.length + 3) ~/ 4 * 4, '=');
