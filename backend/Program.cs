using System.Text;
using Backend.Auth;
using Backend.Data;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.EntityFrameworkCore;
using Microsoft.IdentityModel.Tokens;
using Backend.Chats;
using Backend.Hubs;
using Amazon.S3;
using Backend.Attachments;
using Amazon.Extensions.NETCore.Setup;


var builder = WebApplication.CreateBuilder(args);

builder.Services.AddDbContext<AppDbContext>(options =>
    options.UseNpgsql(builder.Configuration.GetConnectionString("DefaultConnection")));

builder.Services.AddScoped<TokenService>();

var useLocalStorage = builder.Configuration.GetValue<bool>("USE_LOCAL_STORAGE");

if (useLocalStorage)
{
    var localServiceUrl = builder.Configuration["AWS:ServiceURL"];
    if (string.IsNullOrWhiteSpace(localServiceUrl))
        throw new InvalidOperationException("AWS:ServiceURL required when USE_LOCAL_STORAGE=true.");

    var accessKey = builder.Configuration["AWS:AccessKey"];
    if (string.IsNullOrWhiteSpace(accessKey))
        throw new InvalidOperationException("AWS:AccessKey required when USE_LOCAL_STORAGE=true.");

    var secretKey = builder.Configuration["AWS:SecretKey"];
    if (string.IsNullOrWhiteSpace(secretKey))
        throw new InvalidOperationException("AWS:SecretKey required when USE_LOCAL_STORAGE=true.");

    var region = builder.Configuration["AWS:Region"] ?? "us-east-1";

    AmazonS3Client BuildLocalClient(string serviceUrl) => new(accessKey, secretKey, new AmazonS3Config
    {
        ServiceURL = serviceUrl,
        ForcePathStyle = true,
        UseHttp = true,
        AuthenticationRegion = region
    });

    builder.Services.AddSingleton<IAmazonS3>(BuildLocalClient(localServiceUrl));

    var publicServiceUrl = builder.Configuration["AWS:PublicServiceURL"];
    if (string.IsNullOrWhiteSpace(publicServiceUrl))
        publicServiceUrl = localServiceUrl;
    builder.Services.AddKeyedSingleton<IAmazonS3>("presign", BuildLocalClient(publicServiceUrl));
}
else
{
    var awsOptions = builder.Configuration.GetAWSOptions();
    // Ignore any local endpoint that may leak in from configuration (e.g. AWS:ServiceURL
    // pointing at MinIO), so the real AWS S3 endpoint is used in this mode.
    awsOptions.DefaultClientConfig.ServiceURL = null;
    builder.Services.AddDefaultAWSOptions(awsOptions);
    builder.Services.AddAWSService<IAmazonS3>();
    builder.Services.AddKeyedSingleton<IAmazonS3>("presign", (sp, _) => sp.GetRequiredService<IAmazonS3>());
}

builder.Services.AddScoped<IS3Service, S3Service>();

    

var jwtKey = builder.Configuration["Jwt:Key"]
             ?? throw new InvalidOperationException("Jwt:Key is not configured.");

builder.Services.AddAuthentication(options =>
    {
        options.DefaultAuthenticateScheme = JwtBearerDefaults.AuthenticationScheme;
        options.DefaultChallengeScheme = JwtBearerDefaults.AuthenticationScheme;
    })
    .AddJwtBearer(options =>
    {
        options.TokenValidationParameters = new TokenValidationParameters
        {
            ValidateIssuer = true,
            ValidateAudience = true,
            ValidateLifetime = true,
            ValidateIssuerSigningKey = true,
            ValidIssuer = builder.Configuration["Jwt:Issuer"],
            ValidAudience = builder.Configuration["Jwt:Audience"],
            IssuerSigningKey = new SymmetricSecurityKey(Encoding.UTF8.GetBytes(jwtKey))
        };
        options.Events = new JwtBearerEvents
        {
            OnMessageReceived = context =>
            {
                string accessToken = context.Request.Query["access_token"].ToString();

                PathString requestPath =
                    context.HttpContext.Request.Path;

                if (!string.IsNullOrWhiteSpace(accessToken) && requestPath.StartsWithSegments("/hubs/chat"))
                {
                    context.Token = accessToken;
                }

                return Task.CompletedTask;
            }
        };
    });

builder.Services.AddAuthorization();
builder.Services.AddControllers();
builder.Services.AddEndpointsApiExplorer();
builder.Services.AddSwaggerGen(options =>
{
    options.AddSecurityDefinition("Bearer", new Microsoft.OpenApi.Models.OpenApiSecurityScheme
    {
        Description = "Enter your JWT token like this: Bearer {your token}",
        Name = "Authorization",
        In = Microsoft.OpenApi.Models.ParameterLocation.Header,
        Type = Microsoft.OpenApi.Models.SecuritySchemeType.ApiKey,
        Scheme = "Bearer"
    });

    options.AddSecurityRequirement(new Microsoft.OpenApi.Models.OpenApiSecurityRequirement
    {
        {
            new Microsoft.OpenApi.Models.OpenApiSecurityScheme
            {
                Reference = new Microsoft.OpenApi.Models.OpenApiReference
                {
                    Type = Microsoft.OpenApi.Models.ReferenceType.SecurityScheme,
                    Id = "Bearer"
                }
            },
            Array.Empty<string>()
        }
    });
});

builder.Services.AddSignalR(options =>
{
    options.EnableDetailedErrors =
        builder.Environment.IsDevelopment();

    options.MaximumReceiveMessageSize =
        16 * 1024;
});

builder.Services.AddScoped<IChatMessageService, ChatMessageService>();

builder.Services.AddScoped<IChatRealtimeNotifier, SignalRChatRealtimeNotifier>();

var app = builder.Build();

if (!app.Environment.IsEnvironment("Testing"))
{
    using var scope = app.Services.CreateScope();
    var db = scope.ServiceProvider.GetRequiredService<AppDbContext>();
    db.Database.Migrate();
}


if (app.Environment.IsDevelopment())
{
    app.UseSwagger();
    app.UseSwaggerUI();
}

app.UseHttpsRedirection();
app.UseAuthentication();
app.UseAuthorization();
app.MapControllers();

app.MapHub<ChatHub>("/hubs/chat");

app.Run();
public partial class Program { }