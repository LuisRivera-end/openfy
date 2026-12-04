using System.Text.Json;
using Openfy.Core;
using Xunit;

public sealed class ReleaseNotesTests
{
    [Fact]
    public void SelectsTheReleasesSinceTheLastSeenVersionLikeThePwa()
    {
        var fixture = JsonSerializer.Deserialize<JsonElement>(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "release-notes-contract.json")));
        var releases = fixture.GetProperty("releases").EnumerateArray().Select(item => item.GetString()!).ToArray();
        foreach (var example in fixture.GetProperty("cases").EnumerateArray())
        {
            string? lastSeen = example.GetProperty("lastSeen").ValueKind == JsonValueKind.Null ? null : example.GetProperty("lastSeen").GetString();
            var expected = example.GetProperty("expected").EnumerateArray().Select(item => item.GetString()!).ToArray();
            var actual = ReleaseNotes.Since(releases, version => version, lastSeen, example.GetProperty("current").GetString()!);
            Assert.True(expected.SequenceEqual(actual), $"{example.GetProperty("name").GetString()}: {string.Join(", ", actual)}");
        }
    }

    [Fact]
    public void PicksTheIntroLikeThePwa()
    {
        var fixture = JsonSerializer.Deserialize<JsonElement>(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "release-notes-contract.json")));
        var intros = fixture.GetProperty("intros").EnumerateObject().ToDictionary(p => p.Name, p => p.Value.GetString());
        var releases = fixture.GetProperty("releases").EnumerateArray().Select(item => item.GetString()!).ToArray();
        foreach (var example in fixture.GetProperty("introCases").EnumerateArray())
        {
            string? lastSeen = example.GetProperty("lastSeen").ValueKind == JsonValueKind.Null ? null : example.GetProperty("lastSeen").GetString();
            string? expected = example.GetProperty("expected").ValueKind == JsonValueKind.Null ? null : example.GetProperty("expected").GetString();
            Assert.True(expected == ReleaseNotes.IntroFor(releases, v => v, v => intros.GetValueOrDefault(v), lastSeen, example.GetProperty("current").GetString()!), example.GetProperty("name").GetString());
        }
        Assert.Equal("colorful", ReleaseNotes.Bundled.First(r => r.Version == "0.9.0").Intro);
        foreach (var example in fixture.GetProperty("historyIntroCases").EnumerateArray())
        {
            string? expected = example.GetProperty("expected").ValueKind == JsonValueKind.Null ? null : example.GetProperty("expected").GetString();
            Assert.True(expected == ReleaseNotes.HistoryIntroFor(releases, v => v, v => intros.GetValueOrDefault(v), example.GetProperty("current").GetString()!), example.GetProperty("name").GetString());
        }
    }

    [Fact]
    public void EmbedsTheNotesOfTheRunningVersion()
    {
        Assert.NotEmpty(ReleaseNotes.Bundled);
        var current = ReleaseNotes.Since(ReleaseNotes.Bundled, null, ReleaseInfo.Current.Version);
        Assert.Single(current);
        Assert.All(current[0].Items, item => Assert.True(ReleaseNotes.Labels.ContainsKey(item.Type) && item.Text.Length > 0));
        Assert.Equal("14 de noviembre de 2026", ReleaseNotes.FormatDate("2026-11-14"));
    }
}
