import 'dart:io';

import 'package:openpush_cli/openpush_cli.dart';

Future<void> main(List<String> args) async {
  exitCode = await runOpenPush(args);
}
