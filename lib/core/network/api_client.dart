import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'api_config.dart';

/// Thrown when an API request fails (non-2xx status, network error or a
/// non-success payload). Callers can catch this to show a friendly message.
class ApiException implements Exception {
  ApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() =>
      'ApiException(${statusCode ?? '—'}): $message';
}

/// Thin, reusable HTTP wrapper around `package:http`.
///
/// Responsibilities:
///   * Build URLs from [ApiConfig.baseUrl] + a path (+ optional query).
///   * Attach JSON + auth headers.
///   * Decode JSON and surface failures as [ApiException].
///
/// It intentionally knows nothing about the domain models — the data source
/// layer maps decoded JSON to entities.
class ApiClient {
  ApiClient({
    http.Client? client,
    String? baseUrl,
    Future<String?> Function()? tokenProvider,
  })  : _client = client ?? http.Client(),
        _baseUrl = baseUrl ?? ApiConfig.baseUrl,
        _tokenProvider = tokenProvider;

  final http.Client _client;
  final String _baseUrl;

  /// Supplies the current auth token (e.g. from secure storage). When the
  /// auth feature is wired up, pass a real implementation here.
  final Future<String?> Function()? _tokenProvider;

  Uri _uri(String path, [Map<String, dynamic>? query]) {
    final normalizedBase =
        _baseUrl.endsWith('/') ? _baseUrl.substring(0, _baseUrl.length - 1) : _baseUrl;
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final uri = Uri.parse('$normalizedBase$normalizedPath');
    if (query == null || query.isEmpty) return uri;
    return uri.replace(
      queryParameters: query.map((k, v) => MapEntry(k, v?.toString())),
    );
  }

  Future<Map<String, String>> _headers() async {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };
    final token = await _tokenProvider?.call();
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) {
    return _send('GET', path, query: query);
  }

  Future<dynamic> post(String path, {Object? body, Map<String, dynamic>? query}) {
    return _send('POST', path, body: body, query: query);
  }

  Future<dynamic> put(String path, {Object? body, Map<String, dynamic>? query}) {
    return _send('PUT', path, body: body, query: query);
  }

  Future<dynamic> delete(String path, {Object? body, Map<String, dynamic>? query}) {
    return _send('DELETE', path, body: body, query: query);
  }

  /// Executes the request, decodes the JSON body and returns it. Throws
  /// [ApiException] on any failure.
  Future<dynamic> _send(
    String method,
    String path, {
    Object? body,
    Map<String, dynamic>? query,
  }) async {
    final uri = _uri(path, query);
    final headers = await _headers();
    final encodedBody = body == null ? null : jsonEncode(body);

    try {
      log('➡️ $method $uri');
      final request = http.Request(method, uri)
        ..headers.addAll(headers);
      if (encodedBody != null) request.body = encodedBody;

      final streamed = await _client.send(request).timeout(ApiConfig.timeout);
      final response = await http.Response.fromStream(streamed);

      log('📦 ${response.statusCode} ${response.body}');

      if (response.statusCode >= 200 && response.statusCode < 300) {
        if (response.body.isEmpty) return null;
        return jsonDecode(response.body);
      }

      // Try to surface a server-provided message.
      String message = 'Request failed (${response.statusCode})';
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['message'] != null) {
          message = decoded['message'].toString();
        }
      } catch (_) {
        // Body was not JSON — keep the generic message.
      }
      throw ApiException(message, statusCode: response.statusCode);
    } on SocketException {
      throw ApiException('No internet connection.');
    } on HttpException {
      throw ApiException('Could not reach the server.');
    } on FormatException {
      throw ApiException('Unexpected response from the server.');
    }
  }

  void close() => _client.close();
}
