class CryptoProfile {
  final String userId;
  final int keyVersion;
  final String encryptionPublicKey;
  final String signingPublicKey;

  const CryptoProfile({
    required this.userId,
    required this.keyVersion,
    required this.encryptionPublicKey,
    required this.signingPublicKey,
  });

  factory CryptoProfile.fromJson(
      Map<String, dynamic> json,
      ) {
    return CryptoProfile(
      userId: json['userId'] as String,
      keyVersion: json['keyVersion'] as int,
      encryptionPublicKey:
      json['encryptionPublicKey'] as String,
      signingPublicKey:
      json['signingPublicKey'] as String,
    );
  }
}