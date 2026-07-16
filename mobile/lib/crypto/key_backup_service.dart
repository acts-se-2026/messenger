import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import 'identity_bundle.dart';

class KeyBackupService {
  final AesGcm _aes = AesGcm.with256bits();

  final Argon2id _argon2id = Argon2id(
    memory: 19 * 1024,
    iterations: 2,
    parallelism: 1,
    hashLength: 32,
  );

  Future<Map<String, dynamic>> createBackup({
    required IdentityBundle identity,
    required String recoveryPassphrase,
  }) async {
    if (recoveryPassphrase.length < 16) {
      throw ArgumentError(
        'Use a strong recovery passphrase.',
      );
    }

    final identityBytes = utf8.encode(
      jsonEncode(identity.toJson()),
    );

    /*
     * Random key that protects the private identity.
     */
    final vaultKey = await _aes.newSecretKey();

    final encryptedIdentity = await _aes.encrypt(
      identityBytes,
      secretKey: vaultKey,
      aad: utf8.encode(
        'Messenger|identity-backup|v1',
      ),
    );

    final salt = _randomBytes(16);

    final wrappingKey =
    await _argon2id.deriveKeyFromPassword(
      password: recoveryPassphrase,
      nonce: salt,
    );

    final vaultKeyBytes = await vaultKey.extractBytes();

    final encryptedVaultKey = await _aes.encrypt(
      vaultKeyBytes,
      secretKey: wrappingKey,
      aad: utf8.encode(
        'Messenger|vault-key|v1',
      ),
    );

    return {
      'version': 1,
      'kdf': {
        'name': 'ARGON2ID',
        'memoryKiB': 19 * 1024,
        'iterations': 2,
        'parallelism': 1,
        'salt': base64Encode(salt),
      },
      'encryptedVaultKey': _secretBoxToJson(
        encryptedVaultKey,
      ),
      'encryptedIdentity': _secretBoxToJson(
        encryptedIdentity,
      ),
    };
  }

  Future<IdentityBundle> restoreBackup({
    required Map<String, dynamic> backup,
    required String recoveryPassphrase,
  }) async {
    if (backup['version'] != 1) {
      throw const FormatException(
        'Unsupported backup version.',
      );
    }

    final kdf =
    backup['kdf'] as Map<String, dynamic>;

    if (kdf['name'] != 'ARGON2ID') {
      throw const FormatException(
        'Unsupported backup KDF.',
      );
    }

    final argon2 = Argon2id(
      memory: kdf['memoryKiB'] as int,
      iterations: kdf['iterations'] as int,
      parallelism: kdf['parallelism'] as int,
      hashLength: 32,
    );

    final wrappingKey =
    await argon2.deriveKeyFromPassword(
      password: recoveryPassphrase,
      nonce: base64Decode(kdf['salt'] as String),
    );

    final encryptedVaultKey = _secretBoxFromJson(
      backup['encryptedVaultKey']
      as Map<String, dynamic>,
    );

    final vaultKeyBytes = await _aes.decrypt(
      encryptedVaultKey,
      secretKey: wrappingKey,
      aad: utf8.encode(
        'Messenger|vault-key|v1',
      ),
    );

    final encryptedIdentity = _secretBoxFromJson(
      backup['encryptedIdentity']
      as Map<String, dynamic>,
    );

    final identityBytes = await _aes.decrypt(
      encryptedIdentity,
      secretKey: SecretKey(vaultKeyBytes),
      aad: utf8.encode(
        'Messenger|identity-backup|v1',
      ),
    );

    return IdentityBundle.fromJson(
      jsonDecode(
        utf8.decode(identityBytes),
      ) as Map<String, dynamic>,
    );
  }

  Map<String, dynamic> _secretBoxToJson(
      SecretBox box,
      ) {
    return {
      'nonce': base64Encode(box.nonce),
      'ciphertext': base64Encode(box.cipherText),
      'mac': base64Encode(box.mac.bytes),
    };
  }

  SecretBox _secretBoxFromJson(
      Map<String, dynamic> json,
      ) {
    return SecretBox(
      base64Decode(json['ciphertext'] as String),
      nonce: base64Decode(json['nonce'] as String),
      mac: Mac(
        base64Decode(json['mac'] as String),
      ),
    );
  }

  List<int> _randomBytes(int length) {
    final random = Random.secure();

    return List<int>.generate(
      length,
          (_) => random.nextInt(256),
    );
  }
}