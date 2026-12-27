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
    public void MatchesSharedAccess()
    {
        foreach (var row in Fixture().GetProperty("access").EnumerateArray())
        {
            string network = row.GetProperty("network").GetString()!;
            Assert.Equal(row.GetProperty("access").GetString(), MusicVideo.Access(network, row.GetProperty("consent").GetBoolean()));
            Assert.Equal(row.GetProperty("quality").GetInt32(), MusicVideo.Quality(network));
        }
    }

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

    [Theory]
    [InlineData(false, false, true, true, false)]
    [InlineData(false, true, true, true, false)]
    [InlineData(true, false, false, true, false)]
    [InlineData(true, false, true, false, false)]
    [InlineData(true, false, true, true, true)]
    [InlineData(true, true, false, false, true)]
    [InlineData(true, true, true, false, true)]
    [InlineData(true, true, true, true, true)]
    public void EvaluatesVideoOptionAvailability(
        bool isYouTube,
        bool videoMode,
        bool connected,
        bool hasMatch,
        bool expected)
    {
        Assert.Equal(expected, MusicVideo.IsOptionAvailable(isYouTube, videoMode, connected, hasMatch));
    }

    [Theory]
    [InlineData(false, true, true, true, false, false, false, false)]
    [InlineData(true, false, true, true, false, false, false, false)]
    [InlineData(true, true, false, true, false, false, false, false)]
    [InlineData(true, true, true, false, false, false, false, false)]
    [InlineData(true, true, true, true, false, false, false, true)]
    [InlineData(true, true, true, false, true, false, false, true)]
    [InlineData(true, true, true, false, false, true, false, true)]
    [InlineData(true, true, true, false, false, false, true, true)]
    public void EvaluatesVideoStageActiveState(
        bool isYouTube,
        bool videoMode,
        bool connected,
        bool hasLoadedVideo,
        bool resolving,
        bool failed,
        bool hasPendingTarget,
        bool expected)
    {
        Assert.Equal(
            expected,
            MusicVideo.IsStageActive(isYouTube, videoMode, connected, hasLoadedVideo, resolving, failed, hasPendingTarget));
    }

    [Fact]
    public void EvaluatesQueueCardStates()
    {
        foreach (var entry in Fixture().GetProperty("queueCard").EnumerateArray())
        {
            string name = entry.GetProperty("name").GetString()!;
            bool isYouTube = string.Equals(entry.GetProperty("source").GetString(), "youtube", StringComparison.Ordinal);
            string? videoType = entry.GetProperty("videoType").GetString();
            string? songVideoId = entry.GetProperty("songVideoId").GetString();
            bool artworkIsVideoThumbnail = entry.GetProperty("artworkIsVideoThumbnail").GetBoolean();
            bool resolved = entry.GetProperty("resolved").GetBoolean();
            string? matchVideoId = entry.GetProperty("matchVideoId").GetString();
            var failed = entry.GetProperty("failed")
                .EnumerateArray()
                .Select(item => item.GetString()!)
                .ToHashSet(StringComparer.Ordinal);

            var expected = entry.GetProperty("expected");
            QueueCardKind expectedKind = expected.GetProperty("kind").GetString() switch
            {
                "video" => QueueCardKind.Video,
                "pending" => QueueCardKind.Pending,
                "audio" => QueueCardKind.Audio,
                var other => throw new InvalidOperationException($"Unexpected queueCard kind '{other}' in fixture.")
            };
            string? expectedVideoId = expected.GetProperty("videoId").GetString();

            var actual = MusicVideo.QueueCardState(
                isYouTube,
                videoType,
                songVideoId,
                artworkIsVideoThumbnail,
                resolved,
                matchVideoId,
                failed);

            Assert.True(
                actual.Kind == expectedKind && actual.VideoId == expectedVideoId,
                $"{name}: expected ({expectedKind}, {expectedVideoId ?? "null"}), got ({actual.Kind}, {actual.VideoId ?? "null"})");
        }
    }

    [Theory]
    [InlineData("https://i.ytimg.com/vi/song0000001/hqdefault.jpg", true)]
    [InlineData("https://I.YTIMG.COM/vi/song0000001/hqdefault.jpg", true)]
    [InlineData("http://i.ytimg.com/vi/song0000001/hqdefault.jpg", false)]
    [InlineData("https://ytimg.com/vi/song0000001/hqdefault.jpg", false)]
    [InlineData("https://s.ytimg.com/yts/img/pixel.png", false)]
    [InlineData("https://lh3.googleusercontent.com/artwork", false)]
    [InlineData("", false)]
    [InlineData(null, false)]
    public void RecognizesVideoThumbnailHostOnly(string? url, bool expected)
    {
        Assert.Equal(expected, MusicVideo.IsVideoThumbnailUrl(url));
    }
}
