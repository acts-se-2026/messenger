import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'http_service.dart';

class AuthService {
  final HttpService _http = HttpService.instance;

  Future<bool> login(String username, String password) async {
    return true;
    final response = await _http.post(
      "/api/Auth/login",
      {
        "username": username,
        "password": password
      }
    );

    ///return response.statusCode == 200;

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString("token", data["token"]);
      return true;
    }

    return false;
  }

  Future<void> logout() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove("token");
  }

  Future<bool> register(String username, String password) async {
    return true;
    final response = await _http.post(
      "/api/Auth/register",
      {
        "username": username,
        "password": password
      }
    );

    return response.statusCode == 200;
  }

  Future<bool> deleteAccount() async {
    ///logic for acc deletion
    return false;
  }
}