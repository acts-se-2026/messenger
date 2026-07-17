namespace Backend.Models;
public class Attachment
{
    public Guid Id { get; set; }
    public required string S3Key { get; set; }
    public required string FileName { get; set; }
    public required string ContentType { get; set; }
    public long SizeBytes { get; set; }
    public Guid UploaderId { get; set; }
    public User? Uploader { get; set; } 
    public Guid? MessageId { get; set; }
    public Message? Message { get; set; }
    public AttachmentStatus Status { get; set; } = AttachmentStatus.Pending;
    public DateTime CreatedAt { get; set; } = DateTime.UtcNow;
}
public enum AttachmentStatus
{
    Pending,
    Uploaded,
    Failed
}