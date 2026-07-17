import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'http_service.dart';
import 'crypto_service.dart';
import 'key_service.dart';
import 'signalr_service.dart';

class AuthService {
  final HttpService _http = HttpService.instance;
  final Hasher hasher = Hasher.instance;

  Future<bool> login(String email, String password) async {
    final response = await _http.post(
      "/api/Auth/login",
      {
        "email": email,
        "password": hasher.hashPassword(password),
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

      final userId = data["userId"] as String?;
      if (userId != null) {
        prefs.setString("userId", userId);
        KeyService.instance.setCurrentUser(userId);
      }

      if (data["username"] != null) {
        prefs.setString("username", data["username"]);
      }

      if (data["email"] != null) {
        prefs.setString("email", data["email"]);
      }

      if (data["expiresAt"] != null) {
        prefs.setString("expiresAt", data["expiresAt"]);
      }

      // Fire-and-forget — don't block the login flow on key generation.
      KeyService.instance.ensureIdentity().ignore();

      return true;
    }

    return false;
  }

  Future<void> logout() async {
    SignalRService.instance.disconnect();
    KeyService.instance.clearIdentity();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove("token");
    await prefs.remove("userId");
    await prefs.remove("username");
    await prefs.remove("email");
    await prefs.remove("expiresAt");
  }

  Future<bool> register(String username, String email, String password) async {
    final response = await _http.post(
      "/api/Auth/register",
      {
        "username": username,
        "email": email,
        "password": hasher.hashPassword(password),
      }
    );

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      final token = data["token"];

      if (token != null) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString("token", token);

        final userId = data["userId"] as String?;
        if (userId != null) {
          prefs.setString("userId", userId);
          KeyService.instance.setCurrentUser(userId);
        }

        if (data["username"] != null) {
          prefs.setString("username", data["username"]);
        }

        if (data["email"] != null) {
          prefs.setString("email", data["email"]);
        }

        if (data["expiresAt"] != null) {
          prefs.setString("expiresAt", data["expiresAt"]);
        }

        KeyService.instance.ensureIdentity().ignore();
      }

      return true;
    }

    return false;
  }

  Future<bool> deleteAccount() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString("token");
    if (token == null) return false;

    final response = await _http.delete(
      "/api/Auth/delete-account",
      headers: {"Authorization": "Bearer $token"}
    );

    if (response.statusCode == 204) {
      SignalRService.instance.disconnect();
      await KeyService.instance.deleteIdentity();
      await prefs.remove("token");
      await prefs.remove("userId");
      await prefs.remove("username");
      await prefs.remove("email");
      await prefs.remove("expiresAt");
      return true;
    }

    return false;
  }
}