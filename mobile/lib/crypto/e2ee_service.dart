import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import 'crypto_profile.dart';
import 'identity_bundle.dart';

class E2eeService {
  static final E2eeService instance = E2eeService._();
  E2eeService._();

  final X25519 _x25519 = X25519();
  final Ed25519 _ed25519 = Ed25519();
  final AesGcm _aes = AesGcm.with256bits();

  final Hkdf _hkdf = Hkdf(
    hmac: Hmac.sha256(),
    outputLength: 32,
  );

  Future<Map<String, dynamic>> encryptMessage({
    required String messageId,
    required String chatId,
    required String senderId,
    required String plaintext,
    required IdentityBundle senderIdentity,
    required List<CryptoProfile> chatMembers,
  }) async {
    if (!chatMembers.any(
          (member) => member.userId == senderId,
    )) {
      throw StateError(
        'The sender profile is missing.',
      );
    }

    /*
     * Encrypt the actual message once.
     */
    final messageKey = await _aes.newSecretKey();

    final payloadAad = _payloadAad(
      messageId: messageId,
      chatId: chatId,
      senderId: senderId,
    );

    final payloadBox = await _aes.encrypt(
      utf8.encode(plaintext),
      secretKey: messageKey,
      aad: payloadAad,
    );

    final messageKeyBytes =
    await messageKey.extractBytes();

    /*
     * One ephemeral key pair for this message.
     */
    final ephemeralPair =
    await _x25519.newKeyPair();

    final ephemeralPublicKey =
    await ephemeralPair.extractPublicKey();

    final ephemeralPublicKeyBase64 =
    base64Encode(ephemeralPublicKey.bytes);

    final envelopes = <Map<String, dynamic>>[];

    for (final member in chatMembers) {
      final remotePublicKey = SimplePublicKey(
        base64Decode(member.encryptionPublicKey),
        type: KeyPairType.x25519,
      );

      final sharedSecret =
      await _x25519.sharedSecretKey(
        keyPair: ephemeralPair,
        remotePublicKey: remotePublicKey,
      );

      final wrappingKey = await _hkdf.deriveKey(
        secretKey: sharedSecret,
        nonce: utf8.encode(messageId),
        info: utf8.encode(
          'Messenger|e2ee-v1|key-wrap|'
              '${member.userId}',
        ),
      );

      final wrappedKeyBox = await _aes.encrypt(
        messageKeyBytes,
        secretKey: wrappingKey,
        aad: _wrapAad(
          messageId: messageId,
          recipientUserId: member.userId,
        ),
      );

      envelopes.add({
        'recipientUserId': member.userId,
        'wrappedKeyNonce':
        base64Encode(wrappedKeyBox.nonce),
        'wrappedKeyCiphertext':
        base64Encode(wrappedKeyBox.cipherText),
        'wrappedKeyMac':
        base64Encode(wrappedKeyBox.mac.bytes),
      });
    }

    final payloadNonce =
    base64Encode(payloadBox.nonce);

    final payloadCiphertext =
    base64Encode(payloadBox.cipherText);

    final payloadMac =
    base64Encode(payloadBox.mac.bytes);

    final signableBytes = _signableBytes(
      messageId: messageId,
      chatId: chatId,
      senderId: senderId,
      ephemeralPublicKey:
      ephemeralPublicKeyBase64,
      payloadNonce: payloadNonce,
      payloadCiphertext: payloadCiphertext,
      payloadMac: payloadMac,
    );

    final signature = await _ed25519.sign(
      signableBytes,
      keyPair: senderIdentity.signingKeyPair(),
    );

    return {
      'messageId': messageId,
      'chatId': chatId,
      'senderId': senderId,
      'protocolVersion': 1,
      'ephemeralPublicKey':
      ephemeralPublicKeyBase64,
      'payloadNonce': payloadNonce,
      'payloadCiphertext': payloadCiphertext,
      'payloadMac': payloadMac,
      'signature': base64Encode(signature.bytes),
      'envelopes': envelopes,
    };
  }

  Future<String> decryptMessage({
    required Map<String, dynamic> message,
    required IdentityBundle ownIdentity,
    required String myUserId,
    required CryptoProfile senderProfile,
  }) async {
    final protocolVersion =
    message['protocolVersion'] as int;

    if (protocolVersion != 1) {
      throw const FormatException(
        'Unsupported E2EE protocol version.',
      );
    }

    final messageId =
    message['messageId'] as String;

    final chatId =
    message['chatId'] as String;

    final senderId =
    message['senderId'] as String;

    final ephemeralPublicKeyBase64 =
    message['ephemeralPublicKey'] as String;

    final payloadNonce =
    message['payloadNonce'] as String;

    final payloadCiphertext =
    message['payloadCiphertext'] as String;

    final payloadMac =
    message['payloadMac'] as String;

    /*
     * Verify sender signature before decrypting.
     */
    final signableBytes = _signableBytes(
      messageId: messageId,
      chatId: chatId,
      senderId: senderId,
      ephemeralPublicKey:
      ephemeralPublicKeyBase64,
      payloadNonce: payloadNonce,
      payloadCiphertext: payloadCiphertext,
      payloadMac: payloadMac,
    );

    final signature = Signature(
      base64Decode(message['signature'] as String),
      publicKey: SimplePublicKey(
        base64Decode(
          senderProfile.signingPublicKey,
        ),
        type: KeyPairType.ed25519,
      ),
    );

    final signatureValid =
    await _ed25519.verify(
      signableBytes,
      signature: signature,
    );

    if (!signatureValid) {
      throw StateError(
        'Message signature verification failed.',
      );
    }

    final ephemeralPublicKey =
    SimplePublicKey(
      base64Decode(ephemeralPublicKeyBase64),
      type: KeyPairType.x25519,
    );

    final sharedSecret =
    await _x25519.sharedSecretKey(
      keyPair: ownIdentity.encryptionKeyPair(),
      remotePublicKey: ephemeralPublicKey,
    );

    final envelopes = message['envelopes'] as List<dynamic>;
    final envelope = envelopes
        .cast<Map<String, dynamic>>()
        .firstWhere(
          (e) => e['recipientUserId'] == myUserId,
          orElse: () => throw StateError('No envelope for recipient $myUserId'),
        );

    final recipientUserId =
    envelope['recipientUserId'] as String;

    final wrappingKey = await _hkdf.deriveKey(
      secretKey: sharedSecret,
      nonce: utf8.encode(messageId),
      info: utf8.encode(
        'Messenger|e2ee-v1|key-wrap|'
            '$recipientUserId',
      ),
    );

    final wrappedKeyBox = SecretBox(
      base64Decode(
        envelope['wrappedKeyCiphertext']
        as String,
      ),
      nonce: base64Decode(
        envelope['wrappedKeyNonce'] as String,
      ),
      mac: Mac(
        base64Decode(
          envelope['wrappedKeyMac'] as String,
        ),
      ),
    );

    final messageKeyBytes = await _aes.decrypt(
      wrappedKeyBox,
      secretKey: wrappingKey,
      aad: _wrapAad(
        messageId: messageId,
        recipientUserId: recipientUserId,
      ),
    );

    final payloadBox = SecretBox(
      base64Decode(payloadCiphertext),
      nonce: base64Decode(payloadNonce),
      mac: Mac(base64Decode(payloadMac)),
    );

    final plaintextBytes = await _aes.decrypt(
      payloadBox,
      secretKey: SecretKey(messageKeyBytes),
      aad: _payloadAad(
        messageId: messageId,
        chatId: chatId,
        senderId: senderId,
      ),
    );

    return utf8.decode(plaintextBytes);
  }

  List<int> _payloadAad({
    required String messageId,
    required String chatId,
    required String senderId,
  }) {
    return utf8.encode(
      'Messenger|e2ee-v1|payload|'
          '$messageId|$chatId|$senderId',
    );
  }

  List<int> _wrapAad({
    required String messageId,
    required String recipientUserId,
  }) {
    return utf8.encode(
      'Messenger|e2ee-v1|key-wrap|'
          '$messageId|$recipientUserId',
    );
  }

  List<int> _signableBytes({
    required String messageId,
    required String chatId,
    required String senderId,
    required String ephemeralPublicKey,
    required String payloadNonce,
    required String payloadCiphertext,
    required String payloadMac,
  }) {
    return utf8.encode([
      'MessengerE2EE',
      '1',
      messageId,
      chatId,
      senderId,
      ephemeralPublicKey,
      payloadNonce,
      payloadCiphertext,
      payloadMac,
    ].join('\n'));
  }
}