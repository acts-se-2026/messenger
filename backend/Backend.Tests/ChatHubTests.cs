using System.Net.Http.Json;
using Microsoft.AspNetCore.SignalR;
using Microsoft.AspNetCore.SignalR.Client;
using Xunit;
namespace Backend.Tests;

public class ChatHubTests : IClassFixture<CustomWebApplicationFactory>
{
    private readonly CustomWebApplicationFactory _factory;
    private readonly HttpClient _httpClient;

    public ChatHubTests(CustomWebApplicationFactory factory)
    {
        _factory = factory;
        _httpClient = factory.CreateClient();
    }

    private async Task<HubConnection> ConnectAsync(string token)
    {
        var connection = new HubConnectionBuilder()
            .WithUrl("http://localhost/hubs/chat", options => // <-- confirm this path
            {
                options.HttpMessageHandlerFactory = _ => _factory.Server.CreateHandler();
                options.AccessTokenProvider = () => Task.FromResult<string?>(token);
            })
            .Build();

        await connection.StartAsync();
        return connection;
    }

    [Fact]
    public async Task SendMessage_ReturnsMessageDto_WhenSenderIsMember()
    {
        var senderAuth = await TestAuthHelper.RegisterAndLoginAsync(_httpClient, "hubsender1");
        var recipientAuth = await TestAuthHelper.RegisterAndLoginAsync(_httpClient, "hubrecipient1");

        TestAuthHelper.Authorize(_httpClient, senderAuth.Token);
        var createResponse = await _httpClient.PostAsJsonAsync("/api/chats", new { UserIds = new[] { recipientAuth.UserId } });
        var chat = await createResponse.Content.ReadFromJsonAsync<ChatIdOnly>();

        await using var connection = await ConnectAsync(senderAuth.Token);

        var result = await connection.InvokeAsync<object>("SendMessage", new
        {
            ChatId = chat!.Id,
            Content = "hello from test"
        });

        Assert.NotNull(result);
    }

    [Fact]
    public async Task SendMessage_ThrowsHubException_WhenContentEmpty()
    {
        var senderAuth = await TestAuthHelper.RegisterAndLoginAsync(_httpClient, "hubsender2");
        var recipientAuth = await TestAuthHelper.RegisterAndLoginAsync(_httpClient, "hubrecipient2");

        TestAuthHelper.Authorize(_httpClient, senderAuth.Token);
        var createResponse = await _httpClient.PostAsJsonAsync("/api/chats", new { UserIds = new[] { recipientAuth.UserId } });
        var chat = await createResponse.Content.ReadFromJsonAsync<ChatIdOnly>();

        await using var connection = await ConnectAsync(senderAuth.Token);

        await Assert.ThrowsAsync<HubException>(() =>
            connection.InvokeAsync<object>("SendMessage", new { ChatId = chat!.Id, Content = "" }));
    }

    private record ChatIdOnly(Guid Id);
}