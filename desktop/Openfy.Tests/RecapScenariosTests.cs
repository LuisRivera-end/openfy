using System.Globalization;
using System.Text.Json;
using Openfy.Core;
using Xunit;

/// <summary>Edge cases pinned for every platform by recap-scenarios-contract.json and recap-bridge-contract.json.</summary>
public sealed class RecapScenariosTests
{
    private static JsonElement Fixture(string name) =>
        JsonSerializer.Deserialize<JsonElement>(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, name)));

    private static string[] Strings(JsonElement value, string name) =>
        value.GetProperty(name).EnumerateArray().Select(item => item.GetString()!).ToArray();

    public static TheoryData<string, string, bool> Calendar()
    {
        var data = new TheoryData<string, string, bool>();
        foreach (var row in Fixture("recap-scenarios-contract.json").GetProperty("calendar").EnumerateArray())
            data.Add(row.GetProperty("id").GetString()!, row.GetProperty("at").GetString()!, row.GetProperty("home").GetBoolean());
        return data;
    }

    [Theory, MemberData(nameof(Calendar))]
    public void OffersTheHomeCardOnTheSameDaysAsTheOtherPlatforms(string id, string at, bool home)
    {
        long now = DateTimeOffset.Parse(at, CultureInfo.InvariantCulture).ToUnixTimeMilliseconds();
        var period = new RecapPeriod(id, id.Length == 4 ? "year" : "month", false, 0, 0);
        Assert.Equal(home, RecapRules.IsHomePeriodEligible(period, now));
    }

    public static TheoryData<string> Scenarios()
    {
        var data = new TheoryData<string>();
        foreach (var row in Fixture("recap-scenarios-contract.json").GetProperty("scenarios").EnumerateArray())
            data.Add(row.GetProperty("name").GetString()!);
        return data;
    }

    [Theory, MemberData(nameof(Scenarios))]
    public void TellsTheSameStoriesForTheSummaryTheServerSends(string name)
    {
        var scenario = Fixture("recap-scenarios-contract.json").GetProperty("scenarios").EnumerateArray()
            .Single(row => row.GetProperty("name").GetString() == name);
        var expected = scenario.GetProperty("expected");
        RecapTrack Track(string key) => new(key, key, "", null, null, "local", 0, 1);
        RecapGroup Group(string value) => new(value, "", null, null, 0, 1, null);
        var discoveries = expected.GetProperty("discoveries");
        var highlight = expected.GetProperty("highlight");
        var hours = new int[24];
        foreach (var hour in expected.GetProperty("hours").EnumerateObject())
            hours[int.Parse(hour.Name, CultureInfo.InvariantCulture)] = hour.Value.GetInt32();
        string id = scenario.GetProperty("periodId").GetString()!;
        var summary = new RecapSummary(
            1, id, id.Length == 4 ? "year" : "month", expected.GetProperty("from").GetString()!, expected.GetProperty("to").GetString()!,
            "America/Mexico_City", expected.GetProperty("partial").GetBoolean(), expected.GetProperty("dataFrom").GetString(),
            expected.GetProperty("totals").Deserialize<RecapTotals>(Contracts.Json)!,
            new RecapTop(
                Strings(expected, "tracks").Select(Track).ToArray(), Strings(expected, "artists").Select(Group).ToArray(),
                expected.GetProperty("albums").EnumerateArray().Select(album => Group(album.GetProperty("name").GetString()!)).ToArray(),
                Strings(expected, "genres").Select(genre => new RecapGenre(genre, 1)).ToArray()),
            new RecapHabits(
                hours, expected.GetProperty("weekdays").Deserialize<long[]>()!,
                expected.GetProperty("favoriteHour").Deserialize<int?>(), expected.GetProperty("favoriteWeekday").Deserialize<int?>(),
                expected.GetProperty("longestStreak").Deserialize<RecapStreak>(Contracts.Json),
                expected.GetProperty("biggestDay").Deserialize<RecapBiggestDay>(Contracts.Json)),
            new RecapDiscoveries(
                discoveries.GetProperty("newTracks").GetInt32(), discoveries.GetProperty("newArtists").GetInt32(),
                Strings(discoveries, "topNew").Select(Track).ToArray()),
            Highlight: highlight.ValueKind == JsonValueKind.Null ? null : new RecapHighlight(
                highlight.GetProperty("kind").GetString()!, Track(highlight.GetProperty("track").GetString()!),
                highlight.GetProperty("plays").GetInt32(), highlight.GetProperty("previousPlays").GetInt32(),
                highlight.GetProperty("from").GetString()!, highlight.GetProperty("to").GetString()!));

        Assert.Equal(Strings(expected, "slides"), RecapRules.BuildStorySlides(summary).Select(slide => slide.Id));
    }

    public static TheoryData<string, string> InvalidPlayerMessages()
    {
        var data = new TheoryData<string, string>();
        foreach (var row in Fixture("recap-bridge-contract.json").GetProperty("invalidPlayerToHost").EnumerateArray())
            data.Add(row.GetProperty("name").GetString()!, row.GetProperty("message").GetString()!);
        return data;
    }

    [Theory, MemberData(nameof(InvalidPlayerMessages))]
    public void IgnoresAMalformedPlayerMessageInsteadOfThrowing(string name, string message)
    {
        Assert.False(RecapBridge.TryParsePlayerMessage(message, out var parsed), name);
        Assert.Null(parsed);
    }

    [Fact]
    public void AcceptsAChunkUpToTheSharedLimitOnly()
    {
        int limit = Fixture("recap-bridge-contract.json").GetProperty("maxChunkBase64").GetInt32();
        string Chunk(int length) =>
            $$"""{"protocol":1,"type":"shareChunk","requestId":"1-0","filename":"a.gif","offset":0,"last":false,"base64":"{{new string('A', length)}}"}""";
        Assert.True(RecapBridge.TryParsePlayerMessage(Chunk(limit), out _));
        Assert.False(RecapBridge.TryParsePlayerMessage(Chunk(limit + 4), out _));
    }
}
