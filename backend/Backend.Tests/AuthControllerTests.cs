using System.Net;
using System.Net.Http.Json;
using Xunit;

namespace Backend.Tests;

public class AuthControllerTests : IClassFixture<CustomWebApplicationFactory>
{
    private readonly HttpClient _client;

    public AuthControllerTests(CustomWebApplicationFactory factory)
    {
        _client = factory.CreateClient();
    }

    [Fact]
    public async Task Register_ReturnsOk_WhenValid()
    {
        var response = await _client.PostAsJsonAsync("/api/auth/register", new
        {
            username = "testuser1",
            email = "testuser1@example.com",
            password = "supersecret123"
        });

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
    }

    [Fact]
    public async Task Register_ReturnsConflict_WhenEmailAlreadyExists()
    {
        var payload = new
        {
            username = "duplicate",
            email = "duplicate@example.com",
            password = "supersecret123"
        };

        await _client.PostAsJsonAsync("/api/auth/register", payload);
        var second = await _client.PostAsJsonAsync("/api/auth/register", payload);

        Assert.Equal(HttpStatusCode.Conflict, second.StatusCode);
    }

    [Fact]
    public async Task Register_ReturnsBadRequest_WhenPasswordTooShort()
    {
        var response = await _client.PostAsJsonAsync("/api/auth/register", new
        {
            username = "shortpass",
            email = "shortpass@example.com",
            password = "123"
        });

        Assert.Equal(HttpStatusCode.BadRequest, response.StatusCode);
    }

    [Fact]
    public async Task Login_ReturnsToken_WhenCredentialsValid()
    {
        await _client.PostAsJsonAsync("/api/auth/register", new
        {
            username = "loginuser",
            email = "loginuser@example.com",
            password = "supersecret123"
        });

        var response = await _client.PostAsJsonAsync("/api/auth/login", new
        {
            email = "loginuser@example.com",
            password = "supersecret123"
        });

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
    }

    [Fact]
    public async Task Login_ReturnsUnauthorized_WhenPasswordWrong()
    {
        await _client.PostAsJsonAsync("/api/auth/register", new
        {
            username = "wrongpassuser",
            email = "wrongpassuser@example.com",
            password = "supersecret123"
        });

        var response = await _client.PostAsJsonAsync("/api/auth/login", new
        {
            email = "wrongpassuser@example.com",
            password = "wrongpassword"
        });

        Assert.Equal(HttpStatusCode.Unauthorized, response.StatusCode);
    }

    [Fact]
    public async Task DeleteAccount_ReturnsUnauthorized_WhenNoToken()
    {
        var response = await _client.DeleteAsync("/api/auth/delete-account");

        Assert.Equal(HttpStatusCode.Unauthorized, response.StatusCode);
    }

    [Fact]
    public async Task DeleteAccount_ReturnsNoContent_WhenTokenValid()
    {
        var registerResponse = await _client.PostAsJsonAsync("/api/auth/register", new
        {
            username = "deleteuser",
            email = "deleteuser@example.com",
            password = "supersecret123"
        });

        var registerBody = await registerResponse.Content.ReadFromJsonAsync<AuthResponseDto>();

        _client.DefaultRequestHeaders.Authorization =
            new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", registerBody!.Token);

        var deleteResponse = await _client.DeleteAsync("/api/auth/delete-account");

        Assert.Equal(HttpStatusCode.NoContent, deleteResponse.StatusCode);
    }

    private record AuthResponseDto(Guid UserId, string Username, string Email, string Token, DateTime ExpiresAt);
}