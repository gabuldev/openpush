import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'errors.dart';

/// Reads the Dart AOT libraries out of a built APK or Android App Bundle.
class ApkLibraries {
  ApkLibraries._(this.byAbi);

  /// `arm64-v8a` → bytes of `lib/arm64-v8a/libapp.so`.
  final Map<String, Uint8List> byAbi;

  static Future<ApkLibraries> read(File apk) async {
    if (!apk.existsSync()) throw OpenPushError('build output not found: ${apk.path}');
    final archive = ZipDecoder().decodeBytes(await apk.readAsBytes());
    final libs = <String, Uint8List>{};
    for (final entry in archive) {
      final match = RegExp(r'^(?:base/)?lib/([^/]+)/libapp\.so$').firstMatch(entry.name);
      if (match == null) continue;
      libs[match.group(1)!] = entry.readBytes()!;
    }
    if (libs.isEmpty) {
      throw OpenPushError('${apk.path} has no lib/<abi>/libapp.so; is it a release build?');
    }
    return ApkLibraries._(libs);
  }
}
