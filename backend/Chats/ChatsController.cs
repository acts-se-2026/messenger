using System.Security.Claims;
using Backend.Data;
using Backend.Hubs;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using Backend.Models;

namespace Backend.Chats;

public enum HistoryShareMode
{
    None = 0,
    Last50 = 1,
    AllAvailable = 2
}

public record AddUserRequest(
    Guid UserId,
    HistoryShareMode HistoryShareMode
);

[ApiController]
[Route("api/chats")]
[Authorize]
public class ChatsController : ControllerBase
{
    private readonly AppDbContext _db;
    private readonly IChatRealtimeNotifier _notifier;

    public ChatsController(AppDbContext db, IChatRealtimeNotifier notifier)
    {
        _db = db;
        _notifier = notifier;
    }

    private Guid GetUserId()
    {
        var claim = User.FindFirst(ClaimTypes.NameIdentifier)
            ?? throw new InvalidOperationException("No NameIdentifier claim on token.");
        return Guid.Parse(claim.Value);
    }

    // GET /api/chats
    [HttpGet]
    public async Task<ActionResult<List<ChatDto>>> GetChats()
    {
        var userId = GetUserId();

        var chatIds = await _db.ChatUsers
            .Where(cu => cu.UserId == userId)
            .Select(cu => cu.ChatId)
            .ToListAsync();

        var chats = await _db.Chats
            .Where(c => chatIds.Contains(c.Id))
            .Include(c => c.ChatUsers)
                .ThenInclude(cu => cu.User)
            .Include(c => c.Messages)
            .ToListAsync();

        var result = chats.Select(c =>
        {
            var lastMessage = c.Messages
                .OrderByDescending(m => m.Seq)
                .FirstOrDefault();

            return new ChatDto(
                c.Id,
                c.ChatUsers.Select(cu => new UserDto(cu.User.Id, cu.User.Username)).ToList(),
                lastMessage is null
                    ? null
                    : new MessageDto(lastMessage.MessageId, lastMessage.ChatId, lastMessage.SenderId, lastMessage.Seq, lastMessage.Content, lastMessage.CreatedAt)
            );
        }).ToList();

        return Ok(result);
    }

    // POST /api/chats
    [HttpPost]
    public async Task<ActionResult<ChatDto>> CreateChat(CreateChatRequest request)
    {
        var userId = GetUserId();

        // Always include the creator, even if the client forgot to
        var memberIds = request.UserIds.Append(userId).Distinct().ToList();

        var existingUsers = await _db.Users
            .Where(u => memberIds.Contains(u.Id))
            .ToListAsync();

        if (existingUsers.Count != memberIds.Count)
            return BadRequest("One or more userIds do not exist.");

        var chat = new Chat
        {
            Id = Guid.NewGuid(),
            CreationTime = DateTime.UtcNow
        };

        chat.ChatUsers = memberIds
            .Select(id => new ChatUser { UserId = id, Chat = chat, JoinedAtSeq = 0, HistorySharedFromSeq = 0 })
            .ToList();

        _db.Chats.Add(chat);
        await _db.SaveChangesAsync();

        var dto = new ChatDto(
            chat.Id,
            existingUsers.Select(u => new UserDto(u.Id, u.Username)).ToList(),
            null
        );

        await _notifier.ChatCreatedAsync(
            memberIds,
            dto
        );

        return Created($"/api/chats/{chat.Id}", dto);
    }

    // GET /api/chats/{id}/messages?after={seq}
    [HttpGet("{id:guid}/messages")]
    public async Task<ActionResult<List<MessageDto>>> GetMessages(Guid id, [FromQuery] long? after)
    {
        var userId = GetUserId();

        var isMember = await _db.ChatUsers
            .AnyAsync(cu => cu.ChatId == id && cu.UserId == userId);

        if (!isMember)
            return NotFound("Chat not found.");

        var query = _db.Messages.Where(m => m.ChatId == id);

        if (after.HasValue)
            query = query.Where(m => m.Seq > after.Value);

        var messages = await query
            .OrderBy(m => m.Seq)
            .Select(m => new MessageDto(m.MessageId, m.ChatId, m.SenderId, m.Seq, m.Content, m.CreatedAt))
            .ToListAsync();

        return Ok(messages);
    }

    // POST /api/chats/{id}/users
    [HttpPost("{id:guid}/users")]
    public async Task<ActionResult> AddUser(Guid id, AddUserRequest request)
    {
        var userId = GetUserId();

        var chat = await _db.Chats
            .Include(c => c.ChatUsers)
            .FirstOrDefaultAsync(c => c.Id == id);

        if (chat is null)
            return NotFound("Chat not found.");

        var requesterIsMember = chat.ChatUsers.Any(cu => cu.UserId == userId);
        if (!requesterIsMember)
            return NotFound("Chat not found.");

        var userExists = await _db.Users.AnyAsync(u => u.Id == request.UserId);
        if (!userExists)
            return BadRequest("userId does not exist.");

        var alreadyMember = chat.ChatUsers.Any(cu => cu.UserId == request.UserId);
        if (alreadyMember)
            return Conflict("User is already in this chat.");

        long? historyFrom =
            request.HistoryShareMode switch
            {
                HistoryShareMode.None => null,

                HistoryShareMode.Last50 =>
                    Math.Max(
                        1,
                        chat.NextMessageSeq - 50
                    ),

                HistoryShareMode.AllAvailable => 1,

                _ => throw new ArgumentOutOfRangeException()
            };

        chat.ChatUsers.Add(new ChatUser
        {
            ChatId = chat.Id,
            UserId = request.UserId,
            JoinedAt = DateTime.UtcNow,
            JoinedAtSeq = chat.NextMessageSeq,
            HistorySharedFromSeq = historyFrom
        });

        chat.MembershipVersion++;

        await _db.SaveChangesAsync();

        var user = await _db.Users.FirstOrDefaultAsync(user => user.Id == userId, CancellationToken.None);

        if (user is null)
        {
            return NotFound("User not found.");
        }

        var recipientIds = chat.ChatUsers
            .Select(chatUser => chatUser.UserId)
            .ToList();

        await _notifier.UserAddedAsync(
            recipientIds,
            id,
            user.ToDto()
        );

        return Created($"/api/chats/{id}/users/{request.UserId}", null);
    }

    // DELETE /api/chats/{id}/users/{userId}
    [HttpDelete("{id:guid}/users/{userId:guid}")]
    public async Task<ActionResult> RemoveUser(Guid id, Guid userId)
    {
        var requesterId = GetUserId();

        var requesterIsMember = await _db.ChatUsers
            .AnyAsync(cu => cu.ChatId == id && cu.UserId == requesterId);

        var chat = await _db.Chats
            .FirstOrDefaultAsync(c => c.Id == id);

        if (chat is null)
            return NotFound("Chat not found");

        if (!requesterIsMember)
            return NotFound("Chat not found.");

        var membership = await _db.ChatUsers
            .FirstOrDefaultAsync(cu => cu.ChatId == id && cu.UserId == userId);

        if (membership is null)
            return NotFound("Chat not found.");

        List<Guid> recipientIds = await _db.ChatUsers
            .Where(chatUser => chatUser.ChatId == id)
            .Select(chatUser => chatUser.UserId)
            .ToListAsync();

        _db.ChatUsers.Remove(membership);
        chat.MembershipVersion++;
        await _db.SaveChangesAsync();

        await _notifier.UserRemovedAsync(
            recipientIds,
            id,
            userId
        );

        return NoContent();
    }

    // DELETE /api/chats/{id}
    [HttpDelete("{id:guid}")]
    public async Task<ActionResult> DeleteChat(Guid id)
    {
        var userId = GetUserId();

        var chat = await _db.Chats
            .Include(c => c.ChatUsers)
            .FirstOrDefaultAsync(c => c.Id == id);

        if (chat is null)
            return NotFound("Chat not found.");

        var requesterIsMember = chat.ChatUsers.Any(cu => cu.UserId == userId);
        if (!requesterIsMember)
            return NotFound("Chat not found.");

        List<Guid> recipientIds = await _db.ChatUsers
            .Where(chatUser => chatUser.ChatId == id)
            .Select(chatUser => chatUser.UserId)
            .ToListAsync();

        _db.Chats.Remove(chat);
        await _db.SaveChangesAsync();

        await _notifier.ChatDeletedAsync(
            recipientIds,
            id
        );

        return NoContent();
    }
}