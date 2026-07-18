using System.ComponentModel.DataAnnotations;
using System.ComponentModel.DataAnnotations.Schema;

namespace Backend.Models;

public enum MessageEnvelopeType
{
    OriginalDelivery = 1,
    HistoryShare = 2
}

public class MessageKeyEnvelope
{
    public Guid MessageId { get; set; }

    [ForeignKey(nameof(MessageId))]
    public Message Message { get; set; } = null!;

    public Guid RecipientUserId { get; set; }

    [ForeignKey(nameof(RecipientUserId))]
    public User RecipientUser { get; set; } = null!;

    public int RecipientKeyVersion { get; set; }

    // Normally the original sender.
    // For history sharing, the member who granted history.
    public Guid CreatedByUserId { get; set; }

    public int CreatorKeyVersion { get; set; }

    public MessageEnvelopeType EnvelopeType { get; set; }

    [Required]
    [MaxLength(64)]
    public string WrappingEphemeralPublicKey { get; set; } = string.Empty;

    [Required]
    [MaxLength(32)]
    public string WrappedKeyNonce { get; set; } = string.Empty;

    [Required]
    [MaxLength(64)]
    public string WrappedKeyCiphertext { get; set; } = string.Empty;

    [Required]
    [MaxLength(32)]
    public string WrappedKeyMac { get; set; } = string.Empty;

    [Required]
    [MaxLength(128)]
    public string EnvelopeSignature { get; set; } = string.Empty;

    public DateTime CreatedAt { get; set; } = DateTime.UtcNow;
}