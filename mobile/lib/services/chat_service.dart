import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../crypto/crypto_profile.dart';
import '../crypto/identity_bundle.dart';
import '../models/chat_model.dart';
import '../models/encrypted_message_model.dart';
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

  Future<bool> addUserToChat(String chatId, String userId,
      {String historyShareMode = 'None'}) async {
    try {
      final response = await _http.post(
        '/api/chats/$chatId/users',
        {'userId': userId, 'historyShareMode': historyShareMode == 'None' ? 0 : historyShareMode == 'Last50' ? 1 : 2},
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

  /// POST /api/crypto/me — registers public keys.
  /// Returns: true = 200 (registered fresh), null = 409 (profile already exists), false = error.
  Future<bool?> registerCryptoProfile(
      IdentityBundle identity, String encryptedBackupJson) async {
    try {
      final response = await _http.post(
        '/api/crypto/me',
        {
          'keyVersion': 1,
          'encryptionPublicKey': base64Encode(identity.encryptionPublicKey),
          'signingPublicKey': base64Encode(identity.signingPublicKey),
          'encryptedBackupJson': encryptedBackupJson,
        },
        await _authHeader(),
      );
      if (response.statusCode == 200) return true;
      if (response.statusCode == 409) return null; // profile already exists
    } catch (_) {}
    return false;
  }

  /// GET /api/crypto/me
  Future<CryptoProfile?> getOwnCryptoProfile() async {
    try {
      final response =
          await _http.get('/api/crypto/me', null, await _authHeader());
      if (response.statusCode == 200) {
        return CryptoProfile.fromJson(
            jsonDecode(response.body) as Map<String, dynamic>);
      }
    } catch (_) {}
    return null;
  }

  /// GET /api/crypto/users/{userId}
  Future<CryptoProfile?> getCryptoProfile(String userId) async {
    try {
      final response = await _http.get(
        '/api/crypto/users/$userId',
        null,
        await _authHeader(),
      );
      if (response.statusCode == 200) {
        return CryptoProfile.fromJson(
            jsonDecode(response.body) as Map<String, dynamic>);
      }
    } catch (_) {}
    return null;
  }

  /// GET /api/chats/{chatId}/crypto-snapshot
  Future<ChatCryptoSnapshot?> getChatCryptoSnapshot(String chatId) async {
    try {
      final response = await _http.get(
        '/api/chats/$chatId/crypto-snapshot',
        null,
        await _authHeader(),
      );
      if (response.statusCode == 200) {
        return ChatCryptoSnapshot.fromJson(
            jsonDecode(response.body) as Map<String, dynamic>);
      }
    } catch (_) {}
    return null;
  }

  /// POST /api/chats/{chatId}/messages/encrypted
  Future<bool> sendEncryptedMessage(
      String chatId, Map<String, dynamic> payload) async {
    try {
      final response = await _http.post(
        '/api/chats/$chatId/messages/encrypted',
        payload,
        await _authHeader(),
      );
    return response.statusCode == 200 || response.statusCode == 201;
    } catch (_) {}
    return false;
  }

  /// PUT /api/chats/{chatId}/messages/{messageId}/encrypted
  Future<bool> editEncryptedMessage(
      String chatId, String messageId, Map<String, String> payload) async {
    try {
      final response = await _http.put(
        '/api/chats/$chatId/messages/$messageId/encrypted',
        payload,
        await _authHeader(),
      );
      return response.statusCode == 200;
    } catch (_) {}
    return false;
  }

  /// DELETE /api/chats/{chatId}/messages/{messageId}/encrypted
  /// Returns the HTTP status code so callers can surface failures clearly.
  Future<int> deleteEncryptedMessage(
      String chatId, String messageId) async {
    try {
      final response = await _http.delete(
        '/api/chats/$chatId/messages/$messageId/encrypted',
        headers: await _authHeader(),
      );
      return response.statusCode;
    } catch (_) {}
    return 0;
  }

  /// POST /api/chats/{chatId}/messages/history-envelopes
  /// Returns the HTTP status code (0 on network error).
  Future<int> grantMessageHistory(String chatId, String recipientUserId,
      List<Map<String, dynamic>> envelopes) async {
    try {
      final response = await _http.post(
        '/api/chats/$chatId/messages/history-envelopes',
        {'recipientUserId': recipientUserId, 'envelopes': envelopes},
        await _authHeader(),
      );
      return response.statusCode;
    } catch (_) {}
    return 0;
  }

  /// GET /api/chats/{chatId}/messages/encrypted?after={after}
  /// Default after=-1 so Seq > -1 returns ALL messages including seq=0.
  Future<List<EncryptedMessageModel>> getEncryptedMessages(
      String chatId, {int after = -1}) async {
    try {
      final response = await _http.get(
        '/api/chats/$chatId/messages/encrypted?after=$after',
        null,
        await _authHeader(),
      );
      if (response.statusCode == 200) {
        final list = jsonDecode(response.body) as List<dynamic>;
        return list
            .map((e) =>
                EncryptedMessageModel.fromJson(e as Map<String, dynamic>))
            .toList();
      }
    } catch (_) {}
    return [];
  }
}