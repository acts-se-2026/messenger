import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import '../config.dart';

class ConnectionException implements Exception {}

class HttpService {
  static final HttpService instance = HttpService._();
  HttpService._();

  static const _timeout = Duration(seconds: 10);

  Uri _uri(String endpoint) => Uri.parse("${Config.apiBaseUrl}$endpoint");

  Map<String, String> _headers([Map<String, String>? extra]) => {
    "Content-Type": "application/json",
    if (extra != null) ...extra,
  };

  Future<http.Response> _guard(Future<http.Response> Function() call) async {
    try {
      return await call().timeout(_timeout);
    } on TimeoutException {
      throw ConnectionException();
    } on SocketException {
      throw ConnectionException();
    }
  }

  Future<http.Response> get(
    String endpoint, [
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  ]) async {
    return _guard(() async {
      if (body == null) {
        return http.get(_uri(endpoint), headers: _headers(headers));
      }
      final request = http.Request("GET", _uri(endpoint));
      request.headers.addAll(_headers(headers));
      request.body = jsonEncode(body);
      final streamed = await request.send();
      return http.Response.fromStream(streamed);
    });
  }

  Future<http.Response> post(
    String endpoint,
    Map<String, dynamic> body, [
    Map<String, String>? headers,
  ]) async {
    return _guard(() => http.post(
      _uri(endpoint),
      headers: _headers(headers),
      body: jsonEncode(body),
    ));
  }

  Future<http.Response> put(
    String endpoint,
    Map<String, dynamic> body, [
    Map<String, String>? headers,
  ]) async {
    return _guard(() => http.put(
      _uri(endpoint),
      headers: _headers(headers),
      body: jsonEncode(body),
    ));
  }

  Future<http.Response> delete(
    String endpoint, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) async {
    return _guard(() => http.delete(
      _uri(endpoint),
      headers: _headers(headers),
      body: body != null ? jsonEncode(body) : null,
    ));
  }
}