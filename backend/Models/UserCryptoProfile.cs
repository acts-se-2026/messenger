using System.ComponentModel.DataAnnotations;
using System.ComponentModel.DataAnnotations.Schema;

namespace Backend.Models;

public class UserCryptoProfile
{
    [Key]
    [ForeignKey(nameof(User))]
    public Guid UserId { get; set; }

    public User User { get; set; } = null!;

    public int KeyVersion { get; set; } = 1;

    // X25519 public key.
    [Required]
    [MaxLength(64)]
    public string EncryptionPublicKey { get; set; } = string.Empty;

    // Ed25519 public key.
    [Required]
    [MaxLength(64)]
    public string SigningPublicKey { get; set; } = string.Empty;

    [Required]
    public string EncryptedBackupJson { get; set; } = string.Empty;

    public DateTime CreatedAt { get; set; } = DateTime.UtcNow;

    public DateTime UpdatedAt { get; set; } = DateTime.UtcNow;
}