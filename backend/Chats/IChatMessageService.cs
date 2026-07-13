namespace Backend.Chats;

public interface IChatMessageService
{
    Task<SendMessageResult> SendMessageAsync(
        Guid senderId,
        SendMessageRequest request, 
        CancellationToken token);
}