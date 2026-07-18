public record EncryptedEnvelopeRequest(
    Guid RecipientUserId,
    int RecipientKeyVersion,
    string WrappingEphemeralPublicKey,
    string WrappedKeyNonce,
    string WrappedKeyCiphertext,
    string WrappedKeyMac,
    string EnvelopeSignature
);

public record SendEncryptedMessageRequest(
    Guid MessageId,
    int ProtocolVersion,
    int SenderKeyVersion,
    long MembershipVersion,
    string PayloadNonce,
    string PayloadCiphertext,
    string PayloadMac,
    string Signature,
    List<EncryptedEnvelopeRequest> Envelopes,
    Guid? ReplyingToMessageId
);

public record EncryptedEnvelopeDto(
    Guid RecipientUserId,
    int RecipientKeyVersion,
    Guid CreatedByUserId,
    int CreatorKeyVersion,
    int EnvelopeType,
    string WrappingEphemeralPublicKey,
    string WrappedKeyNonce,
    string WrappedKeyCiphertext,
    string WrappedKeyMac,
    string EnvelopeSignature
);

public record EncryptedMessageDto(
    Guid MessageId,
    Guid ChatId,
    Guid SenderId,
    int SenderKeyVersion,
    long Seq,
    int ProtocolVersion,
    long MembershipVersion,
    string PayloadNonce,
    string PayloadCiphertext,
    string PayloadMac,
    string Signature,
    EncryptedEnvelopeDto Envelope,
    DateTime CreatedAt,
    bool IsEdited,
    DateTime? EditedAt,
    bool IsDeleted,
    DateTime? DeletedAt,
    Guid? ReplyingTo
);

public record HistoryEnvelopeRequest(
    Guid MessageId,
    int RecipientKeyVersion,
    int CreatorKeyVersion,
    string WrappingEphemeralPublicKey,
    string WrappedKeyNonce,
    string WrappedKeyCiphertext,
    string WrappedKeyMac,
    string EnvelopeSignature
);

public record GrantHistoryRequest(
    Guid RecipientUserId,
    List<HistoryEnvelopeRequest> Envelopes
);