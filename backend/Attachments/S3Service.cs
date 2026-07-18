using Amazon.S3;
using Amazon.S3.Model;
using Microsoft.Extensions.DependencyInjection;
namespace Backend.Attachments;
public class S3Service : IS3Service
{
    private readonly IAmazonS3 _s3;
    private readonly IAmazonS3 _presignS3;
    private readonly string _bucket;
    private readonly bool _useHttp;
    public S3Service(IAmazonS3 s3, [FromKeyedServices("presign")] IAmazonS3 presignS3, IConfiguration config)
    {
        _s3 = s3;
        _presignS3 = presignS3;
        _bucket = config["AWS:BucketName"]
                  ?? throw new InvalidOperationException("AWS:BucketName not configured");
        _useHttp = config.GetValue<bool>("USE_LOCAL_STORAGE");
    }
    public string GeneratePresignedUploadUrl(string s3Key, string contentType, TimeSpan expiry)
    {
        var request = new GetPreSignedUrlRequest
        {
            BucketName = _bucket,
            Key = s3Key,
            Verb = HttpVerb.PUT,
            Expires = DateTime.UtcNow.Add(expiry),
            ContentType = contentType,
            Protocol = _useHttp ? Protocol.HTTP : Protocol.HTTPS
        };
        return _presignS3.GetPreSignedURL(request);
    }
    public string GeneratePresignedDownloadUrl(string s3Key, TimeSpan expiry)
    {
        var request = new GetPreSignedUrlRequest
        {
            BucketName = _bucket,
            Key = s3Key,
            Verb = HttpVerb.GET,
            Expires = DateTime.UtcNow.Add(expiry),
            Protocol = _useHttp ? Protocol.HTTP : Protocol.HTTPS
        };
        return _presignS3.GetPreSignedURL(request);
    }
    public async Task DeleteObjectAsync(string s3Key)
    {
        await _s3.DeleteObjectAsync(_bucket, s3Key);
    }
    public async Task<bool> ObjectExistsAsync(string s3Key)
    {
        try
        {
            await _s3.GetObjectMetadataAsync(_bucket, s3Key);
            return true;
        }
        catch (AmazonS3Exception ex) when (ex.StatusCode == System.Net.HttpStatusCode.NotFound)
        {
            return false;
        }
    }
}