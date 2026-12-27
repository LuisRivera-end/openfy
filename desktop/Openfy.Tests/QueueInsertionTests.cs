using System.Text.Json;
using Openfy.Core;
using Xunit;

/// <summary>Where "Add to queue" places a song, mirroring the PWA and Android rules.</summary>
public sealed class QueueInsertionTests
{
    [Fact]
    public void UnknownValuesMeanEnd()
    {
        Assert.Equal("next", QueueInsertion.Normalize("next"));
        Assert.Equal("end", QueueInsertion.Normalize("end"));
        Assert.Equal("end", QueueInsertion.Normalize(null));
        Assert.Equal("end", QueueInsertion.Normalize("other"));
    }

    [Fact]
    public void EndAppendsAfterEverything() => Assert.Equal(5, QueueInsertion.Index("end", 1, 5, _ => false));

    [Fact]
    public void NextGoesRightAfterTheCurrentSong() => Assert.Equal(2, QueueInsertion.Index("next", 1, 5, _ => false));

    [Fact]
    public void NextKeepsTheOrderOfPreviousManualAdditions() => Assert.Equal(4, QueueInsertion.Index("next", 1, 6, i => i is 2 or 3));

    [Fact]
    public void NextFallsBackToTheEndWithoutACurrentSong()
    {
        Assert.Equal(0, QueueInsertion.Index("next", -1, 0, _ => false));
        Assert.Equal(3, QueueInsertion.Index("next", 7, 3, _ => false));
    }

    [Fact]
    public void SettingsRoundTripAndDefaultToEnd()
    {
        Assert.Equal("end", new DesktopSettings().QueuePosition);
        var settings = JsonSerializer.Deserialize<DesktopSettings>("{\"QueuePosition\":\"next\"}")!;
        Assert.Equal("next", settings.QueuePosition);
        Assert.Equal("end", JsonSerializer.Deserialize<DesktopSettings>("{\"QueuePosition\":\"bogus\"}")!.QueuePosition);
        Assert.Equal("end", JsonSerializer.Deserialize<DesktopSettings>("{\"QueuePosition\":3}")!.QueuePosition);
    }

    [Fact]
    public void NextBlocksStayOrderedEvenWhenFirstBlockReachedTheEnd()
    {
        var queue = new List<(string Id, bool Manual)> { ("current", false) };
        void Add(string position, params string[] ids)
        {
            var (start, manual) = QueueInsertion.Block(position, 0, queue.Count, i => queue[i].Manual);
            queue.InsertRange(start, ids.Select(id => (id, manual)));
        }
        Add("next", "a", "b");
        Add("end", "tail1", "tail2");
        Add("next", "c", "d");
        Add("next", "e");
        Assert.Equal(["current", "a", "b", "c", "d", "e", "tail1", "tail2"], queue.Select(item => item.Id));
    }
}
