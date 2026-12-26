using System.Text.Json;
using Openfy.Core;
using Xunit;

namespace Openfy.Tests;

public class SyncStampTests
{
    [Fact]
    public void SharedClockVectors()
    {
        using var fixture = JsonDocument.Parse(File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "openfy-link-contract.json")));
        foreach (var item in fixture.RootElement.GetProperty("clocks").EnumerateArray())
        {
            var a = item.GetProperty("left").Deserialize<SyncStamp>()!;
            var b = item.GetProperty("right").Deserialize<SyncStamp>()!;
            var expected = item.GetProperty("merged").Deserialize<SyncStamp>()!;
            Assert.Equal(item.GetProperty("order").GetString(), a.Compare(b).ToString().ToLowerInvariant());
            var actual = a.Merged(b);
            Assert.Equal(expected.By, actual.By);
            Assert.Equal(expected.EditedAt, actual.EditedAt);
            Assert.Equal(expected.Clock.OrderBy(p => p.Key), actual.Clock.OrderBy(p => p.Key));
        }
    }

    [Fact]
    public void EvictsRevokedDevicesFirst()
    {
        var a = new SyncStamp(Enumerable.Range(0, 32).ToDictionary(i => i.ToString(), _ => 1L), 1, "1");
        var b = new SyncStamp(new Dictionary<string, long> { ["z"] = 2 }, 2, "z");
        var result = a.Merged(b, new HashSet<string> { "0" });
        Assert.Equal(32, result.Clock.Count);
        Assert.DoesNotContain("0", result.Clock.Keys);
        Assert.Equal(2, result.Clock["z"]);
    }
}
