using Backend.Chats;
using Backend.Data;
using Backend.Models;
using Microsoft.AspNetCore.Http.HttpResults;
using Microsoft.EntityFrameworkCore;

namespace Backend.Chats;

public class ChatMessageService : IChatMessageService
{
    private const int MAXMESSAGELENGTH = 4000;
    private const int MAXRETRYAMOUNT = 3;

    private readonly AppDbContext _db;

    public ChatMessageService(AppDbContext db)
    {
        _db = db;
    }

    public async Task<SendMessageResult> SendMessageAsync(Guid senderId, SendMessageRequest request, CancellationToken token)
    {
        string content = request.Content?.Trim() ?? string.Empty;

        if (content.Length == 0)
        {
            throw new ArgumentException("Message cannot be empty", nameof(request));
        }

        if (content.Length > MAXMESSAGELENGTH)
        {
            throw new ArgumentException($"Message cannot be longer than {MAXMESSAGELENGTH} characters", nameof(request));
        }

        for (int attempt = 1; attempt <= MAXRETRYAMOUNT; attempt++)
        {
            await using var transaction = await _db.Database.BeginTransactionAsync(token);

            try
            {
                Chat? chat = await _db.Chats.SingleOrDefaultAsync(chat => 
                    chat.Id == request.ChatId &&
                    chat.ChatUsers.Any(cu => cu.UserId == senderId));

                if (chat is null)
                {
                    throw new ChatAccessException("Chat not found or access denied");
                }

                chat.NextMessageSeq++;

                var message = new Message
                {
                    MessageId = Guid.NewGuid(),
                    ChatId = request.ChatId,
                    SenderId = senderId,
                    Seq = chat.NextMessageSeq,
                    Content = content,
                    CreatedAt = DateTime.UtcNow
                };

                _db.Messages.Add(message);

                IReadOnlyList<Guid> recipientIds = 
                    await _db.ChatUsers
                        .Where(cu => cu.ChatId == request.ChatId)
                        .Select(cu => cu.UserId)
                        .ToListAsync(token);
                
                await _db.SaveChangesAsync(token);

                await transaction.CommitAsync(token);

                return new SendMessageResult(message.ToDto(), recipientIds);
            }
            catch (DbUpdateConcurrencyException)
                when (attempt < MAXRETRYAMOUNT)
            {
                await transaction.RollbackAsync(CancellationToken.None);

                _db.ChangeTracker.Clear();
            }
        }

        throw new InvalidOperationException(
            "The message could not be allocated a sequence number after several tries"
        );
    }
}