using System.Globalization;
using System.Text.Json;
using Openfy.Core;
using Xunit;

public sealed class RecapTests
{
    private static RecapSummary LoadContractExpected()
    {
        var fixture = JsonSerializer.Deserialize<JsonElement>(
            File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "recap-contract.json")));
        return fixture.GetProperty("expected").Deserialize<RecapSummary>(Contracts.Json)!;
    }

    private static long MexicoNoonMs(string isoDay) =>
        DateTimeOffset.Parse($"{isoDay}T12:00:00-06:00", CultureInfo.InvariantCulture).ToUnixTimeMilliseconds();

    [Fact]
    public void DeserializesContractFixtureAndTrackKeys()
    {
        var expected = LoadContractExpected();
        Assert.Equal(1, expected.Version);
        Assert.Equal("2026-11", expected.PeriodId);
        Assert.Equal("month", expected.Kind);
        Assert.Equal("2026-11-01", expected.From);
        Assert.Equal("2026-11-30", expected.To);
        Assert.Equal("America/Mexico_City", expected.Timezone);
        Assert.False(expected.Partial);
        Assert.Equal("2026-10-20", expected.DataFrom);
        Assert.Equal(new RecapTotals(3260000, 6, 6, 3, 7), expected.Totals);

        Assert.Equal(["Cometa", "Brisa", "Alba", "Duna", "Eco"], expected.Top.Tracks.Select(t => t.Title).ToArray());
        Assert.Equal(
            [("Luz Norte", "UCLuzNorteLuzNorteLuzNor", "youtube:ccccccccccc"),
             ("Rayo", "UCRayoRayoRayoRayoRayoRa", "youtube:ccccccccccc"),
             ("Sal", "UCSalSalSalSalSalSalSalS", "youtube:eeeeeeeeeee")],
            expected.Top.Artists.Select(a => (a.Name, a.Id, a.TrackKey)).ToArray());
        Assert.Equal(
            [("Órbita", "youtube:ccccccccccc"), ("Mareas", "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")],
            expected.Top.Albums.Select(a => (a.Name, a.TrackKey)).ToArray());
        Assert.Equal(["Electrónica", "Pop", "Indie"], expected.Top.Genres.Select(g => g.Name).ToArray());

        Assert.Equal(20, expected.Habits.FavoriteHour);
        Assert.Equal(3, expected.Habits.FavoriteWeekday);
        Assert.Equal(new RecapStreak(3, "2026-11-10", "2026-11-12"), expected.Habits.LongestStreak);
        Assert.Equal(new RecapBiggestDay("2026-11-11", 1100000), expected.Habits.BiggestDay);
        Assert.Equal(5, expected.Discoveries.NewTracks);
        Assert.Equal(2, expected.Discoveries.NewArtists);
        Assert.Equal(["Cometa", "Brisa", "Duna"], expected.Discoveries.TopNew.Select(t => t.Title).ToArray());
    }

    [Fact]
    public void OffersAnnualSeasonOnlyFromDecember1ThroughDecember31InMexicoCity()
    {
        var season = new RecapPeriod("2026", "year", false, 0, 0);
        Assert.False(RecapRules.IsHomePeriodEligible(season, MexicoNoonMs("2026-11-30")));
        Assert.True(RecapRules.IsHomePeriodEligible(season, MexicoNoonMs("2026-12-01")));
        Assert.True(RecapRules.IsHomePeriodEligible(season, MexicoNoonMs("2026-12-31")));
        Assert.False(RecapRules.IsHomePeriodEligible(season, MexicoNoonMs("2027-01-01")));

        // Boundary near Mexico City midnight (UTC-6): 2026-12-01T05:59:59Z is still 2026-11-30 23:59:59 local.
        long beforeLocalMidnight = DateTimeOffset.Parse("2026-12-01T05:59:59Z", CultureInfo.InvariantCulture).ToUnixTimeMilliseconds();
        long atLocalMidnight = DateTimeOffset.Parse("2026-12-01T06:00:00Z", CultureInfo.InvariantCulture).ToUnixTimeMilliseconds();
        Assert.False(RecapRules.IsHomePeriodEligible(season, beforeLocalMidnight));
        Assert.True(RecapRules.IsHomePeriodEligible(season, atLocalMidnight));
    }

    [Fact]
    public void NeverOffersMonthlyPeriodsOnTheHomeCard()
    {
        Assert.False(RecapRules.IsHomePeriodEligible(new RecapPeriod("2026-12", "month", false, 0, 0), MexicoNoonMs("2026-12-15")));
        Assert.False(RecapRules.IsHomePeriodEligible(new RecapPeriod("2026-11", "month", false, 0, 0), MexicoNoonMs("2026-12-01")));
    }

    [Fact]
    public void OrdersStorySlidesAssignsTrackKeysAndOmitsDiscoveriesOnFirstPeriod()
    {
        var summary = LoadContractExpected();
        // When dataFrom < from, discoveries appear before summary.
        Assert.Equal(
            ["intro", "minutes", "topTrack", "topTracks", "topArtist", "topArtists", "topAlbum", "topAlbums",
             "topGenres", "hour", "weekday", "streak", "discoveries", "summary"],
            RecapRules.BuildStorySlides(summary).Select(s => s.Id).ToArray());

        // When dataFrom >= from (first history period), discoveries are omitted.
        var firstPeriod = summary with { PeriodId = "2026", Kind = "year", From = "2025-12-01", To = "2026-12-23", DataFrom = "2026-10-20" };
        var slides = RecapRules.BuildStorySlides(firstPeriod);
        Assert.Equal(
            ["intro", "minutes", "topTrack", "topTracks", "topArtist", "topArtists", "topAlbum", "topAlbums",
             "topGenres", "hour", "weekday", "streak", "summary"],
            slides.Select(s => s.Id).ToArray());

        // No artist or album rankings drops those slides.
        var noGroups = firstPeriod with { Top = firstPeriod.Top with { Artists = [], Albums = [] } };
        var noGroupIds = RecapRules.BuildStorySlides(noGroups).Select(s => s.Id).ToArray();
        foreach (string omitted in new[] { "topArtist", "topArtists", "topAlbum", "topAlbums" })
            Assert.DoesNotContain(omitted, noGroupIds);

        // Track keys & dwell times match recap-format.ts.
        var byId = slides.ToDictionary(s => s.Id);
        string lead = firstPeriod.Top.Tracks[0].Key;
        Assert.Equal(lead, byId["intro"].TrackKey);
        Assert.Equal(lead, byId["minutes"].TrackKey);
        Assert.Equal(lead, byId["topTrack"].TrackKey);
        Assert.Equal(lead, byId["topTracks"].TrackKey);
        Assert.Equal(firstPeriod.Top.Artists[0].TrackKey, byId["topArtist"].TrackKey);
        Assert.Equal(firstPeriod.Top.Artists[0].TrackKey, byId["topArtists"].TrackKey);
        Assert.Equal(firstPeriod.Top.Albums[0].TrackKey, byId["topAlbum"].TrackKey);
        Assert.Equal(firstPeriod.Top.Albums[0].TrackKey, byId["topAlbums"].TrackKey);
        Assert.Equal(lead, byId["summary"].TrackKey);
        foreach (string nullTrackId in new[] { "topGenres", "hour", "weekday", "streak" })
            Assert.Null(byId[nullTrackId].TrackKey);

        Assert.Equal(9000, byId["topArtist"].DwellMs);
        Assert.Equal(9000, byId["topAlbum"].DwellMs);
        Assert.Null(byId["summary"].DwellMs);

        // Contiguous dwell sums consecutive slides sharing the lead trackKey.
        string? firstKey = slides[0].TrackKey;
        int expectedDwell = slides.TakeWhile(s => s.TrackKey == firstKey && s.DwellMs.HasValue).Sum(s => s.DwellMs!.Value);
        Assert.True(expectedDwell > 20000);
        Assert.Equal(expectedDwell, RecapRules.ContiguousTrackDwellMs(slides, 0));
        Assert.Equal(0, RecapRules.ContiguousTrackDwellMs(slides, slides.Count - 1));
    }

    [Fact]
    public void ResolvesStreakCalendarMonthAndGradientColors()
    {
        var summary = LoadContractExpected();
        var decStreak = summary with
        {
            PeriodId = "2026",
            Kind = "year",
            From = "2025-12-01",
            To = "2026-12-23",
            Habits = summary.Habits with
            {
                LongestStreak = new RecapStreak(5, "2025-12-10", "2025-12-14"),
                BiggestDay = new RecapBiggestDay("2026-02-28", 600000),
            }
        };
        Assert.Equal(new RecapStreakCalendarMonth(2025, 12, 31), RecapRules.StreakCalendarMonth(decStreak));

        var febLeap = decStreak with
        {
            Habits = decStreak.Habits with { LongestStreak = null, BiggestDay = new RecapBiggestDay("2024-02-15", 600000) }
        };
        Assert.Equal(new RecapStreakCalendarMonth(2024, 2, 29), RecapRules.StreakCalendarMonth(febLeap));

        static (double H, double S, double L) ToHsl(string hex)
        {
            int v = int.Parse(hex.AsSpan(1), NumberStyles.HexNumber, CultureInfo.InvariantCulture);
            double r = ((v >> 16) & 255) / 255.0, g = ((v >> 8) & 255) / 255.0, b = (v & 255) / 255.0;
            double max = Math.Max(r, Math.Max(g, b)), min = Math.Min(r, Math.Min(g, b)), d = max - min, l = (max + min) / 2.0;
            double s = d == 0 ? 0 : (l > 0.5 ? d / (2.0 - max - min) : d / (max + min));
            double h = 0;
            if (d != 0)
            {
                if (max == r) h = ((g - b) / d + (g < b ? 6.0 : 0.0)) / 6.0;
                else if (max == g) h = ((b - r) / d + 2.0) / 6.0;
                else h = ((r - g) / d + 4.0) / 6.0;
            }
            return (h * 360.0, s, l);
        }

        foreach (string sample in new[] { "#ffffff", "#ffff00", "#88ffaa", "#ff99cc", "#166b5b" })
            Assert.True(ToHsl(RecapRules.ClampGradientColor(sample, 0.35)).L <= 0.35);
        Assert.Equal("#166b5b", RecapRules.ClampGradientColor("#166b5b", 0.35));

        foreach (string sample in new[] { "#283823", "#4a5d73", "#ff99cc", "#ffff00", "#1a120b", "#4d228f", "#106482" })
        {
            string normalized = RecapRules.NormalizeTrackGradientColor(sample);
            var outHsl = ToHsl(normalized);
            var srcHsl = ToHsl(sample);
            double hueDiff = Math.Min(Math.Abs(outHsl.H - srcHsl.H), 360.0 - Math.Abs(outHsl.H - srcHsl.H));
            Assert.True(outHsl.S >= 0.55);
            Assert.InRange(outHsl.L, 0.28, 0.40);
            Assert.True(hueDiff <= 6.0);
        }

        string expectedAccent = RecapRules.NormalizeTrackGradientColor("#1ed760");
        foreach (string gray in new[] { "#ffffff", "#808080", "#000000", "#121212", "#6e7275", "#e8e6e4" })
            Assert.Equal(expectedAccent, RecapRules.NormalizeTrackGradientColor(gray));
    }

    private static JsonElement LoadBridgeContractFixture()
    {
        string direct = Path.Combine(AppContext.BaseDirectory, "recap-bridge-contract.json");
        if (File.Exists(direct))
            return JsonSerializer.Deserialize<JsonElement>(File.ReadAllText(direct));

        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir != null)
        {
            string candidate = Path.Combine(dir.FullName, "tests", "fixtures", "recap-bridge-contract.json");
            if (File.Exists(candidate))
                return JsonSerializer.Deserialize<JsonElement>(File.ReadAllText(candidate));
            dir = dir.Parent;
        }
        throw new FileNotFoundException("Could not locate tests/fixtures/recap-bridge-contract.json");
    }

    [Fact]
    public void RecapBridgeRoundTripsFixtureHostAndPlayerMessages()
    {
        var fixture = LoadBridgeContractFixture();
        Assert.Equal(RecapBridge.Protocol, fixture.GetProperty("protocolVersion").GetInt32());

        // Canonical summary round-trip preserves explicit item: null required by TypeScript isRecapTrack.
        var summaryEl = fixture.GetProperty("summary");
        var initWrapper = JsonSerializer.Serialize(new
        {
            protocol = RecapBridge.Protocol,
            type = "updateSummary",
            summary = summaryEl,
        });
        var parsedSummaryMsg = Assert.IsType<RecapUpdateSummaryMessage>(RecapBridge.ParseHostMessage(initWrapper));
        Assert.True(RecapBridge.IsValidSummary(parsedSummaryMsg.Summary));
        string reserializedSummaryMsg = RecapBridge.SerializeHostMessage(parsedSummaryMsg);
        Assert.Contains("\"item\":null", reserializedSummaryMsg);
        Assert.Contains("\"generatedAt\":1796100000000", reserializedSummaryMsg);

        foreach (var hostEl in fixture.GetProperty("hostToPlayer").EnumerateArray())
        {
            string raw = hostEl.GetRawText();
            var parsed = RecapBridge.ParseHostMessage(raw);
            Assert.Equal(RecapBridge.Protocol, parsed.Protocol);
            Assert.True(RecapBridge.IsValidHostMessage(parsed));
            string reencoded = RecapBridge.SerializeHostMessage(parsed);
            var reparsed = RecapBridge.ParseHostMessage(reencoded);
            Assert.Equal(parsed.Type, reparsed.Type);

            if (parsed is RecapInitMessage init)
            {
                Assert.Contains("\"item\":null", reencoded);
                Assert.Equal("windows", init.Payload.Platform);
                Assert.Equal("es-MX", init.Payload.Locale);
                Assert.NotNull(init.Payload.SafeArea);
                Assert.NotNull(init.Payload.Capabilities);
                var track = parsedSummaryMsg.Summary.Discoveries.TopNew[0] with { Key = "outside-top" };
                var highlight = new RecapHighlight("loop", track, 3, 0, "2026-12-22", "2026-12-23");
                var bonus = init.Payload.Summary with { Highlight = highlight };
                var message = new RecapUpdateSummaryMessage(bonus);
                var update = Assert.IsType<RecapUpdateSummaryMessage>(
                    RecapBridge.ParseHostMessage(RecapBridge.SerializeHostMessage(message)));
                Assert.Equal(track.Key, update.Summary.Highlight!.Track.Key);
                Assert.Contains(update.Summary.StoryTracks, song => song.Key == track.Key);
                Assert.False(RecapBridge.IsValidSummary(bonus with { Highlight = highlight with { Plays = 2 } }));
            }
            if (parsed is RecapMotionResolvedMessage motion)
            {
                Assert.Equal("topTrack", motion.SlideId);
                Assert.Equal("local-track-1", motion.TrackKey);
                Assert.Equal("https://video.example/motion.mp4", motion.Url);
            }
        }

        foreach (var playerEl in fixture.GetProperty("playerToHost").EnumerateArray())
        {
            string raw = playerEl.GetRawText();
            var parsed = RecapBridge.ParsePlayerMessage(raw);
            Assert.Equal(RecapBridge.Protocol, parsed.Protocol);
            Assert.True(RecapBridge.IsValidPlayerMessage(parsed));
            string reencoded = RecapBridge.SerializePlayerMessage(parsed);
            var reparsed = RecapBridge.ParsePlayerMessage(reencoded);
            Assert.Equal(parsed.Type, reparsed.Type);

            if (parsed is RecapSharePngMessage png)
            {
                Assert.Equal("image/png", png.Mime);
                Assert.NotEmpty(Convert.FromBase64String(png.Base64));
            }
        }
    }

    [Fact]
    public void RecapBridgeRejectsInvalidMessagesAndPreservesNullableVsOptionalFields()
    {
        Assert.False(RecapBridge.TryParseHostMessage("""{"protocol":2,"type":"command","command":{"type":"next"}}""", out _));
        Assert.False(RecapBridge.TryParsePlayerMessage("""{"protocol":2,"type":"ready"}""", out _));
        Assert.False(RecapBridge.TryParsePlayerMessage("""{"protocol":1,"type":"close","reason":"bogus"}""", out _));
        Assert.False(RecapBridge.TryParsePlayerMessage("""{"protocol":1,"type":"sharePng","requestId":"r","slideId":"s","filename":"a.png","title":"t","mime":"image/jpeg","base64":"AA=="}""", out _));

        // Optional fields are omitted when null; nullable fields (trackKey, url) are serialized as null.
        string motionJson = RecapBridge.SerializeHostMessage(new RecapMotionResolvedMessage("topTrack", null, null));
        using (var doc = JsonDocument.Parse(motionJson))
        {
            Assert.True(doc.RootElement.TryGetProperty("trackKey", out var tk) && tk.ValueKind == JsonValueKind.Null);
            Assert.True(doc.RootElement.TryGetProperty("url", out var url) && url.ValueKind == JsonValueKind.Null);
            Assert.False(doc.RootElement.TryGetProperty("width", out _));
            Assert.False(doc.RootElement.TryGetProperty("height", out _));
        }

        string shareJson = RecapBridge.SerializeHostMessage(new RecapShareResultMessage("req-1", true));
        using (var doc = JsonDocument.Parse(shareJson))
        {
            Assert.False(doc.RootElement.TryGetProperty("error", out _));
        }
    }
}
