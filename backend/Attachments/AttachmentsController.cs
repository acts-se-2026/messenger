using Backend.Data;
using Backend.Models;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using System.Security.Claims;
namespace Backend.Attachments;


[ApiController]
[Route("api/[controller]")]
[Authorize]
public class AttachmentsController : ControllerBase
{
    private readonly AppDbContext _db;
    private readonly IS3Service _s3;
    private readonly long _maxFileSizeBytes;

    public AttachmentsController(AppDbContext db, IS3Service s3, IConfiguration config)
    {
        _db = db;
        _s3 = s3;
        _maxFileSizeBytes = config.GetValue<long>("Attachments:MaxFileSizeBytes", 52_428_800);
    }

    private Guid CurrentUserId =>
        Guid.Parse(User.FindFirstValue(ClaimTypes.NameIdentifier)!);

    // Step 1: client asks for a place to upload
    [HttpPost("upload-url")]
    public async Task<ActionResult<InitiateUploadResponse>> InitiateUpload(InitiateUploadRequest request)
    {
        if (request.SizeBytes <= 0 || request.SizeBytes > _maxFileSizeBytes)
            return BadRequest($"File size must be between 1 and {_maxFileSizeBytes} bytes.");

        if (string.IsNullOrWhiteSpace(request.FileName) || string.IsNullOrWhiteSpace(request.ContentType))
            return BadRequest("FileName and ContentType are required.");

        var attachmentId = Guid.NewGuid();

        var attachment = new Attachment
        {
            Id = attachmentId,
            FileName = request.FileName,
            ContentType = request.ContentType,
            SizeBytes = request.SizeBytes,
            UploaderId = CurrentUserId,
            Status = AttachmentStatus.Pending,
            S3Key = $"attachments/{CurrentUserId}/{attachmentId}/{request.FileName}"
        };

        _db.Attachments.Add(attachment);
        await _db.SaveChangesAsync();

        var expiry = TimeSpan.FromMinutes(10);
        var uploadUrl = _s3.GeneratePresignedUploadUrl(attachment.S3Key, request.ContentType, expiry);

        return Ok(new InitiateUploadResponse(attachment.Id, uploadUrl, DateTime.UtcNow.Add(expiry)));
    }

    // Step 2: client confirms upload succeeded (after PUT to S3 returns 200)
    [HttpPost("{id}/confirm")]
    public async Task<IActionResult> ConfirmUpload(Guid id)
    {
        var attachment = await _db.Attachments.FindAsync(id);
        if (attachment is null || attachment.UploaderId != CurrentUserId)
            return NotFound();

        if (!await _s3.ObjectExistsAsync(attachment.S3Key))
            return BadRequest("File was not found in storage. Upload may have failed.");

        attachment.Status = AttachmentStatus.Uploaded;
        await _db.SaveChangesAsync();

        return NoContent();
    }

    // Step 3: attach to a message once it's sent (called from your Chats/message-send flow,
    // or exposed here if attachments can be linked after the fact)
    [HttpPost("{id}/link/{messageId}")]
    public async Task<IActionResult> LinkToMessage(Guid id, Guid messageId)
    {
        var attachment = await _db.Attachments.FindAsync(id);
        if (attachment is null || attachment.UploaderId != CurrentUserId)
            return NotFound();
        if (attachment.Status != AttachmentStatus.Uploaded)
            return BadRequest("Attachment upload not confirmed.");

        attachment.MessageId = messageId;
        await _db.SaveChangesAsync();
        return NoContent();
    }

    // Retrieve: metadata + a fresh presigned download URL
    [HttpGet("{id}")]
    public async Task<ActionResult<AttachmentResponse>> GetAttachment(Guid id)
    {
        var attachment = await _db.Attachments.FindAsync(id);
        if (attachment is null || attachment.Status != AttachmentStatus.Uploaded)
            return NotFound();

        var downloadUrl = _s3.GeneratePresignedDownloadUrl(attachment.S3Key, TimeSpan.FromMinutes(15));

        return Ok(new AttachmentResponse(
            attachment.Id, attachment.FileName, attachment.ContentType,
            attachment.SizeBytes, downloadUrl, attachment.CreatedAt));
    }

    [HttpDelete("{id}")]
    public async Task<IActionResult> DeleteAttachment(Guid id)
    {
        var attachment = await _db.Attachments.FindAsync(id);
        if (attachment is null || attachment.UploaderId != CurrentUserId)
            return NotFound();

        await _s3.DeleteObjectAsync(attachment.S3Key);
        _db.Attachments.Remove(attachment);
        await _db.SaveChangesAsync();

        return NoContent();
    }
}