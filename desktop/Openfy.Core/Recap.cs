using System.Globalization;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace Openfy.Core;

public sealed record RecapTotals(long ListenedMs, int Plays, int DistinctTracks, int DistinctArtists, int ActiveDays);

public sealed record RecapTrack(
    string Key,
    string Title,
    string Artist,
    string? Album,
    string? Artwork,
    string Source,
    long ListenedMs,
    int Plays,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] LibraryItem? Item = null);

/// <summary><see cref="TrackKey"/> is the key of the group's best-ranked track, so the client can play it.</summary>
public sealed record RecapGroup(
    string Name,
    string Subtitle,
    string? Id,
    string? Artwork,
    long ListenedMs,
    int Plays,
    string? TrackKey);

public sealed record RecapGenre(string Name, long ListenedMs);

public sealed record RecapStreak(int Days, string From, string To);

public sealed record RecapBiggestDay(string Day, long ListenedMs);

public sealed record RecapHabits(
    int[] Hours,
    long[] Weekdays,
    int? FavoriteHour,
    int? FavoriteWeekday,
    RecapStreak? LongestStreak,
    RecapBiggestDay? BiggestDay);

public sealed record RecapDiscoveries(int NewTracks, int NewArtists, RecapTrack[] TopNew);

public sealed record RecapHighlight(
    string Kind, RecapTrack Track, int Plays, int PreviousPlays, string From, string To,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] long? FirstListenMs = null);

public sealed record RecapTop(
    RecapTrack[] Tracks,
    RecapGroup[] Artists,
    RecapGroup[] Albums,
    RecapGenre[] Genres);

public sealed record RecapSong(string Key, string Title, string Artist, string Album, string[] Genres, int Plays);

public sealed record RecapSummary(
    int Version,
    string PeriodId,
    string Kind,
    string From,
    string To,
    string Timezone,
    bool Partial,
    string? DataFrom,
    RecapTotals Totals,
    RecapTop Top,
    RecapHabits Habits,
    RecapDiscoveries Discoveries,
    long GeneratedAt = 0,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] RecapSong[]? Soundtrack = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] int? ArtistTracks = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] RecapHighlight? Highlight = null)
{
    [JsonIgnore]
    public IEnumerable<RecapTrack> StoryTracks => Highlight is null
        ? Top.Tracks.Concat(Discoveries.TopNew)
        : Top.Tracks.Concat(Discoveries.TopNew).Append(Highlight.Track);
}

public sealed record RecapPeriod(string Id, string Kind, bool Partial, long ListenedMs, int ActiveDays);

public sealed record RecapPeriods(RecapPeriod[] Periods);

public sealed record RecapSeenState(string[] SeenPeriodIds);

public sealed record RecapAudioState(bool Muted);

public sealed record RecapSlideSpec(string Id, string Tone, int? DwellMs, string? TrackKey);

public sealed record RecapPeriodParts(string Kind, int Year, int? Month);

public sealed record RecapHourWindow(string Start, string End, int Minutes);

public sealed record RecapStreakCalendarMonth(int Year, int Month, int Count);

/// <summary>
/// Story rules, formatting, eligibility, and cover-gradient normalization shared with app/lib/recap-format.ts.
/// </summary>
public static partial class RecapRules
{
    public const string OpenfyGradientAccent = "#1ed760";

    [GeneratedRegex(@"^(\d{4})(?:-(\d{2}))?$")]
    private static partial Regex PeriodPartsPattern();

    [GeneratedRegex(@"^#?([0-9a-fA-F]{6})$")]
    private static partial Regex HexRgbPattern();

    public static int MinutesFromMs(long ms) =>
        ms <= 0 ? 0 : (int)Math.Floor(ms / 60000.0 + 0.5);

    public static (int Hours, int Minutes) FormatHoursMinutes(long ms)
    {
        int total = MinutesFromMs(ms);
        return (total / 60, total % 60);
    }

    public static string FormatNumber(long value, string locale)
    {
        var culture = ResolveCulture(locale);
        return value.ToString("N0", culture);
    }

    public static string FormatMinutes(long ms, string locale) =>
        FormatNumber(MinutesFromMs(ms), locale);

    public static string FormatHourLabel(int hour)
    {
        int normalized = ((hour % 24) + 24) % 24;
        return $"{normalized:00}:00";
    }

    public static string CapitalizeFirst(string value, string locale)
    {
        if (string.IsNullOrEmpty(value)) return value;
        var culture = ResolveCulture(locale);
        return string.Concat(value[..1].ToUpper(culture), value.AsSpan(1));
    }

    public static RecapPeriodParts ParsePeriodParts(string periodId)
    {
        var match = PeriodPartsPattern().Match(periodId ?? "");
        if (!match.Success) return new("year", DateTime.UtcNow.Year, null);
        int year = int.Parse(match.Groups[1].Value, CultureInfo.InvariantCulture);
        int? month = match.Groups[2].Success ? int.Parse(match.Groups[2].Value, CultureInfo.InvariantCulture) : null;
        return new(month.HasValue ? "month" : "year", year, month);
    }

    public static string MonthName(int year, int month, string locale)
    {
        var culture = ResolveCulture(locale);
        var date = new DateTime(year, Math.Clamp(month, 1, 12), 15, 0, 0, 0, DateTimeKind.Utc);
        return culture.DateTimeFormat.GetMonthName(date.Month).ToLower(culture);
    }

    public static string FormatPeriodLabel(string periodId, bool partial, string locale, Func<string, (string Key, object? Value)[], string> t)
    {
        var parts = ParsePeriodParts(periodId);
        if (parts.Kind == "year" || parts.Month is null)
            return partial ? t("recap.partialTitle", [("year", parts.Year)]) : parts.Year.ToString(CultureInfo.InvariantCulture);

        var culture = ResolveCulture(locale);
        var date = new DateTime(parts.Year, Math.Clamp(parts.Month.Value, 1, 12), 15, 0, 0, 0, DateTimeKind.Utc);
        string name = CapitalizeFirst(date.ToString("MMMM", culture), locale);
        return $"{name} {parts.Year}";
    }

    public static string FormatPeriodReadySubject(string periodId, string locale)
    {
        var parts = ParsePeriodParts(periodId);
        if (parts.Kind == "year" || parts.Month is null)
            return parts.Year.ToString(CultureInfo.InvariantCulture);

        var culture = ResolveCulture(locale);
        string raw = new DateTime(parts.Year, Math.Clamp(parts.Month.Value, 1, 12), 15, 0, 0, 0, DateTimeKind.Utc).ToString("MMMM", culture);
        return locale.StartsWith("en", StringComparison.OrdinalIgnoreCase)
            ? CapitalizeFirst(raw, locale)
            : raw.ToLower(culture);
    }

    /// <summary>The home card offers only the annual recap, and only during its December (listening days, Mexico City).</summary>
    public static bool IsHomePeriodEligible(RecapPeriod period, long? nowMs = null)
    {
        if (period.Kind != "year") return false;
        var parts = ParsePeriodParts(period.Id);
        long at = nowMs ?? DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        string today = ListeningAccumulator.Day(at);
        string decStart = $"{parts.Year:0000}-12-01";
        string decEnd = $"{parts.Year:0000}-12-31";
        return string.CompareOrdinal(today, decStart) >= 0 && string.CompareOrdinal(today, decEnd) <= 0;
    }

    public static bool IsFirstHistoryPeriod(RecapSummary summary) =>
        summary.DataFrom is not null && string.CompareOrdinal(summary.DataFrom, summary.From) >= 0;

    public static bool HasDiscoveries(RecapSummary summary)
    {
        if (summary.Highlight is not null) return true;
        if (IsFirstHistoryPeriod(summary)) return false;
        var d = summary.Discoveries;
        return d.NewTracks > 0 || d.NewArtists > 0 || d.TopNew.Length > 0;
    }

    public static IReadOnlyList<RecapSlideSpec> BuildStorySlides(RecapSummary summary)
    {
        string? leadKey = summary.Top.Tracks.FirstOrDefault()?.Key;
        var artist = summary.Top.Artists.FirstOrDefault();
        var album = summary.Top.Albums.FirstOrDefault();

        var slides = new List<RecapSlideSpec>
        {
            new("intro", "emerald", 5200, leadKey),
            new("minutes", "violet", 6000, leadKey),
        };
        if (summary.Top.Tracks.Length > 0)
            slides.Add(new("topTrack", "emerald", 6000, leadKey));
        if (summary.Top.Tracks.Length > 1)
            slides.Add(new("topTracks", "ocean", 6000, leadKey));
        if (artist is not null)
            slides.Add(new("topArtist", "indigo", 9000, artist.TrackKey));
        if (summary.Top.Artists.Length > 0)
            slides.Add(new("topArtists", "indigo", 6000, artist?.TrackKey));
        if (album is not null)
            slides.Add(new("topAlbum", "crimson", 9000, album.TrackKey));
        if (summary.Top.Albums.Length > 0)
            slides.Add(new("topAlbums", "crimson", 6000, album?.TrackKey));
        if (summary.Top.Genres.Length > 0)
            slides.Add(new("topGenres", "forest", 6000, null));
        if (summary.Habits.FavoriteHour.HasValue)
            slides.Add(new("hour", "violet", 6000, null));
        if (summary.Habits.FavoriteWeekday.HasValue)
            slides.Add(new("weekday", "indigo", 6000, null));
        if (summary.Habits.LongestStreak is not null || summary.Habits.BiggestDay is not null)
            slides.Add(new("streak", "forest", 6000, null));
        if (HasDiscoveries(summary))
            slides.Add(new("discoveries", "amber", summary.Highlight is null ? 6000 : 8500, summary.Highlight?.Track.Key));

        slides.Add(new("summary", "signature", null, leadKey));
        return slides;
    }

    public static RecapHourWindow PeakHourWindow(int[] hours, int favoriteHour)
    {
        int bestStart = Math.Clamp(favoriteHour - 1, 0, 21);
        int bestSum = -1;
        for (int candidate = Math.Max(0, favoriteHour - 2); candidate <= Math.Min(21, favoriteHour); candidate++)
        {
            int sum = (candidate < hours.Length ? hours[candidate] : 0)
                + (candidate + 1 < hours.Length ? hours[candidate + 1] : 0)
                + (candidate + 2 < hours.Length ? hours[candidate + 2] : 0);
            if (sum > bestSum)
            {
                bestSum = sum;
                bestStart = candidate;
            }
        }
        return new(FormatHourLabel(bestStart), FormatHourLabel((bestStart + 3) % 24), Math.Max(0, bestSum));
    }

    public static int DaysInMonth(int year, int month) =>
        DateTime.DaysInMonth(year, Math.Clamp(month, 1, 12));

    /// <summary>
    /// Picks the calendar year and month for the streak slide from the reference date
    /// (streak start, biggest day, or period start) rather than the season year,
    /// so a December 2025 streak in season 2026 renders December 2025.
    /// </summary>
    public static RecapStreakCalendarMonth StreakCalendarMonth(RecapSummary summary)
    {
        var parts = ParsePeriodParts(summary.PeriodId);
        string refIso = summary.Habits.LongestStreak?.From ?? summary.Habits.BiggestDay?.Day ?? summary.From;
        var refParts = refIso.Length >= 7 && refIso[4] == '-' ? ParsePeriodParts(refIso[..7]) : parts;
        int year = parts.Month.HasValue ? parts.Year : refParts.Year;
        int month = parts.Month ?? refParts.Month ?? 1;
        return new(year, month, DaysInMonth(year, month));
    }

    public static (int Year, int Month, int Day) ParseIsoDay(string isoDay)
    {
        var parts = (isoDay ?? "").Split('-');
        int year = parts.Length > 0 && int.TryParse(parts[0], NumberStyles.Integer, CultureInfo.InvariantCulture, out int y) && y > 0 ? y : 2026;
        int month = parts.Length > 1 && int.TryParse(parts[1], NumberStyles.Integer, CultureInfo.InvariantCulture, out int m) && m is >= 1 and <= 12 ? m : 1;
        int day = parts.Length > 2 && int.TryParse(parts[2], NumberStyles.Integer, CultureInfo.InvariantCulture, out int d) && d is >= 1 and <= 31 ? d : 1;
        return (year, month, day);
    }

    public static string FormatDayMonth(string isoDay, string locale, bool compact = false)
    {
        var (year, month, day) = ParseIsoDay(isoDay);
        var culture = ResolveCulture(locale);
        var date = new DateTime(year, month, Math.Min(day, DateTime.DaysInMonth(year, month)), 12, 0, 0, DateTimeKind.Utc);
        if (locale.StartsWith("es", StringComparison.OrdinalIgnoreCase))
        {
            string monthLabel = date.ToString(compact ? "MMM" : "MMMM", culture).TrimEnd('.');
            return compact ? $"{day} {monthLabel}" : $"{day} de {monthLabel}";
        }
        string enMonth = date.ToString(compact ? "MMM" : "MMMM", culture);
        return $"{enMonth} {day}";
    }

    public static string FormatDateRange(string from, string to, string locale, bool compact = false)
    {
        var start = ParseIsoDay(from);
        var end = ParseIsoDay(to);
        var culture = ResolveCulture(locale);
        bool sameMonth = start.Year == end.Year && start.Month == end.Month;

        if (locale.StartsWith("es", StringComparison.OrdinalIgnoreCase))
        {
            if (sameMonth)
            {
                string month = new DateTime(start.Year, start.Month, 15).ToString("MMMM", culture);
                return compact ? $"{start.Day} al {end.Day} de {month}" : $"Del {start.Day} al {end.Day} de {month} de {start.Year}";
            }
            string startLabel = FormatDayMonth(from, locale, compact);
            string endLabel = FormatDayMonth(to, locale, compact);
            return compact ? $"{startLabel} – {endLabel}" : $"Del {startLabel} al {endLabel} de {end.Year}";
        }

        if (sameMonth)
        {
            string month = new DateTime(start.Year, start.Month, 15).ToString(compact ? "MMM" : "MMMM", culture);
            return compact ? $"{month} {start.Day}–{end.Day}" : $"{month} {start.Day}–{end.Day}, {start.Year}";
        }
        string startEn = FormatDayMonth(from, locale, compact: true);
        string endEn = FormatDayMonth(to, locale, compact: true);
        return compact ? $"{startEn} – {endEn}" : $"{startEn} – {endEn}, {end.Year}";
    }

    public static (string From, string To) FormatStreakSpan(string from, string to, string locale, bool compact = false)
    {
        var start = ParseIsoDay(from);
        var end = ParseIsoDay(to);
        if (locale.StartsWith("es", StringComparison.OrdinalIgnoreCase) && start.Year == end.Year && start.Month == end.Month)
            return (start.Day.ToString(CultureInfo.InvariantCulture), FormatDayMonth(to, locale, compact));
        return (FormatDayMonth(from, locale, compact), FormatDayMonth(to, locale, compact));
    }

    public static string[] CollectCoverUrls(RecapSummary? summary, int max = 4)
    {
        if (summary is null || max <= 0) return [];
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var urls = new List<string>(max);
        IEnumerable<string?> candidates = summary.Top.Tracks.Select(t => t.Artwork)
            .Concat(summary.Top.Albums.Select(a => a.Artwork))
            .Concat(summary.Top.Artists.Select(a => a.Artwork))
            .Concat(summary.Discoveries.TopNew.Select(t => t.Artwork));

        foreach (string? raw in candidates)
        {
            if (string.IsNullOrWhiteSpace(raw) || !seen.Add(raw)) continue;
            urls.Add(raw);
            if (urls.Count >= max) break;
        }
        return urls.ToArray();
    }

    /// <summary>
    /// Clamps a hex color's HSL lightness to at most <paramref name="maxLightness"/> (default 0.35)
    /// so white and pastel text keep >= 4.5:1 contrast over cover-derived gradients.
    /// </summary>
    public static string ClampGradientColor(string hexColor, double maxLightness = 0.35)
    {
        if (!TryParseHexRgb(hexColor, out int r, out int g, out int b)) return hexColor;
        var (h, s, l, _) = RgbToHsl(r, g, b);
        if (l <= maxLightness) return "#" + hexColor.Trim().TrimStart('#').ToLowerInvariant();
        return HslToHex(h, s, Math.Max(0, maxLightness), v => (int)Math.Floor(v));
    }

    /// <summary>
    /// Normalizes a cover-derived hex color for the top-tracks gradient:
    /// preserves hue while raising saturation (S >= 0.55), keeps lightness in [minLightness, maxLightness] (0.28..0.40),
    /// and swaps achromatic grays/whites for Openfy's accent color so monochrome covers stay vibrant.
    /// </summary>
    public static string NormalizeTrackGradientColor(
        string hexColor,
        double minSaturation = 0.55,
        double minLightness = 0.28,
        double maxLightness = 0.40,
        string grayAccent = OpenfyGradientAccent)
    {
        if (!TryParseHexRgb(hexColor, out int r, out int g, out int b)) return hexColor;
        var hsl = RgbToHsl(r, g, b);
        if (hsl.S < 0.12 || hsl.D < 0.035)
        {
            if (!TryParseHexRgb(grayAccent, out int ar, out int ag, out int ab))
                TryParseHexRgb(OpenfyGradientAccent, out ar, out ag, out ab);
            hsl = RgbToHsl(ar, ag, ab);
        }

        double targetS = Math.Min(1.0, Math.Max(hsl.S, minSaturation + 0.01));
        double guardL = maxLightness - minLightness >= 0.02 ? 0.005 : 0.0;
        double targetL = Math.Min(maxLightness - guardL, Math.Max(minLightness + guardL, hsl.L));
        return HslToHex(hsl.H, targetS, targetL, v => (int)Math.Floor(v + 0.5));
    }

    /// <summary>
    /// Returns the combined dwell duration (ms) of consecutive timed slides starting
    /// at <paramref name="index"/> that share the same trackKey, so audio does not fade out mid-run.
    /// </summary>
    public static int ContiguousTrackDwellMs(IReadOnlyList<RecapSlideSpec> slides, int index)
    {
        if (index < 0 || index >= slides.Count) return 0;
        var current = slides[index];
        if (current.TrackKey is null || current.DwellMs is null) return 0;
        int total = current.DwellMs.Value;
        for (int i = index + 1; i < slides.Count; i++)
        {
            var next = slides[i];
            if (next.TrackKey != current.TrackKey || next.DwellMs is null) break;
            total += next.DwellMs.Value;
        }
        return total;
    }

    private static CultureInfo ResolveCulture(string? locale)
    {
        string name = string.IsNullOrWhiteSpace(locale) ? Locales.FallbackLocale : locale;
        try { return CultureInfo.GetCultureInfo(name); }
        catch (CultureNotFoundException) { return CultureInfo.GetCultureInfo(Locales.FallbackLocale); }
    }

    private static bool TryParseHexRgb(string hexColor, out int r, out int g, out int b)
    {
        r = g = b = 0;
        var match = HexRgbPattern().Match((hexColor ?? "").Trim());
        if (!match.Success) return false;
        int value = int.Parse(match.Groups[1].Value, NumberStyles.HexNumber, CultureInfo.InvariantCulture);
        r = (value >> 16) & 255;
        g = (value >> 8) & 255;
        b = value & 255;
        return true;
    }

    private static (double H, double S, double L, double D) RgbToHsl(int r, int g, int b)
    {
        double nr = r / 255.0, ng = g / 255.0, nb = b / 255.0;
        double max = Math.Max(nr, Math.Max(ng, nb));
        double min = Math.Min(nr, Math.Min(ng, nb));
        double d = max - min;
        double l = (max + min) / 2.0;
        double h = 0, s = 0;
        if (d != 0)
        {
            s = l > 0.5 ? d / (2.0 - max - min) : d / (max + min);
            if (max == nr) h = ((ng - nb) / d + (ng < nb ? 6.0 : 0.0)) / 6.0;
            else if (max == ng) h = ((nb - nr) / d + 2.0) / 6.0;
            else h = ((nr - ng) / d + 4.0) / 6.0;
        }
        return (h, s, l, d);
    }

    private static string HslToHex(double h, double s, double l, Func<double, int> roundFn)
    {
        double q = l < 0.5 ? l * (1.0 + s) : l + s - l * s;
        double p = 2.0 * l - q;
        double Hue2Rgb(double t)
        {
            double n = t;
            if (n < 0) n += 1.0;
            if (n > 1) n -= 1.0;
            if (n < 1.0 / 6.0) return p + (q - p) * 6.0 * n;
            if (n < 0.5) return q;
            if (n < 2.0 / 3.0) return p + (q - p) * (2.0 / 3.0 - n) * 6.0;
            return p;
        }
        double outR = s == 0 ? l : Hue2Rgb(h + 1.0 / 3.0);
        double outG = s == 0 ? l : Hue2Rgb(h);
        double outB = s == 0 ? l : Hue2Rgb(h - 1.0 / 3.0);
        int ToByte(double c) => Math.Clamp(roundFn(Math.Clamp(c, 0, 1) * 255.0), 0, 255);
        return $"#{ToByte(outR):x2}{ToByte(outG):x2}{ToByte(outB):x2}";
    }
}
