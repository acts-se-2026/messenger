import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'identity_bundle.dart';

class IdentityStorage {
  static const _storage = FlutterSecureStorage();

  // Legacy key used before per-user storage was introduced.
  static const _legacyKey = 'messenger_identity_v1';

  static String _userKey(String userId) => 'messenger_identity_v1_$userId';

  Future<void> save(IdentityBundle identity, {required String userId}) async {
    await _storage.write(
      key: _userKey(userId),
      value: jsonEncode(identity.toJson()),
    );
  }

  Future<IdentityBundle?> load({required String userId}) async {
    var value = await _storage.read(key: _userKey(userId));

    // One-time migration from the old shared key to a per-user key.
    if (value == null) {
      value = await _storage.read(key: _legacyKey);
      if (value != null) {
        await _storage.write(key: _userKey(userId), value: value);
        await _storage.delete(key: _legacyKey);
      }
    }

    if (value == null) return null;
    return IdentityBundle.fromJson(
      jsonDecode(value) as Map<String, dynamic>,
    );
  }

  Future<void> delete({required String userId}) async {
    await _storage.delete(key: _userKey(userId));
  }
}