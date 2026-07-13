using Backend.Models;

namespace Backend.Chats;

public static class DtoMappings
{
    public static UserDto ToDto(this User user)
    {
        return new UserDto(
            user.Id,
            user.Username
        );
    }

    public static MessageDto ToDto(this Message message)
    {
        return new MessageDto(
            message.MessageId,
            message.ChatId,
            message.SenderId,
            message.Seq,
            message.Content,
            message.CreatedAt
        );
    }

    public static ChatDto ToDto(this Chat chat)
    {
        var chatters = chat.ChatUsers.Select(cu => cu.User.ToDto()).ToList();
        // safer than the usual count - 1
        var lastMessage = chat.Messages
            .OrderByDescending(message => message.Seq)
            .FirstOrDefault()
            ?.ToDto();
        return new ChatDto(
            chat.Id,
            chatters,
            lastMessage
        );
    }
}