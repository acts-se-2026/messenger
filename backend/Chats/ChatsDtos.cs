namespace Backend.Chats;

public record UserDto(Guid Id, string Username);

public record MessageDto(
    Guid MessageId,
    Guid ChatId,
    Guid SenderId,
    long Seq,
    string Content,
    DateTime CreatedAt
);

public record ChatDto(
    Guid Id,
    List<UserDto> Chatters,
    MessageDto? LastMessage
);

public record CreateChatRequest(List<string> UserNames);

public record AddUserRequest(string Username);

public record SendMessageRequest(
    Guid ChatId,
    string Content
);

public record SendMessageResult(
    MessageDto Message,
    IReadOnlyList<Guid> RecipientIds
);