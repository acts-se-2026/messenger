import '../crypto/crypto_profile.dart';
import 'chat_model.dart';

class EncryptedEnvelopeModel {
  final String recipientUserId;
  final int recipientKeyVersion;
  final String createdByUserId;
  final int creatorKeyVersion;
  final int envelopeType;
  final String wrappingEphemeralPublicKey;
  final String wrappedKeyNonce;
  final String wrappedKeyCiphertext;
  final String wrappedKeyMac;
  final String envelopeSignature;

  const EncryptedEnvelopeModel({
    required this.recipientUserId,
    required this.recipientKeyVersion,
    required this.createdByUserId,
    required this.creatorKeyVersion,
    required this.envelopeType,
    required this.wrappingEphemeralPublicKey,
    required this.wrappedKeyNonce,
    required this.wrappedKeyCiphertext,
    required this.wrappedKeyMac,
    required this.envelopeSignature,
  });

  factory EncryptedEnvelopeModel.fromJson(Map<String, dynamic> j) =>
      EncryptedEnvelopeModel(
        recipientUserId: j['recipientUserId'] as String,
        recipientKeyVersion: (j['recipientKeyVersion'] as num).toInt(),
        createdByUserId: j['createdByUserId'] as String,
        creatorKeyVersion: (j['creatorKeyVersion'] as num).toInt(),
        envelopeType: (j['envelopeType'] as num).toInt(),
        wrappingEphemeralPublicKey:
            j['wrappingEphemeralPublicKey'] as String,
        wrappedKeyNonce: j['wrappedKeyNonce'] as String,
        wrappedKeyCiphertext: j['wrappedKeyCiphertext'] as String,
        wrappedKeyMac: j['wrappedKeyMac'] as String,
        envelopeSignature: j['envelopeSignature'] as String,
      );
}

class EncryptedMessageModel {
  final String messageId;
  final String chatId;
  final String senderId;
  final int senderKeyVersion;
  final int seq;
  final int protocolVersion;
  final int membershipVersion;
  final String payloadNonce;
  final String payloadCiphertext;
  final String payloadMac;
  final String signature;
  // null when isDeleted (server removes envelopes on delete)
  final EncryptedEnvelopeModel? envelope;
  final DateTime createdAt;
  final bool isDeleted;
  final bool isEdited;

  const EncryptedMessageModel({
    required this.messageId,
    required this.chatId,
    required this.senderId,
    required this.senderKeyVersion,
    required this.seq,
    required this.protocolVersion,
    required this.membershipVersion,
    required this.payloadNonce,
    required this.payloadCiphertext,
    required this.payloadMac,
    required this.signature,
    required this.envelope,
    required this.createdAt,
    this.isDeleted = false,
    this.isEdited = false,
  });

  factory EncryptedMessageModel.fromJson(Map<String, dynamic> j) =>
      EncryptedMessageModel(
        messageId: j['messageId'] as String,
        chatId: j['chatId'] as String,
        senderId: j['senderId'] as String,
        senderKeyVersion: (j['senderKeyVersion'] as num).toInt(),
        seq: (j['seq'] as num).toInt(),
        protocolVersion: (j['protocolVersion'] as num).toInt(),
        membershipVersion: (j['membershipVersion'] as num).toInt(),
        payloadNonce: (j['payloadNonce'] as String?) ?? '',
        payloadCiphertext: (j['payloadCiphertext'] as String?) ?? '',
        payloadMac: (j['payloadMac'] as String?) ?? '',
        signature: (j['signature'] as String?) ?? '',
        envelope: j['envelope'] != null
            ? EncryptedEnvelopeModel.fromJson(
                j['envelope'] as Map<String, dynamic>)
            : null,
        createdAt: DateTime.parse(j['createdAt'] as String).toLocal(),
        isDeleted: j['isDeleted'] as bool? ?? false,
        isEdited: j['isEdited'] as bool? ?? false,
      );

  MessageModel toMessageModel() => MessageModel(
        messageId: messageId,
        chatId: chatId,
        senderId: senderId,
        seq: seq,
        content: '',
        createdAt: createdAt,
      );
}

class ChatCryptoSnapshot {
  final String chatId;
  final int membershipVersion;
  final List<CryptoProfile> members;

  const ChatCryptoSnapshot({
    required this.chatId,
    required this.membershipVersion,
    required this.members,
  });

  factory ChatCryptoSnapshot.fromJson(Map<String, dynamic> j) =>
      ChatCryptoSnapshot(
        chatId: j['chatId'] as String,
        membershipVersion: (j['membershipVersion'] as num).toInt(),
        members: (j['members'] as List<dynamic>)
            .map((m) => CryptoProfile.fromJson(m as Map<String, dynamic>))
            .toList(),
      );
}
