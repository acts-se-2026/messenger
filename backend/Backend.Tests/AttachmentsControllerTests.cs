using System.Net;
using System.Net.Http.Json;
using Xunit;

namespace Backend.Tests;

public class AttachmentsControllerTests : IClassFixture<CustomWebApplicationFactory>
{
    private readonly HttpClient _client;
    private readonly CustomWebApplicationFactory _factory;

    public AttachmentsControllerTests(CustomWebApplicationFactory factory)
    {
        _factory = factory;
        _client = factory.CreateClient();
    }

    private async Task<string> LoginAsync(string suffix)
    {
        var auth = await TestAuthHelper.RegisterAndLoginAsync(_client, suffix);
        TestAuthHelper.Authorize(_client, auth.Token);
        return auth.Token;
    }

    [Fact]
    public async Task InitiateUpload_ReturnsUploadUrl()
    {
        await LoginAsync("attach1");

        var response = await _client.PostAsJsonAsync("/api/attachments/upload-url", new
        {
            FileName = "test.png",
            ContentType = "image/png",
            SizeBytes = 1024
        });

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        var body = await response.Content.ReadFromJsonAsync<InitiateUploadResponseForTest>();
        Assert.NotEqual(Guid.Empty, body!.AttachmentId);
        Assert.Contains("upload=true", body.UploadUrl);
    }

    [Fact]
    public async Task InitiateUpload_ReturnsBadRequest_WhenTooLarge()
    {
        await LoginAsync("attach2");

        var response = await _client.PostAsJsonAsync("/api/attachments/upload-url", new
        {
            FileName = "huge.png",
            ContentType = "image/png",
            SizeBytes = 999_999_999_999
        });

        Assert.Equal(HttpStatusCode.BadRequest, response.StatusCode);
    }

    [Fact]
    public async Task ConfirmUpload_ReturnsBadRequest_WhenFileNotActuallyInS3()
    {
        await LoginAsync("attach3");

        var initiate = await _client.PostAsJsonAsync("/api/attachments/upload-url", new
        {
            FileName = "test.png",
            ContentType = "image/png",
            SizeBytes = 1024
        });
        var body = await initiate.Content.ReadFromJsonAsync<InitiateUploadResponseForTest>();

        // Deliberately NOT calling _factory.FakeS3.SimulateUploadSucceeded here
        var confirm = await _client.PostAsync($"/api/attachments/{body!.AttachmentId}/confirm", null);

        Assert.Equal(HttpStatusCode.BadRequest, confirm.StatusCode);
    }

    [Fact]
    public async Task ConfirmUpload_ReturnsNoContent_WhenFileExistsInS3()
    {
        await LoginAsync("attach4");

        var initiate = await _client.PostAsJsonAsync("/api/attachments/upload-url", new
        {
            FileName = "test.png",
            ContentType = "image/png",
            SizeBytes = 1024
        });
        var body = await initiate.Content.ReadFromJsonAsync<InitiateUploadResponseForTest>();

        // Simulate the client's real S3 PUT having succeeded
        var key = body!.UploadUrl.Split('?')[0].Replace("https://fake-s3.test/", "");
        _factory.FakeS3.SimulateUploadSucceeded(key);

        var confirm = await _client.PostAsync($"/api/attachments/{body.AttachmentId}/confirm", null);

        Assert.Equal(HttpStatusCode.NoContent, confirm.StatusCode);
    }

    [Fact]
    public async Task GetAttachment_ReturnsNotFound_WhenNotConfirmed()
    {
        await LoginAsync("attach5");

        var initiate = await _client.PostAsJsonAsync("/api/attachments/upload-url", new
        {
            FileName = "test.png",
            ContentType = "image/png",
            SizeBytes = 1024
        });
        var body = await initiate.Content.ReadFromJsonAsync<InitiateUploadResponseForTest>();

        var response = await _client.GetAsync($"/api/attachments/{body!.AttachmentId}");

        Assert.Equal(HttpStatusCode.NotFound, response.StatusCode);
    }

    private record InitiateUploadResponseForTest(Guid AttachmentId, string UploadUrl, DateTime ExpiresAt);
}