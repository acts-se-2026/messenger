using System.Security.Claims;
using Backend.Chats;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.SignalR;

namespace Backend.Hubs;

[Authorize]
public class ChatHub : Hub<IChatClient>
{
    private readonly IChatMessageService _messageService;
    private readonly IChatRealtimeNotifier _notifier;

    public ChatHub(IChatMessageService messageService, IChatRealtimeNotifier notifier)
    {
        _messageService = messageService;
        _notifier = notifier;
    }
    public async Task<MessageDto> SendMessage(SendMessageRequest request)
    {
        Guid senderId = GetAuthenticatedUserId();

        try
        {
            SendMessageResult result =
                await _messageService.SendMessageAsync(
                    senderId,
                    request,
                    Context.ConnectionAborted
                );

            await _notifier.MessageCreatedAsync(
                result.RecipientIds,
                result.Message
            );

            return result.Message;
        }
        catch (ArgumentException exception)
        {
            throw new HubException(exception.Message);
        }
        catch (ChatAccessException exception)
        {
            throw new HubException(exception.Message);
        }
    }

    private Guid GetAuthenticatedUserId()
    {
        string? value = Context.UserIdentifier ?? Context.User?.FindFirstValue(ClaimTypes.NameIdentifier);

        if (!Guid.TryParse(value, out Guid userId))
        {
            throw new HubException("The authenticated user identifier is missing.");
        }

        return userId;
    }
}