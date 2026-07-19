using System.ComponentModel.DataAnnotations;
using System.ComponentModel.DataAnnotations.Schema;

namespace Backend.Models;

public class Message
{
    [Key]
    public Guid MessageId { get; set; }

    public Guid ChatId { get; set; }

    [ForeignKey(nameof(ChatId))]
    public Chat Chat { get; set; } = null!;

    public Guid SenderId { get; set; }

    [ForeignKey(nameof(SenderId))]
    public User Sender { get; set; } = null!;

    public int SenderKeyVersion { get; set; }

    public long Seq { get; set; } = 1;

    public int ProtocolVersion { get; set; } = 1;

    public long MembershipVersion { get; set; }

    [Required]
    [MaxLength(32)]
    public string PayloadNonce { get; set; } = string.Empty;

    [Required]
    public string PayloadCiphertext { get; set; } = string.Empty;

    [Required]
    [MaxLength(32)]
    public string PayloadMac { get; set; } = string.Empty;

    [Required]
    [MaxLength(128)]
    public string Signature { get; set; } = string.Empty;

    public DateTime CreatedAt { get; set; } = DateTime.UtcNow;

    public List<MessageKeyEnvelope> Envelopes { get; set; } = [];
    public string? Content { get; set; }
    public bool IsEdited { get; set; } = false;
    public DateTime? EditedAt { get; set; }
    public bool IsDeleted { get; set; } = false;
    public DateTime? DeletedAt { get; set; }
    public Guid? ReplyingTo { get; set; } = null;
}