import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../crypto/crypto_profile.dart';
import '../crypto/identity_bundle.dart';
import '../crypto/identity_storage.dart';
import '../crypto/key_backup_service.dart';
import 'chat_service.dart';

class KeyService {
  static final KeyService instance = KeyService._();
  KeyService._();

  static const int keyVersion = 1;

  final _storage = IdentityStorage();
  IdentityBundle? _identity;
  final _cache = <String, CryptoProfile?>{};

  IdentityBundle? get localIdentity => _identity;

  Future<IdentityBundle?> loadIdentity() async {
    _identity ??= await _storage.load();
    return _identity;
  }

  Future<IdentityBundle> ensureIdentity() async {
    if (_identity != null) return _identity!;

    _identity = await _storage.load();
    if (_identity != null) {
      _registerKeys(_identity!).ignore();
      return _identity!;
    }

    final fresh = await IdentityBundle.generate();
    await _storage.save(fresh);
    _identity = fresh;
    _registerKeys(fresh).ignore();
    return fresh;
  }

  Future<void> _registerKeys(IdentityBundle identity) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var recoveryCode = prefs.getString('e2ee_recovery_code');
      if (recoveryCode == null) {
        recoveryCode = '${const Uuid().v4()}${const Uuid().v4()}';
        await prefs.setString('e2ee_recovery_code', recoveryCode);
      }
      final backup = await KeyBackupService().createBackup(
        identity: identity,
        recoveryPassphrase: recoveryCode,
      );
      await ChatService.instance
          .registerCryptoProfile(identity, jsonEncode(backup));
    } catch (_) {}
  }

  Future<CryptoProfile?> getCryptoProfile(String userId) async {
    if (_cache.containsKey(userId)) return _cache[userId];
    final profile = await ChatService.instance.getCryptoProfile(userId);
    _cache[userId] = profile;
    return profile;
  }

  Future<List<CryptoProfile>> getCryptoProfiles(List<String> userIds) async {
    final result = <CryptoProfile>[];
    for (final id in userIds) {
      final p = await getCryptoProfile(id);
      if (p != null) result.add(p);
    }
    return result;
  }

  void evictProfile(String userId) => _cache.remove(userId);

  void clearIdentity() {
    _identity = null;
    _cache.clear();
  }

  Future<void> deleteIdentity() async {
    await _storage.delete();
    clearIdentity();
  }
}