using System.ComponentModel.DataAnnotations;
using System.ComponentModel.DataAnnotations.Schema;

namespace Backend.Models;

public class Chat
{
    public Guid Id { get; set; }

    public DateTime CreationTime { get; set; } = DateTime.UtcNow;

    public long NextMessageSeq { get; set; } = 0;

    public long MembershipVersion { get; set; } = 1;

    public List<ChatUser> ChatUsers { get; set; } = [];

    public List<Message> Messages { get; set; } = [];
}