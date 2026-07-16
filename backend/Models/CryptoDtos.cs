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