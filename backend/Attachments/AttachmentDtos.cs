namespace Backend.Attachments;

public record InitiateUploadRequest(string FileName, string ContentType, long SizeBytes);

public record InitiateUploadResponse(Guid AttachmentId, string UploadUrl, DateTime ExpiresAt);

public record AttachmentResponse(
    Guid Id, string FileName, string ContentType, long SizeBytes,
    string DownloadUrl, DateTime CreatedAt);