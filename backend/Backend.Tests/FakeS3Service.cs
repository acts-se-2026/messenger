using Backend.Attachments;

namespace Backend.Tests;

public class FakeS3Service : IS3Service
{
    public HashSet<string> UploadedKeys { get; } = new();

    public string GeneratePresignedUploadUrl(string s3Key, string contentType, TimeSpan expiry)
        => $"https://fake-s3.test/{s3Key}?upload=true";

    public string GeneratePresignedDownloadUrl(string s3Key, TimeSpan expiry)
        => $"https://fake-s3.test/{s3Key}?download=true";

    public Task DeleteObjectAsync(string s3Key)
    {
        UploadedKeys.Remove(s3Key);
        return Task.CompletedTask;
    }

    public Task<bool> ObjectExistsAsync(string s3Key)
        => Task.FromResult(UploadedKeys.Contains(s3Key));

    // Test helper: simulate a successful client -> S3 PUT, since tests never do a real upload
    public void SimulateUploadSucceeded(string s3Key) => UploadedKeys.Add(s3Key);
}