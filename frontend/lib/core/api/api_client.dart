import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config.dart';
import 'http_client_factory.dart';

/// Error returned by the API in the shape { error: { code, message, details } }.
/// Retry rule for every provider (Riverpod retries failed providers, showing "loading" meanwhile).
/// Only network failures and timeouts are retried, twice (after 1 s, then 2 s), so a page shows its error
/// within a few seconds. Answers from the server (not found, forbidden, validation…) are never retried.
Duration? providerRetry(int retryCount, Object error) {
  if (error is ApiException && error.statusCode == 0 && retryCount < 2) return Duration(seconds: 1 << retryCount);
  return null;
}

class ApiException implements Exception {
  ApiException(this.statusCode, this.code, this.message, [this.fieldErrors = const {}]);

  final int statusCode;
  final String code;
  final String message;

  /// Validation errors keyed by field path, e.g. {'email': 'Enter a valid e-mail address'}.
  final Map<String, String> fieldErrors;

  bool get isUnauthorized => statusCode == 401;

  @override
  String toString() => message;
}

/// Thin JSON client. Holds the short-lived access token in memory only; the refresh token
/// lives in an httpOnly cookie the browser sends to /api/auth/refresh.
class ApiClient {
  ApiClient({http.Client? httpClient, String? baseUrl})
      : _http = httpClient ?? createHttpClient(),
        _base = baseUrl ?? AppConfig.apiBaseUrl;

  final http.Client _http;
  final String _base;
  String? _accessToken;
  Future<bool>? _refreshing;

  /// Called when a refresh attempt yields a new session (or null when the session is gone).
  void Function(Map<String, dynamic>? session)? onSessionChanged;

  set accessToken(String? token) => _accessToken = token;
  bool get hasToken => _accessToken != null;

  Uri _uri(String path, [Map<String, dynamic>? query]) {
    final q = <String, String>{};
    query?.forEach((k, v) {
      if (v != null && v.toString().isNotEmpty) q[k] = v.toString();
    });
    return Uri.parse('$_base/api$path').replace(queryParameters: q.isEmpty ? null : q);
  }

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (_accessToken != null) 'Authorization': 'Bearer $_accessToken',
      };

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) =>
      _send(() => _http.get(_uri(path, query), headers: _headers));

  Future<dynamic> post(String path, [Object? body]) =>
      _send(() => _http.post(_uri(path), headers: _headers, body: jsonEncode(body ?? {})));

  Future<dynamic> put(String path, [Object? body]) =>
      _send(() => _http.put(_uri(path), headers: _headers, body: jsonEncode(body ?? {})));

  Future<dynamic> patch(String path, [Object? body]) =>
      _send(() => _http.patch(_uri(path), headers: _headers, body: jsonEncode(body ?? {})));

  Future<dynamic> delete(String path) => _send(() => _http.delete(_uri(path), headers: _headers));

  /// Multipart upload of one file in field "file" plus text [fields].
  Future<dynamic> upload(String path, {required List<int> bytes, required String filename, Map<String, String> fields = const {}}) =>
      _send(() async {
        // A MultipartRequest can only be sent once, so build a fresh one per attempt.
        final req = http.MultipartRequest('POST', _uri(path))
          ..headers.addAll({'Accept': 'application/json', if (_accessToken != null) 'Authorization': 'Bearer $_accessToken'})
          ..fields.addAll(fields)
          ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: filename));
        return http.Response.fromStream(await _http.send(req));
      });

  /// Authenticated binary download. Returns the bytes and the server-provided filename.
  Future<({List<int> bytes, String filename, String contentType})> download(String path, {Map<String, dynamic>? query}) async {
    http.Response? raw;
    await _send(() async {
      final res = await _http.get(_uri(path, query), headers: _headers);
      raw = res;
      // Only decode errors; success bodies are binary.
      return res.statusCode >= 400 ? res : http.Response('', 204);
    });
    final res = raw!;
    final disposition = res.headers['content-disposition'] ?? '';
    final match = RegExp(r'''filename\*?=(?:UTF-8'')?"?([^";]+)"?''').firstMatch(disposition);
    return (
      bytes: res.bodyBytes,
      filename: match == null ? 'download' : Uri.decodeComponent(match.group(1)!),
      contentType: res.headers['content-type'] ?? 'application/octet-stream',
    );
  }

  Future<dynamic> _send(Future<http.Response> Function() request, {bool retried = false}) async {
    http.Response res;
    try {
      res = await request().timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw ApiException(0, 'TIMEOUT', 'The server took too long to respond. Please try again.');
    } catch (_) {
      throw ApiException(0, 'NETWORK', 'Cannot reach the server. Check your internet connection and try again.');
    }

    if (res.statusCode == 401 && !retried && _accessToken != null) {
      if (await refreshSession()) return _send(request, retried: true);
    }
    return _decode(res);
  }

  /// Exchanges the refresh cookie for a new access token. Concurrent callers share one request.
  Future<bool> refreshSession() {
    return _refreshing ??= () async {
      try {
        final res = await _http.post(_uri('/auth/refresh'), headers: _headers);
        if (res.statusCode == 200) {
          final body = jsonDecode(res.body) as Map<String, dynamic>;
          _accessToken = body['accessToken'] as String?;
          onSessionChanged?.call(body);
          return true;
        }
      } catch (_) {/* network failure: treat as signed out */}
      _accessToken = null;
      onSessionChanged?.call(null);
      return false;
    }()
        .whenComplete(() => _refreshing = null);
  }

  dynamic _decode(http.Response res) {
    final dynamic body = res.body.isEmpty ? null : _tryJson(res.body);
    if (res.statusCode >= 200 && res.statusCode < 300) return body;

    final err = (body is Map && body['error'] is Map) ? body['error'] as Map : const {};
    final fields = <String, String>{};
    final details = err['details'];
    if (details is List) {
      for (final d in details) {
        if (d is Map && d['path'] != null) fields.putIfAbsent(d['path'].toString(), () => d['message'].toString());
      }
    }
    throw ApiException(
      res.statusCode,
      (err['code'] ?? 'HTTP_${res.statusCode}').toString(),
      (err['message'] ?? 'Request failed (${res.statusCode})').toString(),
      fields,
    );
  }

  static dynamic _tryJson(String s) {
    try {
      return jsonDecode(s);
    } catch (_) {
      return null;
    }
  }
}
