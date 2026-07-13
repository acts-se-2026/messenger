import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config.dart';

class HttpService {
  static final HttpService instance = HttpService._();
  HttpService._();

  Future<http.Response> get(String endpoint) async {
    return await http.get(
      Uri.parse("${Config.apiBaseUrl}$endpoint"),
      headers: {
        "Content-Type": "application/json"
      }
    );
  }

  Future<http.Response> post(String endpoint, Map<String, dynamic> body) async {
    return await http.post(
      Uri.parse("${Config.apiBaseUrl}$endpoint"),
      headers: {
        "Content-Type": "application/json"
      },
      body: jsonEncode(body)
    );
  }

  Future<http.Response> put(String endpoint, Map<String, dynamic> body) async {
    return await http.put(
      Uri.parse("${Config.apiBaseUrl}$endpoint"),
      headers: {
        "Content-Type": "application/json"
      },
      body: jsonEncode(body)
    );
  }

  Future<http.Response> delete(String endpoint) async {
    return await http.delete(
      Uri.parse("${Config.apiBaseUrl}$endpoint"),
      headers: {
        "Content-Type": "application/json"
      }
    );
  }
}