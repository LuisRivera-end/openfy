using System.Text.Json.Serialization;

namespace Openfy.Core;

public enum SyncOrder { Newer, Older, Equal, Concurrent }

public sealed record SyncStamp(
    [property: JsonPropertyName("clock")] IReadOnlyDictionary<string, long> Clock,
    [property: JsonPropertyName("editedAt")] long EditedAt,
    [property: JsonPropertyName("by")] string By)
{
    public SyncOrder Compare(SyncStamp other)
    {
        bool greater = false, less = false;
        foreach (var key in Clock.Keys.Union(other.Clock.Keys, StringComparer.Ordinal))
        {
            long a = Clock.GetValueOrDefault(key), b = other.Clock.GetValueOrDefault(key);
            greater |= a > b;
            less |= a < b;
        }
        return (greater, less) switch
        {
            (true, true) => SyncOrder.Concurrent,
            (true, false) => SyncOrder.Newer,
            (false, true) => SyncOrder.Older,
            _ => SyncOrder.Equal
        };
    }

    public SyncStamp Merged(SyncStamp other, IReadOnlySet<string>? revoked = null)
    {
        var winner = EditedAt > other.EditedAt || (EditedAt == other.EditedAt && string.CompareOrdinal(By, other.By) > 0)
            ? this : other;
        var clock = Clock.Keys.Union(other.Clock.Keys, StringComparer.Ordinal)
            .OrderByDescending(key => key == winner.By).ThenBy(key => revoked?.Contains(key) == true)
            .ThenBy(key => key, StringComparer.Ordinal).Take(32)
            .ToDictionary(key => key, key => Math.Max(Clock.GetValueOrDefault(key), other.Clock.GetValueOrDefault(key)));
        return winner with { Clock = clock };
    }
}
