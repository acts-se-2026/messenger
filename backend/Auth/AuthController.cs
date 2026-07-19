using Backend.Data;
using Backend.Models;
using Microsoft.AspNetCore.Identity;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;

namespace Backend.Auth;

[ApiController]
[Route("api/[controller]")]
public class AuthController : ControllerBase
{
    private readonly AppDbContext _db;
    private readonly TokenService _tokenService;
    private readonly PasswordHasher<User> _passwordHasher = new();

    public AuthController(AppDbContext db, TokenService tokenService)
    {
        _db = db;
        _tokenService = tokenService;
    }

    [HttpPost("register")]
    public async Task<ActionResult<AuthResponse>> Register(RegisterRequest request)
    {
        var username = request.Username.Trim();
        var email = request.Email.Trim().ToLowerInvariant();
        if (string.IsNullOrWhiteSpace(username) ||
            string.IsNullOrWhiteSpace(email) ||
            string.IsNullOrWhiteSpace(request.Password))
        {
            return BadRequest("Username, email, and password are all required.");
        }

        if (request.Password.Length < 8)
            return BadRequest("Password must be at least 8 characters.");

        if (await _db.Users.AnyAsync(u => u.Email == email))
            return Conflict("An account with that email already exists.");

        if (await _db.Users.AnyAsync(u => u.Username == username))
            return Conflict("That username is already taken.");

        var user = new User { Username = username, Email = email };
        user.PasswordHash = _passwordHasher.HashPassword(user, request.Password);

        _db.Users.Add(user);
        await _db.SaveChangesAsync();

        var (token, expiresAt) = _tokenService.GenerateToken(user);
        return Ok(new AuthResponse(user.Id, user.Username, user.Email, token, expiresAt));
    }

    [HttpPost("login")]
    public async Task<ActionResult<AuthResponse>> Login(LoginRequest request)
    {
        var normalizedEmail = request.Email.Trim().ToLowerInvariant();
        var user = await _db.Users.SingleOrDefaultAsync(u => u.Email == normalizedEmail);

        if (user is null)
            return Unauthorized("Invalid email or password.");

        var result = _passwordHasher.VerifyHashedPassword(
            user,
            user.PasswordHash,
            request.Password);


        // var result = user.PasswordHash == request.Password;

        if (result == PasswordVerificationResult.Failed)
            return Unauthorized("Invalid email or password.");

        var (token, expiresAt) = _tokenService.GenerateToken(user);

        return Ok(new AuthResponse(
            user.Id,
            user.Username,
            user.Email,
            token,
            expiresAt));
    }

    [Authorize]
    [HttpDelete("delete-account")]
    public async Task<IActionResult> DeleteAccount(
        CancellationToken cancellationToken)
    {
        var userIdClaim = User.FindFirstValue(ClaimTypes.NameIdentifier);

        if (userIdClaim is null || !Guid.TryParse(userIdClaim, out var userId))
        {
            return Unauthorized();
        }

        await using var transaction = await _db.Database.BeginTransactionAsync(cancellationToken);

        var user = await _db.Users
            .SingleOrDefaultAsync(
                u => u.Id == userId,
                cancellationToken
            );

        if (user is null || user.IsDeleted)
        {
            return NotFound("Account not found.");
        }

        var memberships = await _db.ChatUsers
            .Where(cu => cu.UserId == userId)
            .ToListAsync(cancellationToken);

        var affectedChatIds = memberships
            .Select(cu => cu.ChatId)
            .Distinct()
            .ToList();

        _db.ChatUsers.RemoveRange(memberships);

        var recipientEnvelopes = await _db.MessageKeyEnvelopes
            .Where(e => e.RecipientUserId == userId)
            .ToListAsync(cancellationToken);

        _db.MessageKeyEnvelopes.RemoveRange(recipientEnvelopes);

        var cryptoProfile = await _db.UserCryptoProfiles
            .SingleOrDefaultAsync(
                profile => profile.UserId == userId,
                cancellationToken
            );

        if (cryptoProfile is not null)
        {
            cryptoProfile.EncryptedBackupJson = string.Empty;
            cryptoProfile.UpdatedAt = DateTime.UtcNow;
        }

        var deletedIdentifier = user.Id.ToString("N");

        user.Username = $"Deleted-{deletedIdentifier}";
        user.Email = $"deleted-{deletedIdentifier}@invalid.local";

        user.PasswordHash = _passwordHasher.HashPassword(
            user,
            Guid.NewGuid().ToString("N") +
            Guid.NewGuid().ToString("N")
        );

        user.IsDeleted = true;
        user.DeletedAt = DateTime.UtcNow;

        user.TokenVersion++;

        await _db.SaveChangesAsync(cancellationToken);

        var emptyChats = await _db.Chats
            .Where(chat =>
                affectedChatIds.Contains(chat.Id) &&
                !chat.ChatUsers.Any())
            .ToListAsync(cancellationToken);

        _db.Chats.RemoveRange(emptyChats);

        await _db.SaveChangesAsync(cancellationToken);
        await transaction.CommitAsync(cancellationToken);

        return NoContent();
    }
}