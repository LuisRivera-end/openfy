using System.Text.Json;
using Openfy.Core;
using Xunit;

namespace Openfy.Tests;

public sealed class VideoScrollTests
{
    private const double Tolerance = 1e-9;

    private static JsonElement Fixture() => JsonSerializer.Deserialize<JsonElement>(
        File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "video-scroll-contract.json")));

    private static double ReadDoubleOrNaN(JsonElement element)
        => element.ValueKind == JsonValueKind.String && element.GetString() == "NaN"
            ? double.NaN
            : element.GetDouble();

    [Fact]
    public void MatchesPinnedConstants()
    {
        var constants = Fixture().GetProperty("constants");
        Assert.True(
            Math.Abs(VideoScroll.RevealThresholdRatio - constants.GetProperty("revealThresholdRatio").GetDouble()) <= Tolerance,
            "revealThresholdRatio");
        Assert.Equal(constants.GetProperty("revealMinPx").GetInt32(), VideoScroll.RevealMinPx);
        Assert.True(
            Math.Abs(VideoScroll.RevealTargetRatio - constants.GetProperty("revealTargetRatio").GetDouble()) <= Tolerance,
            "revealTargetRatio");
        Assert.Equal(constants.GetProperty("twoColumnMinWidth").GetInt32(), VideoScroll.TwoColumnMinWidth);
        Assert.Equal(constants.GetProperty("threeColumnMinWidth").GetInt32(), VideoScroll.ThreeColumnMinWidth);
    }

    [Fact]
    public void ComputesNormalizedScrollProgress()
    {
        foreach (var entry in Fixture().GetProperty("progress").EnumerateArray())
        {
            string name = entry.GetProperty("name").GetString()!;
            double scrollOffset = ReadDoubleOrNaN(entry.GetProperty("scrollOffset"));
            double viewportHeight = ReadDoubleOrNaN(entry.GetProperty("viewportHeight"));
            double expected = entry.GetProperty("expected").GetDouble();

            double actual = VideoScroll.Progress(scrollOffset, viewportHeight);
            Assert.True(Math.Abs(actual - expected) <= Tolerance, $"{name}: expected {expected}, got {actual}");
        }
    }

    [Fact]
    public void ComputesRevealThreshold()
    {
        foreach (var entry in Fixture().GetProperty("revealThreshold").EnumerateArray())
        {
            string name = entry.GetProperty("name").GetString()!;
            double viewportHeight = ReadDoubleOrNaN(entry.GetProperty("viewportHeight"));
            int expected = entry.GetProperty("expected").GetInt32();

            int actual = VideoScroll.RevealThreshold(viewportHeight);
            Assert.Equal(expected, actual);
        }
    }

    [Fact]
    public void EvaluatesIsRevealed()
    {
        foreach (var entry in Fixture().GetProperty("isRevealed").EnumerateArray())
        {
            string name = entry.GetProperty("name").GetString()!;
            double scrollOffset = ReadDoubleOrNaN(entry.GetProperty("scrollOffset"));
            double viewportHeight = ReadDoubleOrNaN(entry.GetProperty("viewportHeight"));
            bool expected = entry.GetProperty("expected").GetBoolean();

            bool actual = VideoScroll.IsRevealed(scrollOffset, viewportHeight);
            Assert.True(expected == actual, $"{name}: expected {expected}, got {actual}");
        }
    }

    [Fact]
    public void ComputesRevealOffset()
    {
        foreach (var entry in Fixture().GetProperty("revealOffset").EnumerateArray())
        {
            string name = entry.GetProperty("name").GetString()!;
            double viewportHeight = ReadDoubleOrNaN(entry.GetProperty("viewportHeight"));
            int expected = entry.GetProperty("expected").GetInt32();

            int actual = VideoScroll.RevealOffset(viewportHeight);
            Assert.True(expected == actual, $"{name}: expected {expected}, got {actual}");
        }
    }

    [Fact]
    public void ComputesToggleTarget()
    {
        foreach (var entry in Fixture().GetProperty("toggleTarget").EnumerateArray())
        {
            string name = entry.GetProperty("name").GetString()!;
            double scrollOffset = ReadDoubleOrNaN(entry.GetProperty("scrollOffset"));
            double viewportHeight = ReadDoubleOrNaN(entry.GetProperty("viewportHeight"));
            int expected = entry.GetProperty("expected").GetInt32();

            int actual = VideoScroll.ToggleTarget(scrollOffset, viewportHeight);
            Assert.True(expected == actual, $"{name}: expected {expected}, got {actual}");
        }
    }

    [Fact]
    public void ComputesResponsiveGridColumns()
    {
        foreach (var entry in Fixture().GetProperty("gridColumns").EnumerateArray())
        {
            string name = entry.GetProperty("name").GetString()!;
            double containerWidth = ReadDoubleOrNaN(entry.GetProperty("containerWidth"));
            int expected = entry.GetProperty("expected").GetInt32();

            int actual = VideoScroll.GridColumns(containerWidth);
            Assert.True(expected == actual, $"{name}: expected {expected}, got {actual}");
        }
    }

    [Fact]
    public void QueueSignatureIsStableForIdenticalInputs()
    {
        string first = VideoScroll.QueueSignature(3, ["q1|Song A", "q2|Song B"]);
        string second = VideoScroll.QueueSignature(3, ["q1|Song A", "q2|Song B"]);
        Assert.Equal(first, second);
    }

    [Fact]
    public void QueueSignatureChangesWhenColumnCountChanges()
    {
        string twoCols = VideoScroll.QueueSignature(2, ["q1|Song A", "q2|Song B"]);
        string threeCols = VideoScroll.QueueSignature(3, ["q1|Song A", "q2|Song B"]);
        Assert.NotEqual(twoCols, threeCols);
    }

    [Fact]
    public void QueueSignatureChangesWhenRowsAreReordered()
    {
        string original = VideoScroll.QueueSignature(3, ["q1|Song A", "q2|Song B"]);
        string reordered = VideoScroll.QueueSignature(3, ["q2|Song B", "q1|Song A"]);
        Assert.NotEqual(original, reordered);
    }

    [Fact]
    public void QueueSignatureChangesWhenRowKeyChanges()
    {
        string before = VideoScroll.QueueSignature(3, ["q1|Song A|thumb1", "q2|Song B|"]);
        string after = VideoScroll.QueueSignature(3, ["q1|Song A|thumb1", "q2|Song B|thumb2"]);
        Assert.NotEqual(before, after);
    }

    [Fact]
    public void QueueSignatureIsStableForEmptyList()
    {
        string first = VideoScroll.QueueSignature(3, []);
        string second = VideoScroll.QueueSignature(3, Array.Empty<string>());
        Assert.Equal(first, second);
        Assert.NotEqual(first, VideoScroll.QueueSignature(2, []));
    }

    [Fact]
    public void QueueSignatureAvoidsBoundaryAmbiguity()
    {
        string left = VideoScroll.QueueSignature(3, ["a", "bc"]);
        string right = VideoScroll.QueueSignature(3, ["ab", "c"]);
        Assert.NotEqual(left, right);

        string withSepLeft = VideoScroll.QueueSignature(3, ["a\u001fb", "c"]);
        string withSepRight = VideoScroll.QueueSignature(3, ["a", "b\u001fc"]);
        Assert.NotEqual(withSepLeft, withSepRight);
    }

    [Fact]
    public void PlanQueueReuseReusesTailOnShiftByOne()
    {
        var initial = VideoScroll.PlanQueueReuse([], ["q1|A", "q2|B", "q3|C"]);
        Assert.Empty(initial.KeptKeys);
        Assert.Empty(initial.RemovedKeys);
        Assert.Equal(3, initial.AddedKeys.Count);
        Assert.Equal(initial.OrderedKeys, initial.AddedKeys);

        var shifted = VideoScroll.PlanQueueReuse(initial.OrderedKeys, ["q2|B", "q3|C", "q4|D"]);
        Assert.Equal([initial.OrderedKeys[1], initial.OrderedKeys[2]], shifted.KeptKeys);
        Assert.Equal([initial.OrderedKeys[0]], shifted.RemovedKeys);
        Assert.Single(shifted.AddedKeys);
        Assert.Equal(shifted.AddedKeys[0], shifted.OrderedKeys[2]);
        Assert.Equal(3, shifted.OrderedKeys.Count);
    }

    [Fact]
    public void PlanQueueReuseDisambiguatesDuplicateKeysWithoutCollision()
    {
        var initial = VideoScroll.PlanQueueReuse([], ["same", "other", "same"]);
        Assert.Equal(3, initial.OrderedKeys.Count);
        Assert.Equal(3, initial.OrderedKeys.Distinct(StringComparer.Ordinal).Count());
        Assert.NotEqual(initial.OrderedKeys[0], initial.OrderedKeys[2]);

        var next = VideoScroll.PlanQueueReuse(initial.OrderedKeys, ["other", "same", "same", "same"]);
        Assert.Equal(4, next.OrderedKeys.Count);
        Assert.Equal(4, next.OrderedKeys.Distinct(StringComparer.Ordinal).Count());
        Assert.Equal(3, next.KeptKeys.Count);
        Assert.Single(next.AddedKeys);
        Assert.Empty(next.RemovedKeys);

        var reduced = VideoScroll.PlanQueueReuse(next.OrderedKeys, ["other", "same"]);
        Assert.Equal(2, reduced.KeptKeys.Count);
        Assert.Empty(reduced.AddedKeys);
        Assert.Equal(2, reduced.RemovedKeys.Count);
    }

    [Fact]
    public void PlanQueueReuseKeepsAllCardsOnReorder()
    {
        var initial = VideoScroll.PlanQueueReuse([], ["q1|A", "q2|B", "q3|C"]);
        var reordered = VideoScroll.PlanQueueReuse(initial.OrderedKeys, ["q3|C", "q1|A", "q2|B"]);

        Assert.Equal([initial.OrderedKeys[2], initial.OrderedKeys[0], initial.OrderedKeys[1]], reordered.OrderedKeys);
        Assert.Equal(reordered.OrderedKeys, reordered.KeptKeys);
        Assert.Empty(reordered.AddedKeys);
        Assert.Empty(reordered.RemovedKeys);
    }

    [Fact]
    public void PlanQueueReuseHandlesEmptyTransitions()
    {
        var empty = VideoScroll.PlanQueueReuse([], []);
        Assert.Empty(empty.OrderedKeys);
        Assert.Empty(empty.KeptKeys);
        Assert.Empty(empty.AddedKeys);
        Assert.Empty(empty.RemovedKeys);

        var populated = VideoScroll.PlanQueueReuse(empty.OrderedKeys, ["q1|A", "q2|B"]);
        var cleared = VideoScroll.PlanQueueReuse(populated.OrderedKeys, []);
        Assert.Empty(cleared.OrderedKeys);
        Assert.Empty(cleared.KeptKeys);
        Assert.Empty(cleared.AddedKeys);
        Assert.Equal(populated.OrderedKeys, cleared.RemovedKeys);
    }

    [Fact]
    public void TargetRealizedCountBatchesAndCapsCleanly()
    {
        Assert.Equal(0, VideoScroll.TargetRealizedCount(0, 0));
        Assert.Equal(0, VideoScroll.TargetRealizedCount(0, 48));
        Assert.Equal(10, VideoScroll.TargetRealizedCount(10, 0));
        Assert.Equal(24, VideoScroll.TargetRealizedCount(378, 0));
        Assert.Equal(48, VideoScroll.TargetRealizedCount(378, 48));
        Assert.Equal(48, VideoScroll.TargetRealizedCount(377, 48));
        Assert.Equal(30, VideoScroll.TargetRealizedCount(30, 48));
    }

    [Fact]
    public void ShouldRealizeMoreTriggersWithinPrefetchThreshold()
    {
        // Viewport = 800, threshold = 1.5 * 800 = 1200, scrollableHeight = 2500.
        Assert.False(VideoScroll.ShouldRealizeMore(0, 2500, 800));
        Assert.False(VideoScroll.ShouldRealizeMore(1299, 2500, 800));
        Assert.True(VideoScroll.ShouldRealizeMore(1300, 2500, 800));
        Assert.True(VideoScroll.ShouldRealizeMore(2500, 2500, 800));
        Assert.False(VideoScroll.ShouldRealizeMore(100, 0, 800));
        Assert.False(VideoScroll.ShouldRealizeMore(double.NaN, 2500, 800));
        Assert.False(VideoScroll.ShouldRealizeMore(1500, 2500, 0));
    }
}
