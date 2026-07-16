import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../crypto/crypto_profile.dart';
import '../crypto/identity_bundle.dart';
import '../models/chat_model.dart';
import 'http_service.dart';

class ChatService {
  static final ChatService instance = ChatService._();
  ChatService._();

  final HttpService _http = HttpService.instance;

  Future<Map<String, String>> _authHeader() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('token') ?? '';
    return {'Authorization': 'Bearer $token'};
  }

  Future<List<UserInfo>> getAllUsers() async {
    try {
      final response = await _http.get('/api/users', null, await _authHeader());
      if (response.statusCode == 200) {
        final list = jsonDecode(response.body) as List<dynamic>;
        return list
            .map((u) => UserInfo.fromJson(u as Map<String, dynamic>))
            .toList();
      }
    } on ConnectionException {
      rethrow;
    } catch (_) {}
    return [];
  }

  Future<ChatModel?> createChat(List<String> userIds) async {
    try {
      final response = await _http.post(
        '/api/chats',
        {'userIds': userIds},
        await _authHeader(),
      );
      if (response.statusCode == 201) {
        return ChatModel.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
      }
    } on ConnectionException {
      rethrow;
    } catch (_) {}
    return null;
  }

  Future<List<ChatModel>> getChats() async {
    try {
      final response = await _http.get('/api/chats', null, await _authHeader());
      if (response.statusCode == 200) {
        final list = jsonDecode(response.body) as List<dynamic>;
        return list
            .map((e) => ChatModel.fromJson(e as Map<String, dynamic>))
            .toList();
      }
    } on ConnectionException {
      rethrow;
    } catch (_) {}
    return [];
  }

  Future<List<MessageModel>> getMessages(String chatId, {int? after}) async {
    final endpoint = after != null
        ? '/api/chats/$chatId/messages?after=$after'
        : '/api/chats/$chatId/messages';
    try {
      final response = await _http.get(endpoint, null, await _authHeader());
      if (response.statusCode == 200) {
        final list = jsonDecode(response.body) as List<dynamic>;
        return list
            .map((e) => MessageModel.fromJson(e as Map<String, dynamic>))
            .toList();
      }
    } on ConnectionException {
      rethrow;
    } catch (_) {}
    return [];
  }

  Future<bool> addUserToChat(String chatId, String userId) async {
    try {
      final response = await _http.post(
        '/api/chats/$chatId/users',
        {'userId': userId},
        await _authHeader(),
      );
      return response.statusCode == 201;
    } on ConnectionException {
      rethrow;
    } catch (_) {}
    return false;
  }

  Future<bool> removeUserFromChat(String chatId, String userId) async {
    try {
      final response = await _http.delete(
        '/api/chats/$chatId/users/$userId',
        headers: await _authHeader(),
      );
      return response.statusCode == 204;
    } on ConnectionException {
      rethrow;
    } catch (_) {}
    return false;
  }

  Future<bool> deleteChat(String chatId) async {
    try {
      final response = await _http.delete(
        '/api/chats/$chatId',
        headers: await _authHeader(),
      );
      return response.statusCode == 204;
    } on ConnectionException {
      rethrow;
    } catch (_) {}
    return false;
  }

  /// Uploads the local public keys to the server.
  /// Returns true on success; silently returns false on any error so callers
  /// can fire-and-forget.
  Future<bool> uploadCryptoProfile(IdentityBundle identity) async {
    try {
      final response = await _http.put(
        '/api/users/crypto-profile',
        {
          'encryptionPublicKey': base64Encode(identity.encryptionPublicKey),
          'signingPublicKey': base64Encode(identity.signingPublicKey),
          'keyVersion': 1,
        },
        await _authHeader(),
      );
      return response.statusCode == 200 || response.statusCode == 204;
    } catch (_) {}
    return false;
  }

  /// Fetches the public key profile for [userId].
  /// Returns null if the server has no profile for that user yet.
  Future<CryptoProfile?> getCryptoProfile(String userId) async {
    try {
      final response = await _http.get(
        '/api/users/$userId/crypto-profile',
        null,
        await _authHeader(),
      );
      if (response.statusCode == 200) {
        return CryptoProfile.fromJson(
          jsonDecode(response.body) as Map<String, dynamic>,
        );
      }
    } catch (_) {}
    return null;
  }
}
