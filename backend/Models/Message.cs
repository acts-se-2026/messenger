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
 
    // Is per chat, used for syncing up
    public long Seq { get; set; }
 
    [Required]
    [MaxLength(4000)]
    public string Content { get; set; } = string.Empty;
 
    public DateTime CreatedAt { get; set; } = DateTime.UtcNow;
}
