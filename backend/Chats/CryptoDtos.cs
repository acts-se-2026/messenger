public record RegisterCryptoProfileRequest(
    int KeyVersion,
    string EncryptionPublicKey,
    string SigningPublicKey,
    string EncryptedBackupJson
);

public record UpdateCryptoBackupRequest(
    string EncryptedBackupJson
);

public record CryptoProfileDto(
    Guid UserId,
    int KeyVersion,
    string EncryptionPublicKey,
    string SigningPublicKey
);

public record CryptoProfileWithBackupDto(
    Guid UserId,
    int KeyVersion,
    string EncryptionPublicKey,
    string SigningPublicKey,
    string EncryptedBackupJson
);

public record ChatCryptoSnapshotDto(
    Guid ChatId,
    long MembershipVersion,
    List<CryptoProfileDto> Members
);

public record EditEncryptedMessageRequest(
    string PayloadNonce,
    string PayloadCiphertext,
    string PayloadMac,
    string Signature
);

public record ReplyEncryptedMessageRequest(Guid chatId, Guid messageId, Guid replyMessageId, CancellationToken token);