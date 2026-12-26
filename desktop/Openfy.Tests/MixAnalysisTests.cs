using System.Text.Json;
using System.Text.Json.Nodes;
using Openfy.Core;
using Xunit;

namespace Openfy.Tests;

public sealed class MixAnalysisTests
{
    private static JsonElement Fixture() => JsonSerializer.Deserialize<JsonElement>(
        File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "mix-contract.json")));

    private static double? OptionalDouble(JsonElement parent, string property)
        => parent.TryGetProperty(property, out var value) && value.ValueKind == JsonValueKind.Number
            ? value.GetDouble()
            : null;

    private static Func<double> Mulberry32(uint seed)
    {
        uint state = seed;
        return () =>
        {
            state = unchecked(state + 0x6D2B79F5u);
            uint t = (state ^ (state >> 15)) * (1u | state);
            t = (t + (t ^ (t >> 7)) * (61u | t)) ^ t;
            return (t ^ (t >> 14)) / 4294967296.0;
        };
    }

    [Fact]
    public void MatchesStreamAnalysisPolicy()
    {
        foreach (var row in Fixture().GetProperty("streamAnalysis").EnumerateArray())
            Assert.Equal(row.GetProperty("analyze").GetBoolean(), MixAnalysis.ShouldAnalyzeStream(
                row.GetProperty("mode").GetString()!, row.GetProperty("smartDuration").GetBoolean(), row.GetProperty("online").GetBoolean(),
                row.GetProperty("network").GetString()!, row.GetProperty("allowMetered").GetBoolean()));
    }

    [Fact]
    public void PinsMixConstants()
    {
        var fixture = Fixture();
        var constants = fixture.GetProperty("constants");
        Assert.Equal(MixAnalysis.MinBpmConfidence, constants.GetProperty("minBpmConfidence").GetDouble());
        Assert.Equal(MixAnalysis.MinKeyConfidence, constants.GetProperty("minKeyConfidence").GetDouble());
        Assert.Equal(MixAnalysis.RateRecoverSeconds, constants.GetProperty("rateRecoverSeconds").GetDouble());
        Assert.Equal(MixAnalysis.GaplessPreloadSeconds, constants.GetProperty("gaplessPreloadSeconds").GetDouble());
        Assert.Equal(MixAnalysis.MinGridConfidence, constants.GetProperty("minGridConfidence").GetDouble());
        Assert.Equal(MixAnalysis.BeatmatchBars.ToArray(), constants.GetProperty("beatmatchBars").Deserialize<int[]>());
        Assert.Equal(MixAnalysis.FadeOutMinSeconds, constants.GetProperty("fadeOutMinSeconds").GetDouble());
        Assert.Equal(MixAnalysis.MaxUnsyncedSeconds, constants.GetProperty("maxUnsyncedSeconds").GetDouble());
        Assert.Equal(MixAnalysis.UnanalyzedPreloadSeconds, constants.GetProperty("unanalyzedPreloadSeconds").GetDouble());
        Assert.Equal(EndingWatch.SampleMs, constants.GetProperty("endingSampleMs").GetInt32());
        Assert.Equal(MixAnalysis.DefaultTransitionMode, constants.GetProperty("defaultTransitionMode").GetString());
        Assert.Equal(MixAnalysis.DefaultCrossfadeSeconds, constants.GetProperty("defaultCrossfadeSeconds").GetDouble());
        Assert.Equal(MixAnalysis.MinCrossfadeSeconds, constants.GetProperty("minCrossfadeSeconds").GetDouble());
        Assert.Equal(MixAnalysis.MaxCrossfadeSeconds, constants.GetProperty("maxCrossfadeSeconds").GetDouble());
        Assert.Equal(MixAnalysis.BeatmatchMaxDiff, constants.GetProperty("beatmatchMaxDiff").GetDouble());
        Assert.Equal(MixAnalysis.PreloadLeadSeconds, constants.GetProperty("preloadLeadSeconds").GetDouble());
        Assert.Equal(MixAnalysis.DefaultSmartDuration, constants.GetProperty("defaultSmartDuration").GetBoolean());
        Assert.Equal(MixAnalysis.MinSmartDurationSeconds, constants.GetProperty("minSmartDurationSeconds").GetDouble());
        Assert.Equal(MixAnalysis.MaxSmartOutroWindowSeconds, constants.GetProperty("maxSmartOutroWindowSeconds").GetDouble());
    }

    [Fact]
    public void ComputesCamelotDistancesAndScoresMatchingFixture()
    {
        var fixture = Fixture();
        double tolerance = fixture.GetProperty("tolerance").GetDouble();
        foreach (var c in fixture.GetProperty("camelotDistance").EnumerateArray())
        {
            string name = c.GetProperty("name").GetString()!;
            string? a = c.GetProperty("a").GetString();
            string? b = c.GetProperty("b").GetString();
            int? expectedDistance = c.GetProperty("expectedDistance").ValueKind == JsonValueKind.Number
                ? c.GetProperty("expectedDistance").GetInt32()
                : null;
            Assert.True(expectedDistance == MixAnalysis.CamelotDistance(a, b), name);
            double expectedScore = c.GetProperty("expectedScore").GetDouble();
            Assert.True(Math.Abs(MixAnalysis.CamelotCompatibilityScore(a, b) - expectedScore) <= tolerance, name);
        }

        Assert.Equal(new CamelotKey(8, 'A'), MixAnalysis.ParseCamelot("08a"));
        Assert.Equal(new CamelotKey(12, 'B'), MixAnalysis.ParseCamelot("12B"));
        Assert.Null(MixAnalysis.ParseCamelot("012A"));
        Assert.Null(MixAnalysis.ParseCamelot("8C"));
        Assert.Null(MixAnalysis.ParseCamelot(null));
    }

    [Fact]
    public void ComputesBpmMatchAndCompatibilityMatchingFixture()
    {
        var fixture = Fixture();
        double tolerance = fixture.GetProperty("tolerance").GetDouble();
        foreach (var c in fixture.GetProperty("bpmCompatibility").EnumerateArray())
        {
            string name = c.GetProperty("name").GetString()!;
            double? fromBpm = OptionalDouble(c, "fromBpm");
            double? toBpm = OptionalDouble(c, "toBpm");
            if (fromBpm is { } fromVal && toBpm is { } toVal)
            {
                if (c.GetProperty("expectedMatch").ValueKind == JsonValueKind.Object)
                {
                    var expectedMatch = c.GetProperty("expectedMatch");
                    var actualMatch = MixAnalysis.BpmMatch(fromVal, toVal);
                    Assert.NotNull(actualMatch);
                    Assert.True(Math.Abs(actualMatch!.Value.MatchedToBpm - expectedMatch.GetProperty("matchedToBpm").GetDouble()) <= tolerance, name);
                    Assert.True(Math.Abs(actualMatch.Value.Ratio - expectedMatch.GetProperty("ratio").GetDouble()) <= tolerance, name);
                    Assert.True(Math.Abs(actualMatch.Value.DiffFraction - expectedMatch.GetProperty("diffFraction").GetDouble()) <= tolerance, name);
                }
                else
                {
                    Assert.Null(MixAnalysis.BpmMatch(fromVal, toVal));
                }
            }
            double expectedScore = c.GetProperty("expectedScore").GetDouble();
            Assert.True(Math.Abs(MixAnalysis.BpmCompatibilityScore(fromBpm, toBpm) - expectedScore) <= tolerance, name);
        }
    }

    private static void AssertTransitionPlan(JsonElement expected, TransitionPlan plan, double tolerance, string name)
    {
        Assert.True(Math.Abs(plan.RateHoldSec - expected.GetProperty("rateHoldSec").GetDouble()) <= tolerance, name + " rateHoldSec");
        Assert.True(Math.Abs(plan.RateRecoverSec - expected.GetProperty("rateRecoverSec").GetDouble()) <= tolerance, name + " rateRecoverSec");
        Assert.True(expected.GetProperty("kind").GetString() == plan.Kind, name + " kind");
        Assert.True(Math.Abs(plan.DurationSec - expected.GetProperty("durationSec").GetDouble()) <= tolerance, name + " durationSec");
        Assert.True(Math.Abs(plan.OutgoingStartSec - expected.GetProperty("outgoingStartSec").GetDouble()) <= tolerance, name + " outgoingStartSec");
        Assert.True(Math.Abs(plan.IncomingStartSec - expected.GetProperty("incomingStartSec").GetDouble()) <= tolerance, name + " incomingStartSec");
        Assert.True(expected.GetProperty("bassSwap").GetBoolean() == plan.BassSwap, name + " bassSwap");
        Assert.True(Math.Abs(plan.InitialPlaybackRate - expected.GetProperty("initialPlaybackRate").GetDouble()) <= tolerance, name + " initialPlaybackRate");
        Assert.True(Math.Abs(plan.TargetPlaybackRate - expected.GetProperty("targetPlaybackRate").GetDouble()) <= tolerance, name + " targetPlaybackRate");
        Assert.True(Math.Abs(plan.PreloadLeadSec - expected.GetProperty("preloadLeadSec").GetDouble()) <= tolerance, name + " preloadLeadSec");
        Assert.True(Math.Abs(plan.CompatibilityScore - expected.GetProperty("compatibilityScore").GetDouble()) <= tolerance, name + " compatibilityScore");
        Assert.True(Math.Abs(plan.OutCurvePower - expected.GetProperty("outCurvePower").GetDouble()) <= tolerance, name + " outCurvePower");
        Assert.True(Math.Abs(plan.InCurvePower - expected.GetProperty("inCurvePower").GetDouble()) <= tolerance, name + " inCurvePower");
        Assert.True(expected.GetProperty("outHold").GetDouble() == plan.OutHold, name + " outHold");
        Assert.True(expected.GetProperty("watchEnding").GetBoolean() == plan.WatchEnding, name + " watchEnding");
        Assert.True(expected.GetProperty("reason").GetString() == plan.Reason, $"{name} reason {plan.Reason}");
    }

    [Fact]
    public void HoldsTheOutgoingLevelMatchingFixture()
    {
        foreach (var point in Fixture().GetProperty("equalPowerHold").EnumerateArray())
        {
            var gains = MixAnalysis.ComputeEqualPowerGains(point.GetProperty("progress").GetDouble(), outHold: point.GetProperty("outHold").GetDouble());
            Assert.Equal(point.GetProperty("outGain").GetDouble(), gains.OutGain, 9);
            Assert.Equal(point.GetProperty("inGain").GetDouble(), gains.InGain, 9);
        }
    }

    [Fact]
    public void EndingWatchFiresOnTheSameSampleAsTheFixture()
    {
        foreach (var c in Fixture().GetProperty("endingWatch").EnumerateArray())
        {
            double duration = c.GetProperty("durationSec").GetDouble(), start = c.GetProperty("start").GetDouble();
            var levels = c.GetProperty("levels").Deserialize<double[][]>()!;
            var watch = new EndingWatch(duration);
            var fired = new List<int>();
            for (int i = 0; start + i / 10.0 <= duration + 1e-9; i++)
            {
                double t = start + i / 10.0;
                int k = 0;
                while (k < levels.Length - 2 && levels[k + 1][0] <= t) k++;
                double db = levels[k][1] + (levels[k + 1][1] - levels[k][1]) * Math.Clamp((t - levels[k][0]) / (levels[k + 1][0] - levels[k][0]), 0, 1);
                if (watch.Sample(t, db <= -80 ? 0 : Math.Pow(10, db / 20))) fired.Add(i);
            }
            var expected = c.GetProperty("firesAtSample");
            Assert.Equal(expected.ValueKind == JsonValueKind.Null ? [] : [expected.GetInt32()], fired);
        }
    }

    [Theory]
    [InlineData("transitionPlans")]
    [InlineData("smartTransitionPlans")]
    public void ComputesTransitionPlansMatchingFixture(string group)
    {
        var fixture = Fixture();
        double tolerance = fixture.GetProperty("tolerance").GetDouble();
        foreach (var c in fixture.GetProperty(group).EnumerateArray())
        {
            var plan = MixAnalysis.ComputeTransitionPlan(
                c.GetProperty("outgoing").Deserialize<TransitionTrackInput>(Contracts.Json)!,
                c.GetProperty("incoming").Deserialize<TransitionTrackInput>(Contracts.Json)!,
                c.GetProperty("options").Deserialize<TransitionOptions>(Contracts.Json)!);
            AssertTransitionPlan(c.GetProperty("expected"), plan, tolerance, c.GetProperty("name").GetString()!);
        }
    }

    [Fact]
    public void NonFiniteConfidenceIsUnreliableAndMissingConfidenceIsReliable()
    {
        var legacy = new TrackMixAnalysis(120, 0, "8A");
        Assert.Equal(1.0, MixAnalysis.TrackCompatibilityScore(legacy, legacy));
        Assert.Equal(0.5, MixAnalysis.TrackCompatibilityScore(legacy,
            legacy with { BpmConfidence = double.NaN, KeyConfidence = double.PositiveInfinity }));
    }

    [Fact]
    public void ComputesEqualPowerGainsMatchingFixture()
    {
        var fixture = Fixture();
        double tolerance = fixture.GetProperty("tolerance").GetDouble();
        foreach (var point in fixture.GetProperty("equalPower").EnumerateArray())
        {
            double progress = point.GetProperty("progress").GetDouble();
            var gains = MixAnalysis.ComputeEqualPowerGains(progress);
            Assert.True(Math.Abs(gains.OutGain - point.GetProperty("outGain").GetDouble()) <= tolerance);
            Assert.True(Math.Abs(gains.InGain - point.GetProperty("inGain").GetDouble()) <= tolerance);
            Assert.True(Math.Abs(gains.OutGain * gains.OutGain + gains.InGain * gains.InGain - 1.0) < 1e-12);
            Assert.Equal(gains, MixAnalysis.ComputeEqualPowerGains(progress, 1.0, 1.0));
        }

        foreach (var point in fixture.GetProperty("equalPowerCurved").EnumerateArray())
        {
            double progress = point.GetProperty("progress").GetDouble();
            double outPower = point.GetProperty("outCurvePower").GetDouble();
            double inPower = point.GetProperty("inCurvePower").GetDouble();
            var gains = MixAnalysis.ComputeEqualPowerGains(progress, outPower, inPower);
            Assert.True(Math.Abs(gains.OutGain - point.GetProperty("outGain").GetDouble()) <= tolerance);
            Assert.True(Math.Abs(gains.InGain - point.GetProperty("inGain").GetDouble()) <= tolerance);
        }

        Assert.Equal(new EqualPowerGains(1.0, 0.0), MixAnalysis.ComputeEqualPowerGains(-2.0));
        Assert.Equal(new EqualPowerGains(1.0, 0.0), MixAnalysis.ComputeEqualPowerGains(double.NaN));
        Assert.Equal(MixAnalysis.ComputeEqualPowerGains(0.5), MixAnalysis.ComputeEqualPowerGains(0.5, double.NaN, double.PositiveInfinity));
        Assert.Equal(MixAnalysis.ComputeEqualPowerGains(0.5), MixAnalysis.ComputeEqualPowerGains(0.5, double.NegativeInfinity, double.NaN));
        Assert.True(Math.Abs(MixAnalysis.ComputeEqualPowerGains(2.0).InGain - 1.0) < 1e-12);
    }

    [Fact]
    public void NormalizesShuffleAndTransitionSettingsMatchingFixture()
    {
        var fixture = Fixture();
        var shuffleModes = fixture.GetProperty("shuffleModes");
        foreach (var c in shuffleModes.GetProperty("normalize").EnumerateArray())
        {
            string? mode = c.GetProperty("mode").ValueKind == JsonValueKind.String ? c.GetProperty("mode").GetString() : null;
            bool legacyShuffle = c.GetProperty("legacyShuffle").GetBoolean();
            Assert.Equal(c.GetProperty("expected").GetString(), MixAnalysis.NormalizeShuffleMode(mode, legacyShuffle));
        }
        foreach (var c in shuffleModes.GetProperty("cycle").EnumerateArray())
        {
            Assert.Equal(c.GetProperty("next").GetString(), MixAnalysis.NextShuffleMode(c.GetProperty("current").GetString()));
        }

        var transitionSettings = fixture.GetProperty("transitionSettings");
        foreach (var c in transitionSettings.GetProperty("modeSanitize").EnumerateArray())
        {
            string? input = c.GetProperty("input").ValueKind == JsonValueKind.String ? c.GetProperty("input").GetString() : null;
            Assert.Equal(c.GetProperty("expected").GetString(), MixAnalysis.SanitizeTransitionMode(input));
        }
        foreach (var c in transitionSettings.GetProperty("crossfadeSanitize").EnumerateArray())
        {
            double? input = c.GetProperty("input").ValueKind == JsonValueKind.Number ? c.GetProperty("input").GetDouble() : null;
            Assert.Equal(c.GetProperty("expected").GetDouble(), MixAnalysis.SanitizeCrossfadeSeconds(input));
        }
        foreach (var c in transitionSettings.GetProperty("smartDurationSanitize").EnumerateArray())
        {
            bool? input = c.GetProperty("input").ValueKind switch
            {
                JsonValueKind.True => true,
                JsonValueKind.False => false,
                _ => null,
            };
            Assert.Equal(c.GetProperty("expected").GetBoolean(), MixAnalysis.SanitizeSmartDuration(input));
        }
        Assert.Equal(MixAnalysis.DefaultSmartDuration, MixAnalysis.SanitizeSmartDuration(null));
        Assert.Equal(MixAnalysis.DefaultCrossfadeSeconds, MixAnalysis.SanitizeCrossfadeSeconds(double.NaN));
        Assert.Equal(MixAnalysis.DefaultCrossfadeSeconds, MixAnalysis.SanitizeCrossfadeSeconds(double.PositiveInfinity));
        Assert.Equal(MixAnalysis.DefaultCrossfadeSeconds, MixAnalysis.SanitizeCrossfadeSeconds(double.NegativeInfinity));
        Assert.Equal(MixAnalysis.MinCrossfadeSeconds, MixAnalysis.SanitizeCrossfadeSeconds(-5.0));

        var settings = Equalizer.Default();
        Assert.Equal("off", settings.TransitionMode);
        Assert.Equal(6.0, settings.CrossfadeSeconds);
        Assert.True(settings.SmartDuration);
        settings.TransitionMode = "automix";
        settings.CrossfadeSeconds = 8.3;
        settings.SmartDuration = false;
        var cloned = settings.Clone();
        Assert.Equal("automix", cloned.TransitionMode);
        Assert.Equal(8.3, cloned.CrossfadeSeconds);
        Assert.False(cloned.SmartDuration);
        var sanitized = Equalizer.Sanitize(cloned);
        Assert.Equal("automix", sanitized.TransitionMode);
        Assert.Equal(8.5, sanitized.CrossfadeSeconds);
        Assert.False(sanitized.SmartDuration);

        var invalid = Equalizer.Sanitize(new AudioEffectsSettings { TransitionMode = "invalid", CrossfadeSeconds = double.NaN });
        Assert.Equal("off", invalid.TransitionMode);
        Assert.Equal(6.0, invalid.CrossfadeSeconds);
        Assert.True(invalid.SmartDuration);
    }

    [Fact]
    public void HandlesPartialAnalysisAndCueEdgeCases()
    {
        Assert.Equal(0.5, MixAnalysis.TrackCompatibilityScore(null, null));
        double partial = MixAnalysis.TrackCompatibilityScore(
            new TrackMixAnalysis(120, 0, "bad", AnalyzedAt: 1),
            new TrackMixAnalysis(120, 0, "8A", AnalyzedAt: 1));
        Assert.True(Math.Abs(partial - (0.55 * 1.0 + 0.45 * 0.5)) <= 1e-9);

        var earlyCue = MixAnalysis.ComputeTransitionPlan(
            new TransitionTrackInput(200, new TrackMixAnalysis(120, 0, "8A", OutroStartMs: 175000, AnalyzedAt: 1)),
            new TransitionTrackInput(180, new TrackMixAnalysis(120, 0, "8A", IntroEndMs: 25000, AnalyzedAt: 1)),
            new TransitionOptions("automix", 8));
        Assert.Equal(171, earlyCue.OutgoingStartSec);
        Assert.Equal(4, earlyCue.DurationSec);
        Assert.Equal(0.0, earlyCue.IncomingStartSec);
    }

    [Fact]
    public void PreservesContractBackwardCompatibilityForTracksAndSnapshots()
    {
        var legacyTrackJson = """
        {
          "id": "t1", "title": "Tema", "artist": "Artista", "albumArtist": "Artista",
          "album": "Album", "albumId": "alb1", "duration": 200, "trackNumber": 1, "disc": 1,
          "year": 2026, "format": "flac", "artwork": null, "palette": [],
          "original": { "id": "a1", "mime": "audio/flac", "bytes": 1024, "hash": "h", "variant": "original" },
          "mobile": null, "conversion": "ready", "conversionError": null, "conversionProgress": 100,
          "favorite": false, "addedAt": 1
        }
        """;
        var legacyTrack = JsonSerializer.Deserialize<TrackInfo>(legacyTrackJson, Contracts.Json)!;
        Assert.Null(legacyTrack.MixAnalysis);
        Assert.Null(JsonSerializer.SerializeToNode(legacyTrack, Contracts.Json)!["mixAnalysis"]);

        var analyzedTrack = legacyTrack with { MixAnalysis = new TrackMixAnalysis(124, 150, "8A", 5000, 185000, 42) };
        var analyzedJson = JsonSerializer.SerializeToNode(analyzedTrack, Contracts.Json)!;
        Assert.Null(analyzedJson["mixAnalysis"]!["introPeakMs"]);
        Assert.Null(analyzedJson["mixAnalysis"]!["outroFadeStartMs"]);
        var roundTripped = JsonSerializer.Deserialize<TrackInfo>(analyzedJson.ToJsonString(), Contracts.Json)!;
        Assert.Equal(analyzedTrack.MixAnalysis, roundTripped.MixAnalysis);

        var contouredTrack = legacyTrack with { MixAnalysis = new TrackMixAnalysis(124, 150, "8A", 5000, 185000, 42, 14000, 178000) };
        var contouredRoundTripped = JsonSerializer.Deserialize<TrackInfo>(JsonSerializer.Serialize(contouredTrack, Contracts.Json), Contracts.Json)!;
        Assert.Equal(contouredTrack.MixAnalysis, contouredRoundTripped.MixAnalysis);

        var snapshotWithSmart = new PlaybackSnapshot(3, [new("local", "t1", QueueId: "q1")], 0, 12.5, "all", true, 0.8, ["q1"], "smart");
        var snapshotJson = JsonSerializer.SerializeToNode(snapshotWithSmart, Contracts.Json)!;
        Assert.Equal("smart", snapshotJson["shuffleMode"]!.GetValue<string>());
        var snapshotRestored = snapshotJson.Deserialize<PlaybackSnapshot>(Contracts.Json)!;
        Assert.Equal("smart", snapshotRestored.ShuffleMode);
        Assert.True(snapshotRestored.Shuffle);

        var legacySnapshot = JsonSerializer.Deserialize<PlaybackSnapshot>(
            """{"version":3,"queue":[{"source":"local","trackId":"t1","queueId":"q1"}],"index":0,"position":1,"repeat":"off","shuffle":true,"volume":0.5,"originalOrder":["q1"]}""",
            Contracts.Json)!;
        Assert.Null(legacySnapshot.ShuffleMode);
        Assert.Null(JsonSerializer.SerializeToNode(legacySnapshot, Contracts.Json)!["shuffleMode"]);
    }

    [Fact]
    public void SmartMixAndSmartNextRoundMatchContractBehavior()
    {
        var analyses = new Dictionary<string, TrackMixAnalysis>();
        var items = new List<PlaybackEntry>();
        for (int i = 0; i < 10; i++)
        {
            string id = $"cA-{i}";
            items.Add(new("local", id, QueueId: $"q-{id}"));
            analyses[id] = new TrackMixAnalysis(124 + (i % 2), 0, "8A", AnalyzedAt: 1);
        }
        for (int i = 0; i < 10; i++)
        {
            string id = $"cB-{i}";
            items.Add(new("local", id, QueueId: $"q-{id}"));
            analyses[id] = new TrackMixAnalysis(75, 0, "2B", AnalyzedAt: 1);
        }

        TrackMixAnalysis? AnalysisFor(PlaybackEntry entry) => entry.TrackId != null && analyses.TryGetValue(entry.TrackId, out var a) ? a : null;
        var anchor = AnalysisFor(items[0]);

        var first = CollectionQueue.SmartMix(items.Skip(1).ToArray(), AnalysisFor, anchor, Mulberry32(42));
        var second = CollectionQueue.SmartMix(items.Skip(1).ToArray(), AnalysisFor, anchor, Mulberry32(42));
        Assert.Equal(first, second);
        Assert.Equal(items.Skip(1).Select(e => e.QueueId).Order(), first.Select(e => e.QueueId).Order());
        Assert.All(first.Take(5), entry => Assert.StartsWith("cA-", entry.TrackId));

        bool jumpedEarly = Enumerable.Range(1, 20)
            .Select(seed => CollectionQueue.SmartMix(items.Skip(1).ToArray(), AnalysisFor, anchor, Mulberry32((uint)seed))[5])
            .Any(entry => entry.TrackId!.StartsWith("cB-", StringComparison.Ordinal));
        Assert.True(jumpedEarly);

        var withoutSeed = CollectionQueue.SmartMix(items, AnalysisFor, nextDouble: Mulberry32(7));
        Assert.Equal(items.Select(e => e.QueueId).Order(), withoutSeed.Select(e => e.QueueId).Order());

        // Anchored with null seedAnchor (e.g., YouTube/unanalyzed Current) must still run step 0..4 narrowly and widen at index 5.
        bool anchoredNullSeedStaysInClusterBeforeStep5 = Enumerable.Range(1, 20).All(seed =>
        {
            var res = CollectionQueue.SmartMix(items.Skip(1).ToArray(), AnalysisFor, seedAnchor: null, Mulberry32((uint)seed), hasAnchor: true);
            string headCluster = res[0].TrackId![..2];
            return res.Take(5).All(entry => entry.TrackId!.StartsWith(headCluster, StringComparison.Ordinal));
        });
        Assert.True(anchoredNullSeedStaysInClusterBeforeStep5);

        bool anchoredNullSeedJumpsAtStep5 = Enumerable.Range(1, 20).Any(seed =>
        {
            var res = CollectionQueue.SmartMix(items.Skip(1).ToArray(), AnalysisFor, seedAnchor: null, Mulberry32((uint)seed), hasAnchor: true);
            return res[5].TrackId![..2] != res[0].TrackId![..2];
        });
        Assert.True(anchoredNullSeedJumpsAtStep5);

        // Unanchored SmartMix matches shared/utils/queue.ts orderPending(..., -1, ..., 'smart') bit-for-bit on Mulberry32(7).
        Assert.Equal(
            CollectionQueue.SmartMix(items, AnalysisFor, seedAnchor: null, Mulberry32(7), hasAnchor: false),
            withoutSeed);

        var unanalyzed = CollectionQueue.SmartMix(items, _ => null, nextDouble: Mulberry32(11));
        Assert.Equal(items.Select(e => e.QueueId).Order(), unanalyzed.Select(e => e.QueueId).Order());

        var nextRound = CollectionQueue.SmartNextRound(items, e => e.QueueId, AnalysisFor, Mulberry32(99));
        Assert.Equal(items.Select(e => e.QueueId).Order(), nextRound.Select(e => e.QueueId).Order());
        Assert.NotEqual(items[^1].QueueId, nextRound[0].QueueId);

        Assert.Empty(CollectionQueue.SmartMix(Array.Empty<PlaybackEntry>(), AnalysisFor));
        Assert.Single(CollectionQueue.SmartMix(items.Take(1).ToArray(), AnalysisFor));
        Assert.Empty(CollectionQueue.SmartNextRound(Array.Empty<PlaybackEntry>(), e => e.QueueId, AnalysisFor));
        Assert.Single(CollectionQueue.SmartNextRound(items.Take(1).ToArray(), e => e.QueueId, AnalysisFor));
    }
}
