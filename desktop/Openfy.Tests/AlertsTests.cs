using System.Net;
using System.Text.Json;
using Openfy.Core;
using Xunit;

public sealed class AlertsTests
{
    private static readonly JsonElement Fixture = JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "alerts-contract.json"))).RootElement;
    private static string Name<T>(T value) where T : Enum => JsonNamingPolicy.CamelCase.ConvertName(value.ToString());
    private static int? Number(JsonElement value) => value.ValueKind == JsonValueKind.Number ? value.GetInt32() : null;

    [Fact]
    public void ClassificationMatchesContract()
    {
        foreach (var row in Fixture.GetProperty("classification").EnumerateArray())
        {
            string? Text(string name) => row.GetProperty(name).GetString();
            Assert.Equal(Text("reason"), Name(Alerts.Classify(new(Text("cause"), Text("code"), Number(row.GetProperty("status")), Text("availability"), Text("accessReason")))));
        }
    }

    [Fact]
    public void ReasonsDurationsAndPlaybackRetryMatchContract()
    {
        var reasons = Fixture.GetProperty("reasons");
        Assert.Equal(reasons.EnumerateObject().Select(item => item.Name).Order(), Enum.GetValues<AlertReason>().Select(Name).Order());
        foreach (var reason in Enum.GetValues<AlertReason>())
        {
            Assert.Equal(reasons.GetProperty(Name(reason)).GetProperty("severity").GetString(), Name(Alerts.Severity(reason)));
            Assert.Equal(reasons.GetProperty(Name(reason)).GetProperty("action").GetString(), Name(Alerts.Action(reason)));
        }
        Assert.Equal(Fixture.GetProperty("operations").Deserialize<string[]>(), Alerts.Operations);
        var duration = Fixture.GetProperty("duration");
        Assert.Equal(Number(duration.GetProperty("success")), Alerts.Duration(AlertSeverity.Success, false));
        Assert.Equal(Number(duration.GetProperty("info")), Alerts.Duration(AlertSeverity.Info, false));
        Assert.Equal(Number(duration.GetProperty("failure")), Alerts.Duration(AlertSeverity.Error, false));
        Assert.Equal(Number(duration.GetProperty("withAction")), Alerts.Duration(AlertSeverity.Error, true));
        foreach (var row in Fixture.GetProperty("playbackRetry").EnumerateArray())
        {
            RecoveryAction? recovery = row.GetProperty("recovery").GetString() is { } step ? Enum.Parse<RecoveryAction>(step, true) : null;
            Assert.Equal(row.GetProperty("retry").GetBoolean(), Alerts.PlaybackRetry(recovery, row.GetProperty("online").GetBoolean()));
        }
    }

    [Fact]
    public void EveryReasonAndOperationHasAText()
    {
        foreach (var locale in Locales.SupportedLocales)
        {
            var texts = Locales.GetDictionary(locale);
            Assert.All(Enum.GetValues<AlertReason>(), reason => Assert.Contains(Alerts.ReasonKey(reason), texts.Keys));
            Assert.All(Alerts.Operations, operation => Assert.Contains("alerts.operations." + operation, texts.Keys));
        }
    }

    [Fact]
    public void ExceptionsBecomeReasons()
    {
        Assert.Equal(AlertReason.Unavailable, Alerts.From(new HttpRequestException("x", null, HttpStatusCode.NotFound)));
        var refused = new HttpRequestException("x", null, HttpStatusCode.UnprocessableEntity) { Data = { ["Code"] = "UNAVAILABLE", ["Availability"] = "LOGIN_REQUIRED", ["AccessReason"] = "PRIVATE" } };
        Assert.Equal(AlertReason.Restricted, Alerts.From(refused));
        Assert.Equal(AlertReason.PcUnavailable, Alerts.From(new HttpRequestException("refused")));
        Assert.Equal(AlertReason.PcUnavailable, Alerts.From(new LibraryUnavailableException("x")));
        Assert.Equal(AlertReason.Timeout, Alerts.From(new TaskCanceledException()));
        Assert.Equal(AlertReason.NoSpace, Alerts.From(new IOException("x", unchecked((int)0x80070070))));
        Assert.Equal(AlertReason.Permission, Alerts.From(new UnauthorizedAccessException()));
        Assert.Equal(AlertReason.DamagedCopy, Alerts.From(new AlertException(AlertReason.DamagedCopy, "x")));
        Assert.Equal(AlertReason.Unknown, Alerts.From(new IOException("x")));
    }

    [Theory]
    [InlineData("GET", "api/music/search?q=x", "search")]
    [InlineData("GET", "api/music/albums/x", "load")]
    [InlineData("PUT", "api/music/saved", "favorite")]
    [InlineData("PUT", "api/tracks/x/favorite", "favorite")]
    [InlineData("DELETE", "api/tracks/x", "deleteSong")]
    [InlineData("DELETE", "api/music/saved-albums/x", "saveAlbum")]
    [InlineData("PUT", "api/playlists/x", "updatePlaylist")]
    [InlineData("POST", "api/music/downloads", "download")]
    [InlineData("POST", "api/activity", "action")]
    public void RequestsNameTheirOperation(string method, string path, string operation) => Assert.Equal(operation, Alerts.OperationFor(method, path));
}
