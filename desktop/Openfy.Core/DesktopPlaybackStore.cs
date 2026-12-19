using System.Text.Json;

namespace Openfy.Core;

/// <summary>Keep the desktop resume point small without changing exported playback snapshots.</summary>
public sealed class DesktopPlaybackStore(AtomicStore store)
{
    // A new generation on every full save also invalidates older seeks within the same queue entry.
    private sealed record LocalSnapshot : PlaybackSnapshot
    {
        public LocalSnapshot(PlaybackSnapshot source) : base(source) { }
        public Guid SnapshotId { get; } = Guid.NewGuid();
    }
    private sealed record ResumePoint(Guid SnapshotId, double Position);
    private Guid current;

    public async Task SaveAsync(PlaybackSnapshot snapshot)
    {
        var local = new LocalSnapshot(snapshot);
        await store.WriteAsync("playback", local);
        current = local.SnapshotId;
    }

    public Task CheckpointAsync(double position) =>
        store.WriteAsync("playback-position", new ResumePoint(current, position));

    public async Task<PlaybackSnapshot> ReadAsync(JsonElement json, CancellationToken cancellation)
    {
        var snapshot = json.Deserialize<PlaybackSnapshot>(Contracts.Json)!;
        if (!json.TryGetProperty("snapshotId", out var id) || id.ValueKind != JsonValueKind.String
            || !id.TryGetGuid(out var generation) || generation == Guid.Empty) return snapshot;

        var point = await store.ReadAsync<ResumePoint>("playback-position", cancellation);
        return point != null && point.SnapshotId == generation && double.IsFinite(point.Position) && point.Position >= 0
            ? snapshot with { Position = point.Position }
            : snapshot;
    }
}
