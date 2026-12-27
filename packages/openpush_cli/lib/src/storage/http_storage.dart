import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../errors.dart';
import 'storage.dart';

/// Talks to `openpush serve` (or anything implementing the same PUT/GET).
class HttpStorage implements Storage {
  /// Storage at [baseUrl]; [token] is sent as a bearer token when set.
  HttpStorage(String baseUrl, {String? token})
    : _base = Uri.parse(baseUrl),
      _token = token ?? Platform.environment['OPENPUSH_TOKEN'];

  final Uri _base;
  final String? _token;
  final _http = http.Client();

  Map<String, String> get _auth => {if (_token != null && _token.isNotEmpty) 'authorization': 'Bearer $_token'};

  Uri _url(String path) => _base.replace(path: joinUrlPath(_base.path, path));

  @override
  Future<void> put(String path, Uint8List body, {required String contentType, required String cacheControl}) async {
    final response = await _http.put(
      _url(path),
      headers: {..._auth, 'content-type': contentType, 'cache-control': cacheControl},
      body: body,
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw OpenPushError('PUT ${_url(path)} → ${response.statusCode} ${response.body}');
    }
  }

  @override
  Future<Uint8List?> get(String path) async {
    final response = await _http.get(_url(path), headers: _auth);
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) throw OpenPushError('GET ${_url(path)} → ${response.statusCode} ${response.body}');
    return response.bodyBytes;
  }

  @override
  void close() => _http.close();

  @override
  String describe() => _base.toString();
}

/// `/base` + `/v1/x` → `/base/v1/x`, without doubling or dropping slashes.
String joinUrlPath(String base, String path) {
  final left = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
  final right = path.startsWith('/') ? path : '/$path';
  return '$left$right';
}
