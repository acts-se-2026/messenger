using System.Net.Http.Json;

namespace Backend.Tests;

public static class TestAuthHelper
{
    public record AuthResponseDto(Guid UserId, string Username, string Email, string Token, DateTime ExpiresAt);

    public static async Task<AuthResponseDto> RegisterAndLoginAsync(HttpClient client, string suffix)
    {
        var response = await client.PostAsJsonAsync("/api/auth/register", new
        {
            username = $"user_{suffix}",
            email = $"user_{suffix}@example.com",
            password = "supersecret123"
        });

        var body = await response.Content.ReadFromJsonAsync<AuthResponseDto>();
        return body!;
    }

    public static void Authorize(HttpClient client, string token)
    {
        client.DefaultRequestHeaders.Authorization =
            new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", token);
    }
}