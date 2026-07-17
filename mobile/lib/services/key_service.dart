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

  // Per-user isolation: set this before calling ensureIdentity.
  String? _currentUserId;

  bool _keysMismatch = false;
  bool get keysMismatch => _keysMismatch;

  IdentityBundle? get localIdentity => _identity;

  /// Must be called whenever the logged-in user changes (login / logout).
  /// Clears any cached identity so the next ensureIdentity() loads the correct
  /// per-user keys from secure storage.
  void setCurrentUser(String userId) {
    if (_currentUserId == userId) return;
    _currentUserId = userId;
    _identity = null;
    _cache.clear();
    _keysMismatch = false;
  }

  Future<IdentityBundle?> loadIdentity() async {
    final uid = _currentUserId;
    if (uid == null || uid.isEmpty) return null;
    _identity ??= await _storage.load(userId: uid);
    return _identity;
  }

  Future<IdentityBundle> ensureIdentity() async {
    final uid = _currentUserId;
    if (uid == null || uid.isEmpty) {
      throw StateError('KeyService.setCurrentUser must be called before ensureIdentity');
    }
    if (_identity != null) return _identity!;

    _identity = await _storage.load(userId: uid);
    if (_identity != null) {
      _registerKeys(_identity!).ignore();
      return _identity!;
    }

    final fresh = await IdentityBundle.generate();
    await _storage.save(fresh, userId: uid);
    _identity = fresh;
    _registerKeys(fresh).ignore();
    return fresh;
  }

  Future<void> _registerKeys(IdentityBundle identity) async {
    final uid = _currentUserId;
    if (uid == null || uid.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      // Per-user recovery code so multiple accounts on one device don't collide.
      final perUserKey = 'e2ee_recovery_code_$uid';
      var recoveryCode = prefs.getString(perUserKey)
          ?? prefs.getString('e2ee_recovery_code'); // one-time legacy migration
      recoveryCode ??= '${const Uuid().v4()}${const Uuid().v4()}';
      await prefs.setString(perUserKey, recoveryCode);

      final backup = await KeyBackupService().createBackup(
        identity: identity,
        recoveryPassphrase: recoveryCode,
      );
      final result = await ChatService.instance
          .registerCryptoProfile(identity, jsonEncode(backup));
      if (result == null) {
        // 409: a profile already exists — verify the server keys match ours,
        // and attempt automatic key recovery if they don't.
        await _verifyServerKeys(identity);
      }
    } catch (_) {}
  }

  Future<void> _verifyServerKeys(IdentityBundle identity) async {
    final uid = _currentUserId;
    if (uid == null || uid.isEmpty) return;
    try {
      final profile = await ChatService.instance.getOwnCryptoProfile();
      if (profile == null) return;
      final localEnc = base64Encode(identity.encryptionPublicKey);
      final localSig = base64Encode(identity.signingPublicKey);
      if (profile.encryptionPublicKey == localEnc &&
          profile.signingPublicKey == localSig) {
        _keysMismatch = false;
        return;
      }

      // Keys differ — try to restore the original identity from the server backup.
      if (profile.encryptedBackupJson != null) {
        final recovered = await _attemptKeyRecovery(
            uid, profile.encryptedBackupJson!);
        if (recovered != null) {
          await _storage.save(recovered, userId: uid);
          _identity = recovered;
          _keysMismatch = false;
          return;
        }
      }

      _keysMismatch = true;
    } catch (_) {}
  }

  Future<IdentityBundle?> _attemptKeyRecovery(
      String uid, String encryptedBackupJson) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final recoveryCode = prefs.getString('e2ee_recovery_code_$uid')
          ?? prefs.getString('e2ee_recovery_code');
      if (recoveryCode == null) return null;
      final backup = jsonDecode(encryptedBackupJson) as Map<String, dynamic>;
      return await KeyBackupService().restoreBackup(
        backup: backup,
        recoveryPassphrase: recoveryCode,
      );
    } catch (_) {
      return null;
    }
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
    _keysMismatch = false;
  }

  Future<void> deleteIdentity() async {
    final uid = _currentUserId;
    if (uid != null && uid.isNotEmpty) {
      await _storage.delete(userId: uid);
    }
    clearIdentity();
  }
}