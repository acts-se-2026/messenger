namespace Backend.Attachments;

public interface IS3Service
{
    string GeneratePresignedUploadUrl(string s3Key, string contentType, TimeSpan expiry);
    string GeneratePresignedDownloadUrl(string s3Key, TimeSpan expiry);
    Task DeleteObjectAsync(string s3Key);
    Task<bool> ObjectExistsAsync(string s3Key);
}