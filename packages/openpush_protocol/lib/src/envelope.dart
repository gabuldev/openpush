import 'dart:convert';

import 'keys.dart';
import 'manifest.dart';

/// A signed manifest as served to devices: `{"payload": ..., "signature": ...}`.
///
/// `payload` is the base64url of the manifest's canonical JSON; `signature`
/// is the base64url Ed25519 signature of those exact bytes. Devices verify
/// the signature before parsing the payload.
class SignedEnvelope {
  const SignedEnvelope({required this.payload, required this.signature});

  final String payload;
  final String signature;

  factory SignedEnvelope.fromJson(Map<String, Object?> json) => SignedEnvelope(
        payload: json['payload'] as String,
        signature: json['signature'] as String,
      );

  Map<String, Object?> toJson() => {'payload': payload, 'signature': signature};

  static Future<SignedEnvelope> sign(PatchManifest manifest, OpenPushKeyPair key) async {
    final bytes = utf8.encode(manifest.toCanonicalJson());
    return SignedEnvelope(
      payload: base64Url.encode(bytes),
      signature: base64Url.encode(await key.sign(bytes)),
    );
  }

  /// Returns the manifest if the signature is valid for [publicKeyBase64],
  /// otherwise throws [SignatureException].
  Future<PatchManifest> verify(String publicKeyBase64) async {
    final bytes = base64Url.decode(_pad(payload));
    final ok = await OpenPushKeyPair.verify(
      publicKeyBase64: publicKeyBase64,
      message: bytes,
      signature: base64Url.decode(_pad(signature)),
    );
    if (!ok) throw const SignatureException();
    return PatchManifest.fromJson(jsonDecode(utf8.decode(bytes)) as Map<String, Object?>);
  }
}

class SignatureException implements Exception {
  const SignatureException();
  @override
  String toString() => 'manifest signature does not verify';
}

String _pad(String base64) => base64.padRight((base64.length + 3) ~/ 4 * 4, '=');
