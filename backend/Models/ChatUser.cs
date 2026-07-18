using System.ComponentModel.DataAnnotations;
using System.ComponentModel.DataAnnotations.Schema;

namespace Backend.Models;

public class ChatUser
{
    public Guid ChatId { get; set; }

    [ForeignKey(nameof(ChatId))] public Chat Chat { get; set; } = null!;

    public Guid UserId { get; set; }

    [ForeignKey(nameof(UserId))] public User User { get; set; } = null!;

    public DateTime JoinedAt { get; set; } = DateTime.UtcNow;

    public long JoinedAtSeq { get; set; }

    public long? HistorySharedFromSeq { get; set; }
}