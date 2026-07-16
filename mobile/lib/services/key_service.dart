import '../crypto/crypto_profile.dart';
import '../crypto/identity_bundle.dart';
import '../crypto/identity_storage.dart';
import 'chat_service.dart';

class KeyService {
  static final KeyService instance = KeyService._();
  KeyService._();

  final _storage = IdentityStorage();
  IdentityBundle? _identity;
  final _cache = <String, CryptoProfile?>{};

  IdentityBundle? get localIdentity => _identity;

  Future<IdentityBundle?> loadIdentity() async {
    _identity ??= await _storage.load();
    return _identity;
  }

  /// Ensures a local identity bundle exists and its public keys are on the
  /// server. Safe to call multiple times — idempotent after first success.
  Future<IdentityBundle> ensureIdentity() async {
    if (_identity != null) return _identity!;

    _identity = await _storage.load();
    if (_identity != null) {
      // Re-upload in case the backend lost the record (fire-and-forget).
      ChatService.instance.uploadCryptoProfile(_identity!).ignore();
      return _identity!;
    }

    final fresh = await IdentityBundle.generate();
    await _storage.save(fresh);
    _identity = fresh;

    // Best-effort upload — E2EE messages fall back to plaintext until this
    // succeeds and peer fetches reflect our key.
    ChatService.instance.uploadCryptoProfile(fresh).ignore();

    return fresh;
  }

  /// Returns the cached or freshly-fetched CryptoProfile for [userId],
  /// or null if the server has no profile for that user yet.
  Future<CryptoProfile?> getCryptoProfile(String userId) async {
    if (_cache.containsKey(userId)) return _cache[userId];
    final profile = await ChatService.instance.getCryptoProfile(userId);
    _cache[userId] = profile;
    return profile;
  }

  /// Fetches profiles for all [userIds], skipping those with no profile.
  Future<List<CryptoProfile>> getCryptoProfiles(List<String> userIds) async {
    final result = <CryptoProfile>[];
    for (final id in userIds) {
      final p = await getCryptoProfile(id);
      if (p != null) result.add(p);
    }
    return result;
  }

  /// Evict a single cached profile so it is re-fetched next time.
  void evictProfile(String userId) => _cache.remove(userId);

  /// Clear the in-memory identity and profile cache (call on logout).
  void clearIdentity() {
    _identity = null;
    _cache.clear();
  }

  /// Clear identity from both memory and secure storage (call on account delete).
  Future<void> deleteIdentity() async {
    await _storage.delete();
    clearIdentity();
  }
}
