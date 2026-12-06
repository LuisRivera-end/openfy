using System.Text.Json;
using Openfy.Core;
using Xunit;

namespace Openfy.Tests;

public sealed class MusicVideoTests
{
    private const double Tolerance = 1e-9;

    private sealed record MatchCandidate(string? VideoId, double? Duration, string? Kind);

    private static JsonElement Fixture() => JsonSerializer.Deserialize<JsonElement>(
        File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "music-video-contract.json")));

    private static double? OptionalDouble(JsonElement parent, string property)
        => parent.TryGetProperty(property, out var value) && value.ValueKind == JsonValueKind.Number
            ? value.GetDouble()
            : null;

    private static double ReadDoubleOrNaN(JsonElement element)
        => element.ValueKind == JsonValueKind.String && element.GetString() == "NaN"
            ? double.NaN
            : element.GetDouble();

    [Fact]
    public void MatchesPinnedConstants()
    {
        var constants = Fixture().GetProperty("constants");
        Assert.Equal(constants.GetProperty("retries").GetInt32(), MusicVideo.Retries);
        Assert.Equal(
            constants.GetProperty("retryDelaysMs").EnumerateArray().Select(item => item.GetInt32()).ToArray(),
            MusicVideo.RetryDelays);
        Assert.Equal(constants.GetProperty("hideControlsMs").GetInt32(), MusicVideo.HideControlsMs);
        Assert.True(
            Math.Abs(MusicVideo.SeekLeadSeconds - constants.GetProperty("seekLeadSeconds").GetDouble()) <= Tolerance,
            "seekLeadSeconds");
        Assert.Equal(constants.GetProperty("firstFrameTimeoutMs").GetInt32(), MusicVideo.FirstFrameTimeoutMs);
        Assert.Equal(constants.GetProperty("retryFrameTimeoutMs").GetInt32(), MusicVideo.RetryFrameTimeoutMs);
        Assert.True(
            Math.Abs(MusicVideo.LateSwitchSeconds - constants.GetProperty("lateSwitchSeconds").GetDouble()) <= Tolerance,
            "lateSwitchSeconds");
    }

    [Fact]
    public void MapsPlaybackPositionAcrossDurations()
    {
        foreach (var entry in Fixture().GetProperty("mapPosition").EnumerateArray())
        {
            string name = entry.GetProperty("name").GetString()!;
            double position = ReadDoubleOrNaN(entry.GetProperty("position"));
            double? from = OptionalDouble(entry, "from");
            double? to = OptionalDouble(entry, "to");
            double expected = entry.GetProperty("expected").GetDouble();

            double actual = MusicVideo.MapPosition(position, from, to);
            Assert.True(Math.Abs(actual - expected) <= Tolerance, $"{name}: expected {expected}, got {actual}");
        }
    }

    [Fact]
    public void EvaluatesClockDriftThresholds()
    {
        foreach (var entry in Fixture().GetProperty("drift").EnumerateArray())
        {
            double audio = entry.GetProperty("audio").GetDouble();
            double video = entry.GetProperty("video").GetDouble();
            var expected = entry.GetProperty("expected");
            string action = expected.GetProperty("action").GetString()!;

            var actual = MusicVideo.Drift(audio, video);
            string label = $"audio={audio}, video={video}";

            switch (action)
            {
                case "none":
                    Assert.Equal(VideoDriftAction.None, actual.Action);
                    Assert.Equal(1.0, actual.Rate);
                    Assert.Equal(0.0, actual.To);
                    break;
                case "nudge":
                    Assert.Equal(VideoDriftAction.Nudge, actual.Action);
                    double expectedRate = expected.GetProperty("rate").GetDouble();
                    Assert.True(
                        Math.Abs(actual.Rate - expectedRate) <= Tolerance,
                        $"{label}: expected rate {expectedRate}, got {actual.Rate}");
                    Assert.Equal(0.0, actual.To);
                    break;
                case "seek":
                    Assert.Equal(VideoDriftAction.Seek, actual.Action);
                    double expectedTo = expected.GetProperty("to").GetDouble();
                    Assert.True(
                        Math.Abs(actual.To - expectedTo) <= Tolerance,
                        $"{label}: expected to {expectedTo}, got {actual.To}");
                    Assert.Equal(1.0, actual.Rate);
                    break;
                default:
                    Assert.Fail($"Unexpected drift action '{action}' in fixture.");
                    break;
            }
        }
    }

    [Fact]
    public void IdentifiesSelfVideoTypes()
    {
        foreach (var entry in Fixture().GetProperty("selfVideo").EnumerateArray())
        {
            string? videoType = entry.GetProperty("videoType").GetString();
            bool expected = entry.GetProperty("self").GetBoolean();
            Assert.Equal(expected, MusicVideo.IsSelfVideo(videoType));
        }
    }

    [Fact]
    public void ChecksLateSwitchWindow()
    {
        foreach (var entry in Fixture().GetProperty("lateSwitch").EnumerateArray())
        {
            double position = entry.GetProperty("position").GetDouble();
            bool expected = entry.GetProperty("switch").GetBoolean();
            Assert.Equal(expected, MusicVideo.ShouldLateSwitch(position));
        }
    }

    [Fact]
    public void EvaluatesControlsHiddenState()
    {
        foreach (var entry in Fixture().GetProperty("controlsHidden").EnumerateArray())
        {
            bool overlay = entry.GetProperty("overlay").GetBoolean();
            bool idle = entry.GetProperty("idle").GetBoolean();
            bool playing = entry.GetProperty("playing").GetBoolean();
            bool queueOpen = entry.GetProperty("queueOpen").GetBoolean();
            bool expected = entry.GetProperty("hidden").GetBoolean();
            Assert.Equal(expected, MusicVideo.ControlsHidden(overlay, idle, playing, queueOpen));
        }
    }

    [Fact]
    public void ComputesFailureRecoveryTarget()
    {
        foreach (var entry in Fixture().GetProperty("failureRecovery").EnumerateArray())
        {
            string name = entry.GetProperty("name").GetString()!;
            string songVideoId = entry.GetProperty("songVideoId").GetString()!;
            double? songDuration = OptionalDouble(entry, "songDuration");
            string audibleVideoId = entry.GetProperty("audibleVideoId").GetString()!;
            double? audibleDuration = OptionalDouble(entry, "audibleDuration");
            double position = entry.GetProperty("position").GetDouble();
            var expected = entry.GetProperty("expected");

            var actual = MusicVideo.FailureRecovery(
                songVideoId,
                songDuration,
                audibleVideoId,
                audibleDuration,
                position);

            if (expected.ValueKind == JsonValueKind.Null)
            {
                Assert.Null(actual);
                continue;
            }

            Assert.NotNull(actual);
            Assert.Equal(expected.GetProperty("videoId").GetString(), actual.Value.VideoId);
            double expectedPosition = expected.GetProperty("position").GetDouble();
            Assert.True(
                Math.Abs(actual.Value.Position - expectedPosition) <= Tolerance,
                $"{name}: expected position {expectedPosition}, got {actual.Value.Position}");
        }
    }

    [Fact]
    public void FiltersFailedVideoMatches()
    {
        foreach (var entry in Fixture().GetProperty("usableMatch").EnumerateArray())
        {
            string name = entry.GetProperty("name").GetString()!;
            var matchProp = entry.GetProperty("match");
            var expectedProp = entry.GetProperty("expected");

            MatchCandidate? match = matchProp.ValueKind == JsonValueKind.Null
                ? null
                : matchProp.Deserialize<MatchCandidate>(Contracts.Json);
            MatchCandidate? expected = expectedProp.ValueKind == JsonValueKind.Null
                ? null
                : expectedProp.Deserialize<MatchCandidate>(Contracts.Json);
            var failed = entry.GetProperty("failed")
                .EnumerateArray()
                .Select(item => item.GetString()!)
                .ToHashSet(StringComparer.Ordinal);

            var actual = MusicVideo.UsableMatch(match, candidate => candidate.VideoId, failed);
            Assert.True(Equals(expected, actual), $"{name}: expected {expected}, got {actual}");
        }
    }
}
