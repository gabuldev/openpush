import 'package:args/args.dart';
import 'package:openpush_protocol/openpush_protocol.dart';

import 'errors.dart';

void addValidityOption(ArgParser parser) => parser.addOption(
      'validity',
      defaultsTo: '${PatchManifest.defaultValidity.inDays}',
      help: 'Days the signed manifest stays valid on devices. Re-sign with `openpush refresh`.',
    );

Duration parseValidity(ArgResults args) {
  final days = int.tryParse(args['validity'] as String);
  if (days == null || days < 1 || days > 365) throw const OpenPushError('--validity must be 1..365 days');
  return Duration(days: days);
}
