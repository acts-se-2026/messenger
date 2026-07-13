import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'http_service.dart';

class AuthService {
  final HttpService _http = HttpService.instance;

  Future<bool> login(String email, String password) async {
    final response = await _http.get(
      "/api/Auth/login",
      {
        "email": email,
        "encrypted_password": password,
      }
    );

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      final token = data["token"];

      if (token == null) {
        return false;
      }

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString("token", token);
      return true;
    }

    return false;
  }

  Future<void> logout() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove("token");
  }

  Future<bool> register(String username, String email, String password) async {
    final response = await _http.post(
      "/api/Auth/register",
      {
        "username": username,
        "email": email,
        "password": password,
      }
    );

    return response.statusCode == 200;
  }

  Future<bool> deleteAccount() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString("token");
    if (token == null) return false;

    final response = await _http.delete(
      "/api/Auth/delete-account",
      headers: {"Authorization": "Bearer $token"}
    );

    if (response.statusCode == 200) {
      await prefs.remove("token");
      return true;
    }

    return false;
  }
}