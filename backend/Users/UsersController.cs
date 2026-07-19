using System.Security.Claims;
using Backend.Data;
using Backend.Hubs;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using Backend.Models;
using Backend.Chats;

namespace Backend.Users;

[ApiController]
[Route("api/users")]
// [Authorize]
public class UserController : ControllerBase
{
    private readonly AppDbContext _db;
    
    public UserController(AppDbContext db)
    {
        _db = db;
    }

    private Guid GetUserId()
    {
        var claim = User.FindFirst(ClaimTypes.NameIdentifier)
            ?? throw new InvalidOperationException("No NameIdentifier claim on token.");
        return Guid.Parse(claim.Value);
    }

    // GET /api/users
    [HttpGet]
    public async Task<ActionResult<List<UserDto>>> GetUsers()
    {
        var users = await _db.Users
            .Where(u => u.IsDeleted == false)
            .Select(user => new UserDto(
                user.Id,
                user.Username
            ))
            .ToListAsync();

        Console.WriteLine(users.Count);

        var result = users.Select(u =>
        {
            return new UserDto(
                u.Id,
                u.Username
            );
        }).ToList();

        return Ok(result);
    }
}