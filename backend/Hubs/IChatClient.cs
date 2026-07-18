using Backend.Chats;

namespace Backend.Hubs;

public interface IChatClient
{
    Task MessageCreated(MessageDto message);

    Task ChatCreated(ChatDto chat);

    Task UserAdded(
        Guid chatId,
        UserDto user
    );

    Task UserRemoved(
        Guid chatId,
        Guid userId
    );

    Task ChatDeleted(
        Guid chatId
    );

    Task MessageEdited(Guid chatId, Guid messageId);

    Task MessageDeleted(Guid chatId, Guid messageId);
}