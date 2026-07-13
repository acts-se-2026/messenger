using System.ComponentModel.DataAnnotations;
using System.ComponentModel.DataAnnotations.Schema;

namespace Backend.Models;

public class Chat
{
    [Key]
    public Guid Id { get; set; }
 
    public DateTime CreationTime { get; set; } = DateTime.UtcNow;
    [ConcurrencyCheck]
    public long NextMessageSeq { get; set; }
    public List<ChatUser> ChatUsers { get; set; } = new();
    public List<Message> Messages { get; set; } = new();
}
