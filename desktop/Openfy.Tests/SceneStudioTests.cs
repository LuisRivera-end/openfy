using System.Text.Json;
using Openfy.Core;
using Xunit;

namespace Openfy.Tests;

public class SceneStudioTests
{
    private static readonly JsonElement Contract = JsonSerializer.Deserialize<JsonElement>(
        File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "scenes-studio-contract.json")));

    [Fact]
    public void SurfaceOnlyReceivesPlaybackCoordinatesAndThreeNormalizedBands()
    {
        var contract = Contract.GetProperty("native");
        Assert.Equal(SceneStudio.ClockHz, contract.GetProperty("clockHz").GetInt32());
        var frame = new AudioAnalysis(2.05, -.2f, .6f, 1.2f);
        var sample = SceneStudio.Clock(2.05, 45, true, frame);
        var json = JsonSerializer.SerializeToElement(sample, Contracts.Json);
        Assert.Equal("clock", json.GetProperty("type").GetString());
        Assert.Equal(contract.GetProperty("clockKeys").EnumerateArray().Select(key => key.GetString()).Order(),
            json.EnumerateObject().Select(key => key.Name).Order());
        Assert.Equal(new SceneStudio.Sample(2.05, 45, true, 0, .6f, 1), sample);
        Assert.Equal(new SceneStudio.Sample(2.05, 45, false, 0, 0, 0), SceneStudio.Clock(2.05, 45, false, frame));
        Assert.Equal(new SceneStudio.Sample(0, 0, true, 0, 0, 0), SceneStudio.Clock(double.NaN, -1, true, null));
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void EachSurfaceHasItsOwnCommandSet(bool settings)
    {
        string source = SceneStudio.Entry(settings);
        var native = Contract.GetProperty("native");
        string[] Commands(string scope) => native.GetProperty(scope).EnumerateArray().Select(e => e.GetString()!).ToArray();
        var allowed = Commands(settings ? "settings" : "stage");
        foreach (string type in Commands("settings").Union(Commands("stage")).Append("unknown"))
        {
            string json = JsonSerializer.Serialize(new { type, id = "song", seconds = 3, height = 350 });
            Assert.Equal(allowed.Contains(type), SceneStudio.ReadCommand(source, settings, json, "song", 45) != null);
            Assert.Null(SceneStudio.ReadCommand(SceneStudio.Entry(!settings), settings, json, "song", 45));
            Assert.Null(SceneStudio.ReadCommand("https://other.invalid/index.html", settings, json, "song", 45));
        }
        Assert.Null(SceneStudio.ReadCommand(source, settings, "{", "song", 45));
        Assert.Null(SceneStudio.ReadCommand(source, settings, new string(' ', 2100), "song", 45));
    }

    [Fact]
    public void StaleTrackAndOutOfRangeCommandsAreIgnored()
    {
        var stage = SceneStudio.Entry(false);
        var settings = SceneStudio.Entry(true);
        foreach (var id in new[] { "old", null })
        {
            Assert.Null(SceneStudio.ReadCommand(stage, false, JsonSerializer.Serialize(new { type = "favorite", id }), "song", 45));
            Assert.Null(SceneStudio.ReadCommand(stage, false, JsonSerializer.Serialize(new { type = "seek", id, seconds = 1 }), "song", 45));
        }
        foreach (double seconds in new[] { -0.1, 45.01 })
            Assert.Null(SceneStudio.ReadCommand(stage, false, JsonSerializer.Serialize(new { type = "seek", id = "song", seconds }), "song", 45));
        Assert.Null(SceneStudio.ReadCommand(settings, true, """{"type":"size","height":9000}""", null, 0));
    }
}
