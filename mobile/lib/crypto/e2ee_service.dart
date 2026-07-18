import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import '../models/encrypted_message_model.dart';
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
    required int senderKeyVersion,
    required int membershipVersion,
    required String plaintext,
    required IdentityBundle senderIdentity,
    required List<CryptoProfile> chatMembers,
  }) async {
    final messageKey = await _aes.newSecretKey();
    final messageKeyBytes = await messageKey.extractBytes();

    final payloadBox = await _aes.encrypt(
      utf8.encode(plaintext),
      secretKey: messageKey,
      aad: _payloadAad(
        messageId: messageId,
        chatId: chatId,
        senderId: senderId,
      ),
    );

    final payloadNonce = base64Encode(payloadBox.nonce);
    final payloadCiphertext = base64Encode(payloadBox.cipherText);
    final payloadMac = base64Encode(payloadBox.mac.bytes);

    final outerSig = await _ed25519.sign(
      _signableBytes(
        messageId: messageId,
        chatId: chatId,
        senderId: senderId,
        payloadNonce: payloadNonce,
        payloadCiphertext: payloadCiphertext,
        payloadMac: payloadMac,
      ),
      keyPair: senderIdentity.signingKeyPair(),
    );

    final envelopes = <Map<String, dynamic>>[];

    for (final member in chatMembers) {
      final ephemeralPair = await _x25519.newKeyPair();
      final ephemeralPub = await ephemeralPair.extractPublicKey();
      final ephemeralPubB64 = base64Encode(ephemeralPub.bytes);

      final sharedSecret = await _x25519.sharedSecretKey(
        keyPair: ephemeralPair,
        remotePublicKey: SimplePublicKey(
          base64Decode(member.encryptionPublicKey),
          type: KeyPairType.x25519,
        ),
      );

      final wrappingKey = await _hkdf.deriveKey(
        secretKey: sharedSecret,
        nonce: utf8.encode(messageId),
        info: utf8.encode('Messenger|e2ee-v1|key-wrap|${member.userId}'),
      );

      final wrappedBox = await _aes.encrypt(
        messageKeyBytes,
        secretKey: wrappingKey,
        aad: _wrapAad(
          messageId: messageId,
          recipientUserId: member.userId,
        ),
      );

      final wrappedNonce = base64Encode(wrappedBox.nonce);
      final wrappedCipher = base64Encode(wrappedBox.cipherText);
      final wrappedMac = base64Encode(wrappedBox.mac.bytes);

      final envSig = await _ed25519.sign(
        _envelopeSignableBytes(
          messageId: messageId,
          recipientUserId: member.userId,
          wrappingEphemeralPublicKey: ephemeralPubB64,
          wrappedKeyNonce: wrappedNonce,
          wrappedKeyCiphertext: wrappedCipher,
          wrappedKeyMac: wrappedMac,
        ),
        keyPair: senderIdentity.signingKeyPair(),
      );

      envelopes.add({
        'recipientUserId': member.userId,
        'recipientKeyVersion': member.keyVersion,
        'createdByUserId': senderId,
        'creatorKeyVersion': senderKeyVersion,
        'envelopeType': 0,
        'wrappingEphemeralPublicKey': ephemeralPubB64,
        'wrappedKeyNonce': wrappedNonce,
        'wrappedKeyCiphertext': wrappedCipher,
        'wrappedKeyMac': wrappedMac,
        'envelopeSignature': base64Encode(envSig.bytes),
      });
    }

    return {
      'messageId': messageId,
      'senderKeyVersion': senderKeyVersion,
      'membershipVersion': membershipVersion,
      'protocolVersion': 1,
      'payloadNonce': payloadNonce,
      'payloadCiphertext': payloadCiphertext,
      'payloadMac': payloadMac,
      'signature': base64Encode(outerSig.bytes),
      'envelopes': envelopes,
    };
  }

  Future<String> decryptMessage({
    required EncryptedMessageModel message,
    required IdentityBundle ownIdentity,
    required CryptoProfile senderProfile,
  }) async {
    if (message.protocolVersion != 1) {
      throw const FormatException('Unsupported E2EE protocol version.');
    }

    final signatureValid = await _ed25519.verify(
      _signableBytes(
        messageId: message.messageId,
        chatId: message.chatId,
        senderId: message.senderId,
        payloadNonce: message.payloadNonce,
        payloadCiphertext: message.payloadCiphertext,
        payloadMac: message.payloadMac,
      ),
      signature: Signature(
        base64Decode(message.signature),
        publicKey: SimplePublicKey(
          base64Decode(senderProfile.signingPublicKey),
          type: KeyPairType.ed25519,
        ),
      ),
    );

    if (!signatureValid) {
      throw StateError('Message signature verification failed.');
    }

    final env = message.envelope;
    if (env == null) {
      throw StateError('No envelope (message deleted or not addressed to you)');
    }

    final sharedSecret = await _x25519.sharedSecretKey(
      keyPair: ownIdentity.encryptionKeyPair(),
      remotePublicKey: SimplePublicKey(
        base64Decode(env.wrappingEphemeralPublicKey),
        type: KeyPairType.x25519,
      ),
    );

    final wrappingKey = await _hkdf.deriveKey(
      secretKey: sharedSecret,
      nonce: utf8.encode(message.messageId),
      info: utf8.encode(
          'Messenger|e2ee-v1|key-wrap|${env.recipientUserId}'),
    );

    final messageKeyBytes = await _aes.decrypt(
      SecretBox(
        base64Decode(env.wrappedKeyCiphertext),
        nonce: base64Decode(env.wrappedKeyNonce),
        mac: Mac(base64Decode(env.wrappedKeyMac)),
      ),
      secretKey: wrappingKey,
      aad: _wrapAad(
        messageId: message.messageId,
        recipientUserId: env.recipientUserId,
      ),
    );

    final plaintextBytes = await _aes.decrypt(
      SecretBox(
        base64Decode(message.payloadCiphertext),
        nonce: base64Decode(message.payloadNonce),
        mac: Mac(base64Decode(message.payloadMac)),
      ),
      secretKey: SecretKey(messageKeyBytes),
      aad: _payloadAad(
        messageId: message.messageId,
        chatId: message.chatId,
        senderId: message.senderId,
      ),
    );

    return utf8.decode(plaintextBytes);
  }

  // ─── Helpers for edit and history-share ──────────────────────────────────────

  /// Extracts the raw AES-256 message key from the caller's envelope.
  /// Used to re-encrypt an edited payload with the same key, and to re-wrap
  /// keys for history sharing.
  Future<List<int>> extractMessageKey({
    required EncryptedMessageModel message,
    required IdentityBundle ownIdentity,
  }) async {
    final env = message.envelope;
    if (env == null) throw StateError('No envelope (message may be deleted)');
    final sharedSecret = await _x25519.sharedSecretKey(
      keyPair: ownIdentity.encryptionKeyPair(),
      remotePublicKey: SimplePublicKey(
        base64Decode(env.wrappingEphemeralPublicKey),
        type: KeyPairType.x25519,
      ),
    );
    final wrappingKey = await _hkdf.deriveKey(
      secretKey: sharedSecret,
      nonce: utf8.encode(message.messageId),
      info: utf8.encode(
          'Messenger|e2ee-v1|key-wrap|${env.recipientUserId}'),
    );
    return _aes.decrypt(
      SecretBox(
        base64Decode(env.wrappedKeyCiphertext),
        nonce: base64Decode(env.wrappedKeyNonce),
        mac: Mac(base64Decode(env.wrappedKeyMac)),
      ),
      secretKey: wrappingKey,
      aad: _wrapAad(
        messageId: message.messageId,
        recipientUserId: env.recipientUserId,
      ),
    );
  }

  /// Encrypts [plaintext] with [messageKeyBytes] (the original AES key).
  /// Returns the payload fields needed for PUT …/encrypted (edit endpoint).
  Future<Map<String, String>> encryptPayload({
    required String messageId,
    required String chatId,
    required String senderId,
    required String plaintext,
    required IdentityBundle senderIdentity,
    required List<int> messageKeyBytes,
  }) async {
    final messageKey = SecretKey(messageKeyBytes);
    final payloadBox = await _aes.encrypt(
      utf8.encode(plaintext),
      secretKey: messageKey,
      aad: _payloadAad(
        messageId: messageId,
        chatId: chatId,
        senderId: senderId,
      ),
    );
    final payloadNonce = base64Encode(payloadBox.nonce);
    final payloadCiphertext = base64Encode(payloadBox.cipherText);
    final payloadMac = base64Encode(payloadBox.mac.bytes);
    final outerSig = await _ed25519.sign(
      _signableBytes(
        messageId: messageId,
        chatId: chatId,
        senderId: senderId,
        payloadNonce: payloadNonce,
        payloadCiphertext: payloadCiphertext,
        payloadMac: payloadMac,
      ),
      keyPair: senderIdentity.signingKeyPair(),
    );
    return {
      'payloadNonce': payloadNonce,
      'payloadCiphertext': payloadCiphertext,
      'payloadMac': payloadMac,
      'signature': base64Encode(outerSig.bytes),
    };
  }

  /// Creates a single history envelope for [recipientProfile], wrapping
  /// [messageKeyBytes] so the recipient can decrypt a previously sent message.
  Future<Map<String, dynamic>> createHistoryEnvelope({
    required String messageId,
    required String recipientUserId,
    required CryptoProfile recipientProfile,
    required IdentityBundle senderIdentity,
    required int senderKeyVersion,
    required int recipientKeyVersion,
    required List<int> messageKeyBytes,
  }) async {
    final ephemeralPair = await _x25519.newKeyPair();
    final ephemeralPub = await ephemeralPair.extractPublicKey();
    final ephemeralPubB64 = base64Encode(ephemeralPub.bytes);

    final sharedSecret = await _x25519.sharedSecretKey(
      keyPair: ephemeralPair,
      remotePublicKey: SimplePublicKey(
        base64Decode(recipientProfile.encryptionPublicKey),
        type: KeyPairType.x25519,
      ),
    );
    final wrappingKey = await _hkdf.deriveKey(
      secretKey: sharedSecret,
      nonce: utf8.encode(messageId),
      info: utf8.encode('Messenger|e2ee-v1|key-wrap|$recipientUserId'),
    );
    final wrappedBox = await _aes.encrypt(
      messageKeyBytes,
      secretKey: wrappingKey,
      aad: _wrapAad(
        messageId: messageId,
        recipientUserId: recipientUserId,
      ),
    );
    final wrappedNonce = base64Encode(wrappedBox.nonce);
    final wrappedCipher = base64Encode(wrappedBox.cipherText);
    final wrappedMac = base64Encode(wrappedBox.mac.bytes);

    final envSig = await _ed25519.sign(
      _envelopeSignableBytes(
        messageId: messageId,
        recipientUserId: recipientUserId,
        wrappingEphemeralPublicKey: ephemeralPubB64,
        wrappedKeyNonce: wrappedNonce,
        wrappedKeyCiphertext: wrappedCipher,
        wrappedKeyMac: wrappedMac,
      ),
      keyPair: senderIdentity.signingKeyPair(),
    );
    return {
      'messageId': messageId,
      'recipientKeyVersion': recipientKeyVersion,
      'creatorKeyVersion': senderKeyVersion,
      'wrappingEphemeralPublicKey': ephemeralPubB64,
      'wrappedKeyNonce': wrappedNonce,
      'wrappedKeyCiphertext': wrappedCipher,
      'wrappedKeyMac': wrappedMac,
      'envelopeSignature': base64Encode(envSig.bytes),
    };
  }

  List<int> _payloadAad({
    required String messageId,
    required String chatId,
    required String senderId,
  }) =>
      utf8.encode('Messenger|e2ee-v1|payload|$messageId|$chatId|$senderId');

  List<int> _wrapAad({
    required String messageId,
    required String recipientUserId,
  }) =>
      utf8.encode('Messenger|e2ee-v1|key-wrap|$messageId|$recipientUserId');

  List<int> _signableBytes({
    required String messageId,
    required String chatId,
    required String senderId,
    required String payloadNonce,
    required String payloadCiphertext,
    required String payloadMac,
  }) =>
      utf8.encode([
        'MessengerE2EE',
        '1',
        messageId,
        chatId,
        senderId,
        payloadNonce,
        payloadCiphertext,
        payloadMac,
      ].join('\n'));

  List<int> _envelopeSignableBytes({
    required String messageId,
    required String recipientUserId,
    required String wrappingEphemeralPublicKey,
    required String wrappedKeyNonce,
    required String wrappedKeyCiphertext,
    required String wrappedKeyMac,
  }) =>
      utf8.encode([
        'MessengerE2EE',
        '1',
        'envelope',
        messageId,
        recipientUserId,
        wrappingEphemeralPublicKey,
        wrappedKeyNonce,
        wrappedKeyCiphertext,
        wrappedKeyMac,
      ].join('\n'));
}