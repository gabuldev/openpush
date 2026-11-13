import 'dart:convert';

import 'package:openpush_protocol/openpush_protocol.dart';
import 'package:test/test.dart';

PatchManifest sample({int rollout = 100}) => PatchManifest(
      appId: 'dev.openpush.example',
      releaseId: '1.0.0+1',
      engineRevision: 'abc123',
      flutterVersion: '3.47.9',
      channel: 'stable',
      patchNumber: 2,
      rollout: rollout,
      revoked: false,
      artifacts: {
        'arm64-v8a': const PatchArtifact(url: 'a.gz', sha256: 'ff', size: 10),
      },
      createdAt: DateTime.utc(2026, 11, 4),
      expiresAt: DateTime.utc(2026, 12, 4),
    );

void main() {
  test('canonical json sorts keys and has no whitespace', () {
    expect(canonicalJson({'b': 1, 'a': [true, null, 'x']}), '{"a":[true,null,"x"],"b":1}');
    expect(() => canonicalJson({'a': 1.5}), throwsArgumentError);
  });

  test('manifest round-trips through json', () {
    final m = sample();
    final again = PatchManifest.fromJson(jsonDecode(jsonEncode(m.toJson())) as Map<String, Object?>);
    expect(again.toCanonicalJson(), m.toCanonicalJson());
  });

  test('envelope verifies with the right key and rejects the wrong one', () async {
    final key = await OpenPushKeyPair.generate();
    final other = await OpenPushKeyPair.generate();
    final envelope = await SignedEnvelope.sign(sample(), key);

    final verified = await envelope.verify(key.publicKeyBase64());
    expect(verified.patchNumber, 2);
    expect(envelope.verify(other.publicKeyBase64()), throwsA(isA<SignatureException>()));
  });

  test('tampered payload is rejected', () async {
    final key = await OpenPushKeyPair.generate();
    final envelope = await SignedEnvelope.sign(sample(), key);
    final tampered = SignedEnvelope(
      payload: base64Url.encode(utf8.encode(sample(rollout: 0).toCanonicalJson())),
      signature: envelope.signature,
    );
    expect(tampered.verify(key.publicKeyBase64()), throwsA(isA<SignatureException>()));
  });

  test('key pair restores from seed', () async {
    final key = await OpenPushKeyPair.generate();
    final restored = await OpenPushKeyPair.fromPrivateKeyBase64(await key.privateKeyBase64());
    expect(restored.publicKeyBase64(), key.publicKeyBase64());
  });

  test('expiry and resign', () {
    final m = sample();
    expect(m.isExpired(DateTime.utc(2026, 11, 20)), isFalse);
    expect(m.isExpired(DateTime.utc(2026, 12, 5)), isTrue);
    final r = m.resigned(validity: const Duration(days: 7), now: DateTime.utc(2027, 1, 1));
    expect(r.expiresAt, DateTime.utc(2027, 1, 8));
    expect(r.patchNumber, m.patchNumber);
  });

  test('rollout bucket is stable and in range', () {
    final a = rolloutBucket(installId: 'x', releaseId: '1.0.0+1', patchNumber: 1);
    expect(a, rolloutBucket(installId: 'x', releaseId: '1.0.0+1', patchNumber: 1));
    expect(a, inInclusiveRange(0, 99));
    final buckets = List.generate(1000, (i) => rolloutBucket(installId: 'id$i', releaseId: 'r', patchNumber: 1));
    expect(buckets.where((b) => b < 50).length, inInclusiveRange(400, 600));
  });
}
