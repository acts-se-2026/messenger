using System.Net;
using System.Net.Http.Json;
using Xunit;

namespace Backend.Tests;

public class ChatsControllerTests : IClassFixture<CustomWebApplicationFactory>
{
    private readonly HttpClient _client;

    public ChatsControllerTests(CustomWebApplicationFactory factory)
    {
        _client = factory.CreateClient();
    }

    private async Task<(Guid UserId, string Token)> CreateUserAsync(string suffix)
    {
        var auth = await TestAuthHelper.RegisterAndLoginAsync(_client, suffix);
        return (auth.UserId, auth.Token);
    }

    [Fact]
    public async Task CreateChat_ReturnsCreated_WithMembers()
    {
        var (userId, token) = await CreateUserAsync("chatcreator1");
        var (otherId, _) = await CreateUserAsync("chatmember1");
        TestAuthHelper.Authorize(_client, token);

        var response = await _client.PostAsJsonAsync("/api/chats", new { UserIds = new[] { otherId } });

        Assert.Equal(HttpStatusCode.Created, response.StatusCode);
    }

    [Fact]
    public async Task CreateChat_ReturnsBadRequest_WhenUserIdDoesNotExist()
    {
        var (_, token) = await CreateUserAsync("chatcreator2");
        TestAuthHelper.Authorize(_client, token);

        var response = await _client.PostAsJsonAsync("/api/chats", new { UserIds = new[] { Guid.NewGuid() } });

        Assert.Equal(HttpStatusCode.BadRequest, response.StatusCode);
    }

    [Fact]
    public async Task GetChats_ReturnsChat_AfterCreation()
    {
        var (_, token) = await CreateUserAsync("chatlist1");
        var (otherId, _) = await CreateUserAsync("chatlistmember1");
        TestAuthHelper.Authorize(_client, token);

        await _client.PostAsJsonAsync("/api/chats", new { UserIds = new[] { otherId } });
        var response = await _client.GetAsync("/api/chats");

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        var chats = await response.Content.ReadFromJsonAsync<List<object>>();
        Assert.NotEmpty(chats!);
    }

    [Fact]
    public async Task GetMessages_ReturnsNotFound_WhenNotAMember()
    {
        var (_, outsiderToken) = await CreateUserAsync("outsider1");
        TestAuthHelper.Authorize(_client, outsiderToken);

        var response = await _client.GetAsync($"/api/chats/{Guid.NewGuid()}/messages");

        Assert.Equal(HttpStatusCode.NotFound, response.StatusCode);
    }

    [Fact]
    public async Task AddUser_ReturnsConflict_WhenAlreadyMember()
    {
        var (userId, token) = await CreateUserAsync("addowner1");
        var (memberId, _) = await CreateUserAsync("addmember1");
        TestAuthHelper.Authorize(_client, token);

        var createResponse = await _client.PostAsJsonAsync("/api/chats", new { UserIds = new[] { memberId } });
        var chat = await createResponse.Content.ReadFromJsonAsync<ChatDtoForTest>();

        var response = await _client.PostAsJsonAsync($"/api/chats/{chat!.Id}/users", new { UserId = memberId });

        Assert.Equal(HttpStatusCode.Conflict, response.StatusCode);
    }

    [Fact]
    public async Task DeleteChat_ReturnsNoContent_WhenMember()
    {
        var (_, token) = await CreateUserAsync("deleteowner1");
        var (memberId, _) = await CreateUserAsync("deletemember1");
        TestAuthHelper.Authorize(_client, token);

        var createResponse = await _client.PostAsJsonAsync("/api/chats", new { UserIds = new[] { memberId } });
        var chat = await createResponse.Content.ReadFromJsonAsync<ChatDtoForTest>();

        var response = await _client.DeleteAsync($"/api/chats/{chat!.Id}");

        Assert.Equal(HttpStatusCode.NoContent, response.StatusCode);
    }

    private record ChatDtoForTest(Guid Id, object Members, object? LastMessage);
}