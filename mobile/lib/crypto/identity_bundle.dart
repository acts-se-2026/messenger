import 'dart:convert';

import 'package:cryptography/cryptography.dart';

class IdentityBundle {
  final List<int> encryptionPrivateKey;
  final List<int> encryptionPublicKey;
  final List<int> signingPrivateKey;
  final List<int> signingPublicKey;

  const IdentityBundle({
    required this.encryptionPrivateKey,
    required this.encryptionPublicKey,
    required this.signingPrivateKey,
    required this.signingPublicKey,
  });

  static Future<IdentityBundle> generate() async {
    final x25519 = X25519();
    final ed25519 = Ed25519();

    final encryptionPair =
    await (await x25519.newKeyPair()).extract();

    final signingPair =
    await (await ed25519.newKeyPair()).extract();

    return IdentityBundle(
      encryptionPrivateKey:
      await encryptionPair.extractPrivateKeyBytes(),
      encryptionPublicKey:
      encryptionPair.publicKey.bytes,
      signingPrivateKey:
      await signingPair.extractPrivateKeyBytes(),
      signingPublicKey:
      signingPair.publicKey.bytes,
    );
  }

  SimpleKeyPairData encryptionKeyPair() {
    return SimpleKeyPairData(
      encryptionPrivateKey,
      publicKey: SimplePublicKey(
        encryptionPublicKey,
        type: KeyPairType.x25519,
      ),
      type: KeyPairType.x25519,
    );
  }

  SimpleKeyPairData signingKeyPair() {
    return SimpleKeyPairData(
      signingPrivateKey,
      publicKey: SimplePublicKey(
        signingPublicKey,
        type: KeyPairType.ed25519,
      ),
      type: KeyPairType.ed25519,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'version': 1,
      'encryptionPrivateKey':
      base64Encode(encryptionPrivateKey),
      'encryptionPublicKey':
      base64Encode(encryptionPublicKey),
      'signingPrivateKey':
      base64Encode(signingPrivateKey),
      'signingPublicKey':
      base64Encode(signingPublicKey),
    };
  }

  factory IdentityBundle.fromJson(
      Map<String, dynamic> json,
      ) {
    if (json['version'] != 1) {
      throw const FormatException(
        'Unsupported identity version.',
      );
    }

    return IdentityBundle(
      encryptionPrivateKey: base64Decode(
        json['encryptionPrivateKey'] as String,
      ),
      encryptionPublicKey: base64Decode(
        json['encryptionPublicKey'] as String,
      ),
      signingPrivateKey: base64Decode(
        json['signingPrivateKey'] as String,
      ),
      signingPublicKey: base64Decode(
        json['signingPublicKey'] as String,
      ),
    );
  }
}