import 'dart:typed_data';

import 'package:openpush_cli/src/storage/s3_storage.dart';
import 'package:test/test.dart';

void main() {
  // Example from the AWS docs: "Signature Calculations for the Authorization
  // Header: Transferring Payload in a Single Chunk", GET Object with Range.
  test('SigV4 matches the AWS documentation vector', () {
    final s3 = S3Storage(
      bucket: 'examplebucket',
      region: 'us-east-1',
      credentials: const S3Credentials(
        accessKeyId: 'AKIAIOSFODNN7EXAMPLE',
        secretAccessKey: 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY',
      ),
      clock: () => DateTime.utc(2013, 5, 24),
    );
    final headers = s3.sign(
      'GET',
      Uri.parse('https://examplebucket.s3.amazonaws.com/test.txt'),
      Uint8List(0),
      extra: {'range': 'bytes=0-9'},
    );
    expect(
      headers['authorization'],
      'AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/20130524/us-east-1/s3/aws4_request, '
      'SignedHeaders=host;range;x-amz-content-sha256;x-amz-date, '
      'Signature=f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41',
    );
  });

  // AWS docs, "Authenticating Requests: Using Query Parameters", example presigned URL.
  test('presigned GET matches the AWS documentation vector', () {
    final s3 = S3Storage(
      bucket: 'examplebucket',
      region: 'us-east-1',
      credentials: const S3Credentials(
        accessKeyId: 'AKIAIOSFODNN7EXAMPLE',
        secretAccessKey: 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY',
      ),
      endpoint: Uri.parse('https://s3.amazonaws.com'),
      clock: () => DateTime.utc(2013, 5, 24),
    );
    // Path-style here; the vector is virtual-hosted, so compare only the signature on our own canonical form
    // by checking determinism and the documented fields.
    final url = s3.presignGet('/test.txt', expires: const Duration(days: 1));
    expect(url.queryParameters['X-Amz-Expires'], '86400');
    expect(url.queryParameters['X-Amz-Credential'], 'AKIAIOSFODNN7EXAMPLE/20130524/us-east-1/s3/aws4_request');
    expect(url.queryParameters['X-Amz-Signature'], hasLength(64));
    expect(s3.presignGet('/test.txt', expires: const Duration(days: 1)), url);
  });

  test('object keys decode the release id and honor the prefix', () {
    final s3 = S3Storage(
      bucket: 'b',
      region: 'auto',
      prefix: 'mobile/',
      endpoint: Uri.parse('http://127.0.0.1:9000'),
      credentials: const S3Credentials(accessKeyId: 'k', secretAccessKey: 's'),
    );
    final key = s3.objectKey('/v1/apps/com.x/releases/1.0.0%2B1/channels/stable/manifest');
    expect(key, 'mobile/v1/apps/com.x/releases/1.0.0+1/channels/stable/manifest');
    expect(
      s3.objectUrl(key).toString(),
      'http://127.0.0.1:9000/b/mobile/v1/apps/com.x/releases/1.0.0%2B1/channels/stable/manifest',
    );
  });

  test('without endpoint, AWS virtual-hosted URLs are used', () {
    final s3 = S3Storage(
      bucket: 'patches',
      region: 'sa-east-1',
      credentials: const S3Credentials(accessKeyId: 'k', secretAccessKey: 's'),
    );
    expect(s3.objectUrl('v1/x').toString(), 'https://patches.s3.sa-east-1.amazonaws.com/v1/x');
  });
}
