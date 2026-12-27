using System.Net;
using System.Security.Cryptography;
using System.Text.Json;
using Openfy.Core;
using Xunit;

namespace Openfy.Tests;
public class UpdateTests
{
    private sealed class Handler(Func<Uri, byte[]> reply) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) =>
            Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new ByteArrayContent(reply(request.RequestUri!)) });
    }
    private record Example(string Name, ReleaseInfo Installed, UpdateChannel.Candidate Candidate, bool Offered);

    [Fact]
    public void ChannelContract()
    {
        using var fixture = JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "update-channel-contract.json")));
        foreach (var item in fixture.RootElement.GetProperty("cases").EnumerateArray()) {
            var example = item.Deserialize<Example>(Contracts.Json)!;
            Assert.True(example.Offered == UpdateChannel.Offers(example.Installed, example.Candidate), example.Name);
        }
    }

    [Fact]
    public void LegacyUpdateRequestDoesNotNeedToForwardTheChannel()
    {
        var package = new ReleaseInfo("1.0.0", 201, "beta");
        var request = JsonSerializer.Deserialize<ReleaseInfo>("""{"version":"1.0.0","build":201}""", Contracts.Json)!;
        Assert.True(request.MatchesPackage(package));
        Assert.False(request.MatchesPackage(package with { Build = 202 }));
        Assert.False(request.MatchesPackage(package with { Version = "1.0.1" }));
    }

    [Theory]
    [InlineData("stable", false, true, "0.9.0")]
    [InlineData("stable", false, true, "1.0.0")]
    [InlineData("stable", true, false, "1.0.0")]
    [InlineData("stable", true, false)]
    [InlineData("beta", true, true)]
    [InlineData("beta", false, true)]
    [InlineData("stable", false, true)]
    public async Task GitHubChannelDoesNotRestrictLocalFeed(string channel, bool prerelease, bool offered, string? version = null)
    {
        var root = Directory.CreateTempSubdirectory("openfy-feed-");
        byte[] bytes = [1, 2];
        string Hash(byte[] data) => Convert.ToHexString(SHA256.HashData(data));
        var manifest = new UpdateManifest("1.0.0", 201, "win-x64", "Openfy-Setup-1.0.0-201-x64.exe", 2, Hash(bytes), 1, 0, 13);
        var descriptor = JsonSerializer.SerializeToUtf8Bytes(new { manifest.Version, manifest.Build, manifest.Platform,
            manifest.File, manifest.Size, manifest.Sha256, manifest.Protocol, manifest.MinLibrarySchema,
            manifest.MaxLibrarySchema, channel = prerelease ? "beta" : "stable" }, Contracts.Json);
        const string tag = "v1.0.0-build.201";
        object Asset(string name, byte[] data) => new { name, size = data.Length, digest = "sha256:" + Hash(data),
            browser_download_url = $"https://github.com/LuisRivera-end/openfy/releases/download/{tag}/{name}" };
        using var client = new HttpClient(new Handler(uri => uri.Host == "api.github.com"
            ? JsonSerializer.SerializeToUtf8Bytes(new[] { new { tag_name = tag, draft = false, prerelease,
                assets = new[] { Asset("openfy-update.json", descriptor), Asset(manifest.File, bytes) } } })
            : uri.AbsolutePath.EndsWith(".json") ? descriptor : bytes));
        try {
            var feed = new UpdateFeed(root.FullName, client, new(version ?? (channel == "stable" ? "0.19.5" : "1.0.0"), 200, channel));
            Assert.Equal(offered, await feed.FindAsync(true, default) != null);
            var local = root.CreateSubdirectory("feed");
            await File.WriteAllBytesAsync(Path.Combine(local.FullName, "latest.json"), descriptor);
            await File.WriteAllBytesAsync(Path.Combine(local.FullName, manifest.File), bytes);
            Assert.Equal("Este PC", (await feed.FindAsync(false, default))!.Origin);
        } finally { root.Delete(true); }
    }

    [Fact]
    public async Task StableGithubReleaseRequiresBothDigestsAndPrefersTheIdenticalLocalCopy()
    {
        string root = Path.Combine(Path.GetTempPath(), "openfy-update-test-" + Guid.NewGuid());
        byte[] bytes = [7, 42, 1];
        string Hash(byte[] data) => Convert.ToHexString(SHA256.HashData(data)).ToLowerInvariant();
        var manifest = new UpdateManifest("99.1.0", 7, "win-x64", "Openfy-Setup-99.1.0-7-x64.exe", bytes.Length, Hash(bytes), 1, 1, 4);
        var descriptor = JsonSerializer.SerializeToUtf8Bytes(manifest, Contracts.Json);
        bool invalid = false;
        object Asset(string name, byte[] data) => new { name, size = data.Length, digest = "sha256:" + (invalid ? new string('0', 64) : Hash(data)), browser_download_url = "https://github.com/LuisRivera-end/openfy/releases/download/v99.1.0-build.7/" + name };
        using var client = new HttpClient(new Handler(uri => uri.Host == "api.github.com" ? JsonSerializer.SerializeToUtf8Bytes(new[] {
            new { tag_name = "v99.1.0-build.7", draft = true, prerelease = false, assets = Array.Empty<object>() },
            new { tag_name = "v99.1.0-build.7", draft = false, prerelease = true, assets = Array.Empty<object>() },
            new { tag_name = "v99.1.0-build.7", draft = false, prerelease = false, assets = new[] { Asset("openfy-update.json", descriptor), Asset(manifest.File, bytes) } }
        }) : uri.AbsolutePath.EndsWith(".json") ? descriptor : bytes));
        try {
            var feed = new UpdateFeed(root, client);
            Assert.Equal("GitHub", (await feed.FindAsync(true, default))!.Origin);
            var local = Directory.CreateDirectory(Path.Combine(root, "feed")).FullName;
            await File.WriteAllTextAsync(Path.Combine(local, "latest.json"), JsonSerializer.Serialize(manifest, Contracts.Json));
            await File.WriteAllBytesAsync(Path.Combine(local, manifest.File), bytes);
            Assert.Equal("Este PC", (await feed.FindAsync(false, default))!.Origin);
            await File.WriteAllBytesAsync(Path.Combine(local, manifest.File), [8, 9]);
            Assert.Equal("GitHub", (await feed.FindAsync(false, default))!.Origin);
            invalid = true; File.Delete(Path.Combine(local, "latest.json"));
            Assert.Null(await feed.FindAsync(true, default));
        } finally { if (Directory.Exists(root)) Directory.Delete(root, true); }
    }
    [Fact]
    public async Task RejectsCorruptPartialAndIncompatiblePackages()
    {
        byte[] data = [1,2,3];
        var m = new UpdateManifest("1.2.3", 4, "win-x64", "Openfy-Setup-1.2.3-4-x64.exe", 3, Convert.ToHexString(SHA256.HashData(data)), 1, 1, 4);
        var path = Path.GetTempFileName();
        try {
            await File.WriteAllBytesAsync(path, data); await m.VerifyAsync(path);
            await File.WriteAllBytesAsync(path, [3,2,1]); await Assert.ThrowsAsync<InvalidDataException>(() => m.VerifyAsync(path));
            await File.WriteAllBytesAsync(path, [1,2]); await Assert.ThrowsAsync<InvalidDataException>(() => m.VerifyAsync(path));
            Assert.Throws<InvalidDataException>(() => UpdateManifest.Parse(JsonSerializer.Serialize(m with { Protocol = 2 })));
            Assert.True(m.Release.CompareTo(new("1.2.3", 3)) > 0);
        } finally { File.Delete(path); }
    }
}
