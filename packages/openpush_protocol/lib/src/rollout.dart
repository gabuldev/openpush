import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Stable bucket `0..99` for one install and one patch.
///
/// A device takes a patch when `bucket < manifest.rollout`. Mixing the patch
/// key in means a device that was unlucky at 10% for one patch is not
/// unlucky for every patch.
int rolloutBucket({required String installId, required String releaseId, required int patchNumber}) {
  final digest = sha256.convert(utf8.encode('$installId|$releaseId|$patchNumber')).bytes;
  final value = (digest[0] << 24) | (digest[1] << 16) | (digest[2] << 8) | digest[3];
  return value % 100;
}
