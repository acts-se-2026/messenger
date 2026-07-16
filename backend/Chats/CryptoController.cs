using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using Backend.Models;
using Backend.Data;
using Backend.Hubs;

namespace Backend.Chats;

[ApiController]
[Route("api/crypto")]
[Authorize]
public class CryptoController : ControllerBase
{
    private readonly AppDbContext _db;

    public CryptoController(AppDbContext db)
    {
        _db = db;
    }

    [HttpPost("me")]
    public async Task<ActionResult<CryptoProfileDto>> RegisterMine(
        RegisterCryptoProfileRequest request,
        CancellationToken cancellationToken)
    {
        Guid userId = GetUserId();

        if (request.KeyVersion != 1)
        {
            return BadRequest("Only key version 1 is supported.");
        }

        if (!IsExactBase64Length(
                request.EncryptionPublicKey, 32) ||
            !IsExactBase64Length(
                request.SigningPublicKey, 32))
        {
            return BadRequest(
                "Public keys must contain exactly 32 bytes."
            );
        }

        if (request.EncryptedBackupJson.Length > 50_000)
        {
            return BadRequest("Key backup is too large.");
        }

        bool exists = await _db.UserCryptoProfiles
            .AnyAsync(
                profile => profile.UserId == userId,
                cancellationToken
            );

        if (exists)
        {
            return Conflict(
                "A cryptographic profile already exists."
            );
        }

        var profile = new UserCryptoProfile
        {
            UserId = userId,
            KeyVersion = request.KeyVersion,
            EncryptionPublicKey =
                request.EncryptionPublicKey,
            SigningPublicKey =
                request.SigningPublicKey,
            EncryptedBackupJson =
                request.EncryptedBackupJson
        };

        _db.UserCryptoProfiles.Add(profile);
        await _db.SaveChangesAsync(cancellationToken);

        return Ok(ToDto(profile));
    }

    [HttpGet("me")]
    public async Task<ActionResult<CryptoProfileDto>> GetMine(
        CancellationToken cancellationToken)
    {
        Guid userId = GetUserId();

        var profile = await _db.UserCryptoProfiles
            .AsNoTracking()
            .SingleOrDefaultAsync(
                item => item.UserId == userId,
                cancellationToken
            );

        return profile is null
            ? NotFound()
            : Ok(ToDto(profile));
    }

    [HttpGet("me/backup")]
    public async Task<
        ActionResult<CryptoProfileWithBackupDto>
    > GetMyBackup(CancellationToken cancellationToken)
    {
        Guid userId = GetUserId();

        var profile = await _db.UserCryptoProfiles
            .AsNoTracking()
            .SingleOrDefaultAsync(
                item => item.UserId == userId,
                cancellationToken
            );

        if (profile is null)
        {
            return NotFound();
        }

        return Ok(new CryptoProfileWithBackupDto(
            profile.UserId,
            profile.KeyVersion,
            profile.EncryptionPublicKey,
            profile.SigningPublicKey,
            profile.EncryptedBackupJson
        ));
    }

    [HttpPut("me/backup")]
    public async Task<IActionResult> UpdateMyBackup(
        UpdateCryptoBackupRequest request,
        CancellationToken cancellationToken)
    {
        Guid userId = GetUserId();

        if (request.EncryptedBackupJson.Length > 50_000)
        {
            return BadRequest("Key backup is too large.");
        }

        var profile = await _db.UserCryptoProfiles
            .SingleOrDefaultAsync(
                item => item.UserId == userId,
                cancellationToken
            );

        if (profile is null)
        {
            return NotFound();
        }

        profile.EncryptedBackupJson =
            request.EncryptedBackupJson;

        profile.UpdatedAt = DateTime.UtcNow;

        await _db.SaveChangesAsync(cancellationToken);

        return NoContent();
    }

    [HttpGet("users/{userId:guid}")]
    public async Task<ActionResult<CryptoProfileDto>>
        GetUserProfile(
            Guid userId,
            CancellationToken cancellationToken)
    {
        var profile = await _db.UserCryptoProfiles
            .AsNoTracking()
            .SingleOrDefaultAsync(
                item => item.UserId == userId,
                cancellationToken
            );

        return profile is null
            ? NotFound()
            : Ok(ToDto(profile));
    }

    [HttpGet("/api/chats/{chatId:guid}/crypto-snapshot")]
    public async Task<ActionResult<ChatCryptoSnapshotDto>>
        GetChatSnapshot(
            Guid chatId,
            CancellationToken cancellationToken)
    {
        Guid userId = GetUserId();

        var chat = await _db.Chats
            .AsNoTracking()
            .Include(item => item.ChatUsers)
            .SingleOrDefaultAsync(
                item => item.Id == chatId,
                cancellationToken
            );

        if (chat is null)
        {
            return NotFound();
        }

        if (!chat.ChatUsers.Any(item =>
                item.UserId == userId))
        {
            return Forbid();
        }

        var memberIds = chat.ChatUsers
            .Select(item => item.UserId)
            .ToList();

        var profiles = await _db.UserCryptoProfiles
            .AsNoTracking()
            .Where(profile =>
                memberIds.Contains(profile.UserId))
            .Select(profile => new CryptoProfileDto(
                profile.UserId,
                profile.KeyVersion,
                profile.EncryptionPublicKey,
                profile.SigningPublicKey
            ))
            .ToListAsync(cancellationToken);

        if (profiles.Count != memberIds.Count)
        {
            return Conflict(
                "One or more chat members have no crypto profile."
            );
        }

        return Ok(new ChatCryptoSnapshotDto(
            chat.Id,
            chat.MembershipVersion,
            profiles
        ));
    }

    private Guid GetUserId()
    {
        string? raw = User.FindFirstValue(
            ClaimTypes.NameIdentifier
        );

        return Guid.TryParse(raw, out Guid userId)
            ? userId
            : throw new InvalidOperationException(
                "Invalid authenticated user ID."
            );
    }

    private static CryptoProfileDto ToDto(
        UserCryptoProfile profile)
    {
        return new CryptoProfileDto(
            profile.UserId,
            profile.KeyVersion,
            profile.EncryptionPublicKey,
            profile.SigningPublicKey
        );
    }

    private static bool IsExactBase64Length(
        string value,
        int length)
    {
        try
        {
            return Convert.FromBase64String(value).Length
                == length;
        }
        catch (FormatException)
        {
            return false;
        }
    }
}