import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config.dart';

class HttpService {
  static final HttpService instance = HttpService._();
  HttpService._();

  Uri _uri(String endpoint) => Uri.parse("${Config.apiBaseUrl}$endpoint");

  Map<String, String> _headers([Map<String, String>? extra]) => {
    "Content-Type": "application/json",
    if (extra != null) ...extra,
  };

  // GET cu body -> nu se poate cu http.get, trebuie http.Request manual
  Future<http.Response> get(
      String endpoint, [
        Map<String, dynamic>? body,
        Map<String, String>? headers,
      ]) async {
    if (body == null) {
      return await http.get(_uri(endpoint), headers: _headers(headers));
    }

    final request = http.Request("GET", _uri(endpoint));
    request.headers.addAll(_headers(headers));
    request.body = jsonEncode(body);
    final streamed = await request.send();
    return await http.Response.fromStream(streamed);
  }

  Future<http.Response> post(
      String endpoint,
      Map<String, dynamic> body, [
        Map<String, String>? headers,
      ]) async {
    return await http.post(
      _uri(endpoint),
      headers: _headers(headers),
      body: jsonEncode(body),
    );
  }

  Future<http.Response> put(
      String endpoint,
      Map<String, dynamic> body, [
        Map<String, String>? headers,
      ]) async {
    return await http.put(
      _uri(endpoint),
      headers: _headers(headers),
      body: jsonEncode(body),
    );
  }

  Future<http.Response> delete(
      String endpoint, {
        Map<String, dynamic>? body,
        Map<String, String>? headers,
      }) async {
    return await http.delete(
      _uri(endpoint),
      headers: _headers(headers),
      body: body != null ? jsonEncode(body) : null,
    );
  }
}