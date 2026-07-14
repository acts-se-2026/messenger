import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'http_service.dart';

class ChatService {
  static final ChatService instance = ChatService._();
  ChatService._();

  final HttpService _http = HttpService.instance;

  Future<Map<String, String>> _authHeader() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString("token") ?? "";
    return {"Authorization": "Bearer $token"};
  }

  // TODO: wire up once backend adds GET /api/users?username=xxx
  Future<String?> findUserByUsername(String username) async {
    try {
      final response = await _http.get(
        "/api/users",
        null,
        {
          ...await _authHeader(),
          "username": username,
        },
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data["id"] as String?;
      }
    } on ConnectionException {
      rethrow;
    } catch (_) {}

    return null;
  }

  Future<String?> createChat(List<String> userIds) async {
    try {
      final response = await _http.post(
        "/api/chats",
        {"userIds": userIds},
        await _authHeader(),
      );

      if (response.statusCode == 201) {
        final data = jsonDecode(response.body);
        return data["id"] as String?;
      }
    } on ConnectionException {
      rethrow;
    } catch (_) {}

    return null;
  }
}