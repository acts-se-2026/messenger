namespace Backend.Chats;

public record UserDto(Guid Id, string Username);

public record MessageDto(
    Guid MessageId,
    Guid ChatId,
    Guid SenderId,
    long Seq,
    string Content
);

public record ChatDto(
    Guid Id,
    List<UserDto> Chatters,
    MessageDto? LastMessage
);

public record CreateChatRequest(List<Guid> UserIds);

public record AddUserRequest(Guid UserId);