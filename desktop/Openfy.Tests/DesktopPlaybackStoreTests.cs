using System.Text.Json;
using Openfy.Core;
using Xunit;

namespace Openfy.Tests;

public class DesktopPlaybackStoreTests : IDisposable
{
    private readonly DirectoryInfo directory = Directory.CreateTempSubdirectory("openfy-playback-");
    public void Dispose() => directory.Delete(recursive: true);

    [Fact]
    public async Task PositionUpdatesLeaveTheQueueIntactAndExpireOnTheNextSave()
    {
        var store = new AtomicStore(directory.FullName);
        var playback = new DesktopPlaybackStore(store);
        var queue = Enumerable.Range(0, 500).Select(i => new PlaybackEntry("local", $"track-{i}", QueueId: $"id-{i}")).ToList();
        var snapshot = new PlaybackSnapshot(3, queue, 130, 12, "all", false, .75);
        await playback.SaveAsync(snapshot);
        var original = await store.ReadAsync<JsonElement>("playback");
        await playback.CheckpointAsync(16);
        await playback.CheckpointAsync(26.25);
        var saved = await store.ReadAsync<JsonElement>("playback");
        Assert.Equal(original.GetRawText(), saved.GetRawText());
        Assert.True(new FileInfo(Path.Combine(store.Root, "playback-position.json")).Length < 128);
        var restarted = new DesktopPlaybackStore(store);
        var restored = await restarted.ReadAsync(saved, default);
        Assert.Equal(26.25, restored.Position);
        Assert.Equal(queue, restored.Queue);
        Assert.Equal(130, restored.Index);
        await playback.SaveAsync(snapshot with { Position = 3 });
        Assert.Equal(3, (await restarted.ReadAsync(await store.ReadAsync<JsonElement>("playback"), default)).Position);
    }

    [Fact]
    public async Task OldSnapshotsAndDamagedCheckpointsKeepTheOriginalPosition()
    {
        var store = new AtomicStore(directory.FullName);
        var playback = new DesktopPlaybackStore(store);
        var snapshot = PlaybackSnapshot.Empty with { Position = 9 };
        await playback.SaveAsync(snapshot);
        var saved = await store.ReadAsync<JsonElement>("playback");
        Assert.Equal(9, (await playback.ReadAsync(saved, default)).Position);
        await playback.CheckpointAsync(38);
        Assert.Equal(9, (await playback.ReadAsync(JsonSerializer.SerializeToElement(snapshot, Contracts.Json), default)).Position);
        await File.WriteAllTextAsync(Path.Combine(store.Root, "playback-position.json"), "{");
        Assert.Equal(9, (await playback.ReadAsync(saved, default)).Position);
    }
}
