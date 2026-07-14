namespace Backend.Auth;

public record RegisterRequest(string Username, string Email, string Password);
public record LoginRequest(string Email, string Password);
public record AuthResponse(Guid UserId, string Username, string Email, string Token, DateTime ExpiresAt);