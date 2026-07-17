using Backend.Chats;
using Microsoft.AspNetCore.SignalR;

namespace Backend.Hubs;

public sealed class SignalRChatRealtimeNotifier
    : IChatRealtimeNotifier
{
    private readonly IHubContext<ChatHub, IChatClient> _hub;

    public SignalRChatRealtimeNotifier(IHubContext<ChatHub, IChatClient> hub)
    {
        _hub = hub;
    }

    public Task MessageCreatedAsync(IEnumerable<Guid> recipientIds, MessageDto message)
    {
        return _hub.Clients
            .Users(ToSignalRUserIds(recipientIds))
            .MessageCreated(message);
    }

    public Task ChatCreatedAsync(IEnumerable<Guid> recipientIds, ChatDto chat)
    {
        return _hub.Clients
            .Users(ToSignalRUserIds(recipientIds))
            .ChatCreated(chat);
    }

    public Task UserAddedAsync(IEnumerable<Guid> recipientIds, Guid chatId, UserDto user)
    {
        return _hub.Clients
            .Users(ToSignalRUserIds(recipientIds))
            .UserAdded(chatId, user);
    }

    public Task UserRemovedAsync(IEnumerable<Guid> recipientIds, Guid chatId, Guid userId)
    {
        return _hub.Clients
            .Users(ToSignalRUserIds(recipientIds))
            .UserRemoved(chatId, userId);
    }

    public Task ChatDeletedAsync(IEnumerable<Guid> recipientIds, Guid chatId)
    {
        return _hub.Clients
            .Users(ToSignalRUserIds(recipientIds))
            .ChatDeleted(chatId);
    }

    public Task MessageEditedAsync(IEnumerable<Guid> recipientIds, Guid chatId, Guid messageId)
    {
        return _hub.Clients
            .Users(ToSignalRUserIds(recipientIds))
            .MessageEdited(chatId, messageId);
    }
    public Task MessageDeletedAsync(IEnumerable<Guid> recipientIds, Guid chatId, Guid messageId)
    {
        return _hub.Clients
            .Users(ToSignalRUserIds(recipientIds))
            .MessageDeleted(chatId, messageId);
    }

    private static IReadOnlyList<string> ToSignalRUserIds(IEnumerable<Guid> userIds)
    {
        return userIds
            .Distinct()
            .Select(userId => userId.ToString("D"))
            .ToArray();
    }
}