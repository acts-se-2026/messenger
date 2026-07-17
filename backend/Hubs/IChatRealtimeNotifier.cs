using Backend.Chats;

namespace Backend.Hubs;

public interface IChatRealtimeNotifier
{
    Task MessageCreatedAsync(
        IEnumerable<Guid> recipientIds,
        MessageDto message
    );

    Task ChatCreatedAsync(
        IEnumerable<Guid> recipientIds,
        ChatDto chat
    );

    Task UserAddedAsync(
        IEnumerable<Guid> recipientIds,
        Guid chatId,
        UserDto user
    );

    Task UserRemovedAsync(
        IEnumerable<Guid> recipientIds,
        Guid chatId,
        Guid userId
    );

    Task ChatDeletedAsync(
        IEnumerable<Guid> recipientIds,
        Guid chatId
    );

    public Task MessageEditedAsync(IEnumerable<Guid> recipientIds, Guid chatId, Guid messageId);
    public Task MessageDeletedAsync(IEnumerable<Guid> recipientIds, Guid chatId, Guid messageId);
}