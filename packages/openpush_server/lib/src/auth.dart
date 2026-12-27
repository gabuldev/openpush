import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:http/http.dart' as http;
import 'package:shelf/shelf.dart';

/// Who may download manifests and patches.
///
/// This gates *access*, not *integrity*: whatever the storage serves, devices
/// verify the Ed25519 signature and the SHA-256 before installing anything.
abstract class DownloadAuth {
  /// Null when the request may proceed, otherwise the response to send.
  Future<Response?> check(Request request);

  String describe();
}

class NoDownloadAuth implements DownloadAuth {
  const NoDownloadAuth();
  @override
  Future<Response?> check(Request request) async => null;
  @override
  String describe() => 'open (no download auth)';
}

/// Static keys compiled into the app, sent as `X-OpenPush-Api-Key` or as a
/// bearer token. Keeps casual scrapers out; anyone who unpacks the APK can
/// read the key, so rotate it by shipping a new release with a new key.
class ApiKeyDownloadAuth implements DownloadAuth {
  ApiKeyDownloadAuth(Set<String> keys) : _keys = keys.map(_digest).toList();

  final List<List<int>> _keys;

  static List<int> _digest(String s) => sha256.convert(utf8.encode(s)).bytes;

  @override
  Future<Response?> check(Request request) async {
    final presented = request.headers['x-openpush-api-key'] ?? bearerToken(request);
    if (presented == null) return unauthorized('missing api key');
    final digest = _digest(presented);
    var ok = false;
    for (final key in _keys) {
      ok |= constantTimeEquals(digest, key);
    }
    return ok ? null : unauthorized('bad api key');
  }

  @override
  String describe() => 'api-key (${_keys.length} key${_keys.length == 1 ? '' : 's'})';
}

/// The app's own login token: Firebase Auth, Supabase, Auth0, Cognito,
/// Keycloak, your backend... Verified with the provider's JWKS (RS*/ES*/EdDSA)
/// or a shared HS* secret. `exp` is required; `iss` and `aud` are checked
/// when configured.
class JwtDownloadAuth implements DownloadAuth {
  JwtDownloadAuth.jwks(Uri jwksUrl, {this.issuer, this.audience, http.Client? client, DateTime Function()? clock})
    : _jwksUrl = jwksUrl,
      _secret = null,
      _http = client ?? http.Client(),
      _clock = clock ?? DateTime.now;

  JwtDownloadAuth.secret(String secret, {this.issuer, this.audience, DateTime Function()? clock})
    : _jwksUrl = null,
      _secret = SecretKey(secret),
      _http = null,
      _clock = clock ?? DateTime.now;

  final Uri? _jwksUrl;
  final SecretKey? _secret;
  final http.Client? _http;
  final DateTime Function() _clock;
  final String? issuer;
  final String? audience;

  static const _asymmetric = {'RS256', 'RS384', 'RS512', 'PS256', 'PS384', 'PS512', 'ES256', 'ES384', 'ES512', 'EdDSA'};
  static const _symmetric = {'HS256', 'HS384', 'HS512'};
  static const jwksTtl = Duration(minutes: 10);
  static const jwksMinRefetch = Duration(seconds: 30);

  Map<String, JWTKey> _keys = const {};
  DateTime? _fetchedAt;
  Future<void>? _inflight;

  @override
  Future<Response?> check(Request request) async {
    final token = bearerToken(request);
    if (token == null) return unauthorized('missing bearer token');
    final Map<String, dynamic> header;
    try {
      header =
          jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(token.split('.').first))))
              as Map<String, dynamic>;
    } catch (_) {
      return unauthorized('malformed token');
    }
    final alg = header['alg'];
    // Pin the algorithm family to the key type: never let the token choose
    // `none` or HS256-with-a-public-key.
    final allowed = _secret != null ? _symmetric : _asymmetric;
    if (alg is! String || !allowed.contains(alg)) return unauthorized('algorithm not allowed');

    final JWTKey key;
    if (_secret != null) {
      key = _secret;
    } else {
      final kid = header['kid'];
      final found = await _keyFor(kid is String ? kid : null);
      if (found == null) return unauthorized('unknown signing key');
      key = found;
    }

    try {
      final jwt = JWT.verify(
        token,
        key,
        checkHeaderType: false,
        issuer: issuer,
        audience: audience == null ? null : Audience.one(audience!),
      );
      final payload = jwt.payload;
      final exp = payload is Map ? payload['exp'] : null;
      if (exp is! num) return unauthorized('token has no exp');
      if (DateTime.fromMillisecondsSinceEpoch((exp * 1000).toInt(), isUtc: true).isBefore(_clock().toUtc())) {
        return unauthorized('token expired');
      }
      return null;
    } on JWTExpiredException {
      return unauthorized('token expired');
    } on JWTException catch (e) {
      return unauthorized('invalid token: ${e.message}');
    }
  }

  Future<JWTKey?> _keyFor(String? kid) async {
    final now = _clock();
    final stale = _fetchedAt == null || now.difference(_fetchedAt!) > jwksTtl;
    final missing = kid != null && !_keys.containsKey(kid);
    final mayRefetch = _fetchedAt == null || now.difference(_fetchedAt!) > jwksMinRefetch;
    if (stale || (missing && mayRefetch)) {
      try {
        await (_inflight ??= _fetchJwks().whenComplete(() => _inflight = null));
      } catch (e) {
        // Keep serving with the keys we have; a provider outage should not
        // lock out devices whose tokens we can still verify.
        if (_keys.isEmpty) rethrow;
      }
    }
    if (kid != null) return _keys[kid];
    return _keys.length == 1 ? _keys.values.single : null;
  }

  Future<void> _fetchJwks() async {
    final response = await _http!.get(_jwksUrl!);
    if (response.statusCode != 200) throw StateError('JWKS ${response.statusCode} from $_jwksUrl');
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final keys = <String, JWTKey>{};
    var anonymous = 0;
    for (final jwk in (body['keys'] as List).cast<Map<String, dynamic>>()) {
      if (jwk['use'] != null && jwk['use'] != 'sig') continue;
      if (jwk['kty'] == 'oct') continue; // never accept shared secrets from a URL
      try {
        keys[(jwk['kid'] as String?) ?? '_${anonymous++}'] = JWTKey.fromJWK(jwk);
      } on JWTException {
        continue; // unsupported key type; skip it, keep the rest
      }
    }
    _keys = keys;
    _fetchedAt = _clock();
  }

  @override
  String describe() => _secret != null ? 'jwt (shared secret)' : 'jwt (JWKS $_jwksUrl)';
}

String? bearerToken(Request request) {
  final header = request.headers['authorization'];
  if (header == null || !header.toLowerCase().startsWith('bearer ')) return null;
  final token = header.substring(7).trim();
  return token.isEmpty ? null : token;
}

bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

Response unauthorized(String reason) => Response(
  401,
  body: jsonEncode({
    'error': 'unauthorized',
    'reason': reason,
    'hint': 'CI and the openpush CLI must send OPENPUSH_TOKEN equal to the server OPENPUSH_UPLOAD_TOKEN',
  }),
  headers: {'content-type': 'application/json', 'www-authenticate': 'Bearer'},
);
