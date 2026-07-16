import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'identity_bundle.dart';

class IdentityStorage {
  static const _storage = FlutterSecureStorage();
  static const _storageKey = 'messenger_identity_v1';

  Future<void> save(IdentityBundle identity) async {
    await _storage.write(
      key: _storageKey,
      value: jsonEncode(identity.toJson()),
    );
  }

  Future<IdentityBundle?> load() async {
    final value = await _storage.read(key: _storageKey);

    if (value == null) {
      return null;
    }

    return IdentityBundle.fromJson(
      jsonDecode(value) as Map<String, dynamic>,
    );
  }

  Future<void> delete() async {
    await _storage.delete(key: _storageKey);
  }
}