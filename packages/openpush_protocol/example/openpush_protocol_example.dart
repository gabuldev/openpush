// Verifies a patch manifest the way the openpush plugin does, e.g. from a
// custom download API or a monitoring script.
//
//   dart run example/openpush_protocol_example.dart <base-url> <app-id> <release> <public-key>
import 'dart:convert';
import 'dart:io';

import 'package:openpush_protocol/openpush_protocol.dart';

Future<void> main(List<String> args) async {
  if (args.length != 4) {
    stderr.writeln('usage: <base-url> <app-id> <release> <public-key>');
    exitCode = 64;
    return;
  }
  final [baseUrl, appId, release, publicKey] = args;
  final url = Uri.parse('$baseUrl${ServerPaths.manifest(appId, release, 'stable')}');

  final client = HttpClient();
  try {
    final response = await (await client.getUrl(url)).close();
    if (response.statusCode == 404) {
      stdout.writeln('no patch published for $release');
      return;
    }
    final body = await response.transform(utf8.decoder).join();
    final envelope = SignedEnvelope.fromJson(jsonDecode(body) as Map<String, Object?>);
    final manifest = await envelope.verify(publicKey); // throws SignatureException
    stdout.writeln('patch ${manifest.patchNumber} verified');
  } finally {
    client.close();
  }
}
