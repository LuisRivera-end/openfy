using System.Text.Json;
using System.Text.Json.Serialization;

namespace Openfy.Core;

public sealed record RecapSafeAreaInsets(double Top, double Bottom, double Left, double Right);

public sealed record RecapCapabilities(
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] bool? Share = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] bool? MotionArt = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] bool? Audio = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] bool? KeyboardHints = null);

public sealed record RecapInitPayload(
    RecapSummary Summary,
    string Locale,
    string Platform,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] bool? ReducedMotion = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] RecapSafeAreaInsets? SafeArea = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] int? InitialSlideIndex = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] bool? InitialPaused = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] bool? AudioStarted = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] bool? AudioMuted = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] RecapCapabilities? Capabilities = null);

[JsonConverter(typeof(RecapCommandConverter))]
public abstract record RecapCommand(string Type);

public sealed record RecapNextCommand() : RecapCommand("next");
public sealed record RecapPrevCommand() : RecapCommand("prev");
public sealed record RecapTogglePauseCommand() : RecapCommand("togglePause");
public sealed record RecapToggleMuteCommand() : RecapCommand("toggleMute");
public sealed record RecapShareCommand() : RecapCommand("share");
public sealed record RecapCloseCommand() : RecapCommand("close");
public sealed record RecapSeekSlideCommand(
    int Index,
    bool Settled,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] bool? AnimateEntrance = null)
    : RecapCommand("seekSlide");

[JsonConverter(typeof(RecapHostToPlayerMessageConverter))]
public abstract record RecapHostToPlayerMessage(string Type, int Protocol = RecapBridge.Protocol);

public sealed record RecapInitMessage(RecapInitPayload Payload) : RecapHostToPlayerMessage("init");
public sealed record RecapUpdateSummaryMessage(RecapSummary Summary) : RecapHostToPlayerMessage("updateSummary");
public sealed record RecapAudioStateMessage(
    bool Started,
    bool Muted,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] bool? Playing = null)
    : RecapHostToPlayerMessage("audioState");
public sealed record RecapSetPausedMessage(
    bool Paused,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? Reason = null)
    : RecapHostToPlayerMessage("setPaused");
public sealed record RecapMotionResolvedMessage(
    string SlideId,
    string? TrackKey,
    string? Url,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] int? Width = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] int? Height = null)
    : RecapHostToPlayerMessage("motionResolved");
public sealed record RecapShareResultMessage(
    string RequestId,
    bool Ok,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? Error = null)
    : RecapHostToPlayerMessage("shareResult");
public sealed record RecapCommandMessage(RecapCommand Command) : RecapHostToPlayerMessage("command");

[JsonConverter(typeof(RecapPlayerToHostMessageConverter))]
public abstract record RecapPlayerToHostMessage(string Type, int Protocol = RecapBridge.Protocol);

public sealed record RecapReadyMessage() : RecapPlayerToHostMessage("ready");
public sealed record RecapSlideChangedMessage(
    int Index,
    int Total,
    string SlideId,
    string? TrackKey,
    int ContiguousDwellMs,
    string Announcement, int? Cue = null, int? PositionMs = null)
    : RecapPlayerToHostMessage("slideChanged");
public sealed record RecapSeenMessage(string PeriodId) : RecapPlayerToHostMessage("seen");
public sealed record RecapPlaybackPausedMessage(bool Paused) : RecapPlayerToHostMessage("playbackPaused");
public sealed record RecapToggleMuteMessage() : RecapPlayerToHostMessage("toggleMute");
public sealed record RecapRequestMotionArtMessage(string SlideId, string? TrackKey) : RecapPlayerToHostMessage("requestMotionArt");
public sealed record RecapSharePngMessage(
    string RequestId,
    string SlideId,
    string Filename,
    string Title,
    string Mime,
    string Base64)
    : RecapPlayerToHostMessage("sharePng");
public sealed record RecapShareChunkMessage(string RequestId, string Filename, int Offset, bool Last, string Base64)
    : RecapPlayerToHostMessage("shareChunk");
public sealed record RecapCloseMessage(string Reason) : RecapPlayerToHostMessage("close");
public sealed record RecapErrorMessage(string Code, string Message) : RecapPlayerToHostMessage("error");

/// <summary>
/// Protocol v1 contract shared with recap-player/src/bridge/protocol.ts and tests/fixtures/recap-bridge-contract.json.
/// </summary>
public static class RecapBridge
{
    public const int Protocol = 1;

    private static readonly HashSet<string> ValidPlatforms = new(StringComparer.Ordinal) { "web", "windows", "android", "ios" };
    private static readonly HashSet<string> ValidLocales = new(StringComparer.Ordinal) { "es-MX", "en-US" };
    private static readonly HashSet<string> ValidPauseReasons = new(StringComparer.Ordinal) { "manual", "background", "host", "share" };
    private static readonly HashSet<string> ValidCloseReasons = new(StringComparer.Ordinal) { "user", "escape", "done", "error" };

    public static readonly JsonSerializerOptions Json = CreateJsonOptions();

    private static JsonSerializerOptions CreateJsonOptions()
    {
        var options = new JsonSerializerOptions(JsonSerializerDefaults.Web)
        {
            WriteIndented = false,
        };
        // TypeScript isRecapTrack requires explicit `item: null` rather than an omitted property.
        options.Converters.Add(new RecapTrackBridgeConverter());
        return options;
    }

    public static string SerializeHostMessage(RecapHostToPlayerMessage message)
    {
        ArgumentNullException.ThrowIfNull(message);
        if (!IsValidHostMessage(message))
            throw new JsonException($"Invalid recap host message: {message.Type}");
        return JsonSerializer.Serialize(message, Json);
    }

    public static string SerializePlayerMessage(RecapPlayerToHostMessage message)
    {
        ArgumentNullException.ThrowIfNull(message);
        if (!IsValidPlayerMessage(message))
            throw new JsonException($"Invalid recap player message: {message.Type}");
        return JsonSerializer.Serialize(message, Json);
    }

    public static RecapHostToPlayerMessage ParseHostMessage(string json)
        => JsonSerializer.Deserialize<RecapHostToPlayerMessage>(json, Json)
            ?? throw new JsonException("Recap host message was null.");

    public static bool TryParseHostMessage(string json, out RecapHostToPlayerMessage? message)
    {
        message = null;
        if (string.IsNullOrWhiteSpace(json)) return false;
        try
        {
            message = ParseHostMessage(json);
            return true;
        }
        catch (JsonException)
        {
            return false;
        }
    }

    public static RecapPlayerToHostMessage ParsePlayerMessage(string json)
        => JsonSerializer.Deserialize<RecapPlayerToHostMessage>(json, Json)
            ?? throw new JsonException("Recap player message was null.");

    public static bool TryParsePlayerMessage(string json, out RecapPlayerToHostMessage? message)
    {
        message = null;
        if (string.IsNullOrWhiteSpace(json)) return false;
        try
        {
            message = ParsePlayerMessage(json);
            return true;
        }
        catch (JsonException)
        {
            return false;
        }
    }

    public static bool IsValidPlatform(string? value) => value != null && ValidPlatforms.Contains(value);
    public static bool IsValidLocale(string? value) => value != null && ValidLocales.Contains(value);
    public static bool IsValidPauseReason(string? value) => value != null && ValidPauseReasons.Contains(value);
    public static bool IsValidCloseReason(string? value) => value != null && ValidCloseReasons.Contains(value);

    public static bool IsValidSummary(RecapSummary? summary)
    {
        if (summary is null) return false;
        if (summary.Version != 1) return false;
        if (summary.Kind is not ("month" or "year")) return false;
        if (summary.PeriodId is null || summary.From is null || summary.To is null || summary.Timezone is null) return false;
        if (summary.Totals is null || summary.Top is null || summary.Habits is null || summary.Discoveries is null) return false;
        if (summary.Top.Tracks is null || summary.Top.Artists is null || summary.Top.Albums is null || summary.Top.Genres is null) return false;
        if (summary.Habits.Hours is null || summary.Habits.Weekdays is null) return false;
        if (summary.Discoveries.TopNew is null) return false;

        if (summary.Highlight is { } h &&
            (h.Kind is not ("loop" or "obsession") || h.From is null || h.To is null ||
             string.CompareOrdinal(h.From, summary.From) < 0 || string.CompareOrdinal(h.To, summary.To) > 0 ||
             string.CompareOrdinal(h.From, h.To) > 0 || h.PreviousPlays < 0 ||
             (h.Kind == "loop" ? h.Plays < 3 : h.Plays <= h.PreviousPlays) ||
             h.FirstListenMs is < 1000 or >= 30000)) return false;

        foreach (var track in summary.StoryTracks)
        {
            if (track is null || track.Key is null || track.Title is null || track.Artist is null) return false;
            if (track.Source is not ("local" or "youtube")) return false;
        }
        foreach (var group in summary.Top.Artists.Concat(summary.Top.Albums))
        {
            if (group is null || group.Name is null || group.Subtitle is null) return false;
        }
        foreach (var genre in summary.Top.Genres)
        {
            if (genre is null || genre.Name is null) return false;
        }
        if (summary.Habits.LongestStreak is { } streak && (streak.From is null || streak.To is null)) return false;
        if (summary.Habits.BiggestDay is { } biggest && biggest.Day is null) return false;
        return true;
    }

    public static bool IsValidHostMessage(RecapHostToPlayerMessage? message)
    {
        if (message is null || message.Protocol != Protocol) return false;
        return message switch
        {
            RecapInitMessage init => IsValidInitPayload(init.Payload),
            RecapUpdateSummaryMessage update => IsValidSummary(update.Summary),
            RecapAudioStateMessage => true,
            RecapSetPausedMessage paused => paused.Reason is null || IsValidPauseReason(paused.Reason),
            RecapMotionResolvedMessage motion => motion.SlideId is not null,
            RecapShareResultMessage share => share.RequestId is not null,
            RecapCommandMessage cmd => cmd.Command is not null,
            _ => false,
        };
    }

    public static bool IsValidPlayerMessage(RecapPlayerToHostMessage? message)
    {
        if (message is null || message.Protocol != Protocol) return false;
        return message switch
        {
            RecapReadyMessage => true,
            RecapToggleMuteMessage => true,
            RecapSlideChangedMessage slide => slide.SlideId is not null && slide.Announcement is not null,
            RecapSeenMessage seen => seen.PeriodId is not null,
            RecapPlaybackPausedMessage => true,
            RecapRequestMotionArtMessage req => req.SlideId is not null,
            RecapShareChunkMessage part => part.Offset >= 0 && part.Base64.Length <= 524288,
            RecapSharePngMessage png => png.RequestId is not null
                && png.SlideId is not null
                && png.Filename is not null
                && png.Title is not null
                && png.Mime == "image/png"
                && png.Base64 is not null,
            RecapCloseMessage close => IsValidCloseReason(close.Reason),
            RecapErrorMessage err => err.Code is not null && err.Message is not null,
            _ => false,
        };
    }

    private static bool IsValidInitPayload(RecapInitPayload? payload)
    {
        if (payload is null) return false;
        if (!IsValidSummary(payload.Summary)) return false;
        if (!IsValidLocale(payload.Locale) || !IsValidPlatform(payload.Platform)) return false;
        if (payload.SafeArea is { } sa && (!double.IsFinite(sa.Top) || !double.IsFinite(sa.Bottom) || !double.IsFinite(sa.Left) || !double.IsFinite(sa.Right)))
            return false;
        return true;
    }

    internal static RecapSummary ParseSummaryElement(JsonElement el)
    {
        if (el.ValueKind != JsonValueKind.Object)
            throw new JsonException("Summary must be an object.");

        int version = RequireInt32(el, "version");
        string periodId = RequireString(el, "periodId");
        string kind = RequireString(el, "kind");
        string from = RequireString(el, "from");
        string to = RequireString(el, "to");
        string timezone = RequireString(el, "timezone");
        bool partial = RequireBool(el, "partial");
        string? dataFrom = RequireNullableString(el, "dataFrom");
        long generatedAt = RequireInt64(el, "generatedAt");

        var totalsEl = RequireObject(el, "totals");
        var totals = new RecapTotals(
            RequireInt64(totalsEl, "listenedMs"),
            RequireInt32(totalsEl, "plays"),
            RequireInt32(totalsEl, "distinctTracks"),
            RequireInt32(totalsEl, "distinctArtists"),
            RequireInt32(totalsEl, "activeDays"));

        var topEl = RequireObject(el, "top");
        var top = new RecapTop(
            ParseTracks(RequireArray(topEl, "tracks")),
            ParseGroups(RequireArray(topEl, "artists")),
            ParseGroups(RequireArray(topEl, "albums")),
            ParseGenres(RequireArray(topEl, "genres")));

        var habitsEl = RequireObject(el, "habits");
        var habits = new RecapHabits(
            ParseIntArray(RequireArray(habitsEl, "hours")),
            ParseLongArray(RequireArray(habitsEl, "weekdays")),
            RequireNullableInt32(habitsEl, "favoriteHour"),
            RequireNullableInt32(habitsEl, "favoriteWeekday"),
            ParseNullableStreak(habitsEl, "longestStreak"),
            ParseNullableBiggestDay(habitsEl, "biggestDay"));

        var discEl = RequireObject(el, "discoveries");
        var discoveries = new RecapDiscoveries(
            RequireInt32(discEl, "newTracks"),
            RequireInt32(discEl, "newArtists"),
            ParseTracks(RequireArray(discEl, "topNew")));

        var summary = new RecapSummary(version, periodId, kind, from, to, timezone, partial, dataFrom, totals, top, habits, discoveries, generatedAt,
            el.TryGetProperty("soundtrack", out var songs) ? songs.Deserialize<RecapSong[]>(Json) : null,
            el.TryGetProperty("artistTracks", out var count) ? count.GetInt32() : null,
            el.TryGetProperty("highlight", out var highlight) ? highlight.Deserialize<RecapHighlight>(Json) : null);
        if (!IsValidSummary(summary))
            throw new JsonException("RecapSummary failed contract validation.");
        return summary;
    }

    private static RecapTrack[] ParseTracks(JsonElement array)
    {
        var list = new RecapTrack[array.GetArrayLength()];
        int i = 0;
        foreach (var itemEl in array.EnumerateArray())
        {
            if (itemEl.ValueKind != JsonValueKind.Object) throw new JsonException("Track must be an object.");
            LibraryItem? item = null;
            if (!itemEl.TryGetProperty("item", out var libEl))
                throw new JsonException("Track missing required property 'item'.");
            if (libEl.ValueKind == JsonValueKind.Object)
                item = libEl.Deserialize<LibraryItem>(Json);
            else if (libEl.ValueKind != JsonValueKind.Null)
                throw new JsonException("Track 'item' must be null or an object.");

            list[i++] = new RecapTrack(
                RequireString(itemEl, "key"),
                RequireString(itemEl, "title"),
                RequireString(itemEl, "artist"),
                RequireNullableString(itemEl, "album"),
                RequireNullableString(itemEl, "artwork"),
                RequireString(itemEl, "source"),
                RequireInt64(itemEl, "listenedMs"),
                RequireInt32(itemEl, "plays"),
                item);
        }
        return list;
    }

    private static RecapGroup[] ParseGroups(JsonElement array)
    {
        var list = new RecapGroup[array.GetArrayLength()];
        int i = 0;
        foreach (var g in array.EnumerateArray())
        {
            if (g.ValueKind != JsonValueKind.Object) throw new JsonException("Group must be an object.");
            list[i++] = new RecapGroup(
                RequireString(g, "name"),
                RequireString(g, "subtitle"),
                RequireNullableString(g, "id"),
                RequireNullableString(g, "artwork"),
                RequireInt64(g, "listenedMs"),
                RequireInt32(g, "plays"),
                RequireNullableString(g, "trackKey"));
        }
        return list;
    }

    private static RecapGenre[] ParseGenres(JsonElement array)
    {
        var list = new RecapGenre[array.GetArrayLength()];
        int i = 0;
        foreach (var g in array.EnumerateArray())
        {
            if (g.ValueKind != JsonValueKind.Object) throw new JsonException("Genre must be an object.");
            list[i++] = new RecapGenre(RequireString(g, "name"), RequireInt64(g, "listenedMs"));
        }
        return list;
    }

    private static int[] ParseIntArray(JsonElement array)
    {
        var list = new int[array.GetArrayLength()];
        int i = 0;
        foreach (var v in array.EnumerateArray())
        {
            if (v.ValueKind != JsonValueKind.Number || !v.TryGetInt32(out int num))
                throw new JsonException("Expected integer array element.");
            list[i++] = num;
        }
        return list;
    }

    private static long[] ParseLongArray(JsonElement array)
    {
        var list = new long[array.GetArrayLength()];
        int i = 0;
        foreach (var v in array.EnumerateArray())
        {
            if (v.ValueKind != JsonValueKind.Number || !v.TryGetInt64(out long num))
                throw new JsonException("Expected integer array element.");
            list[i++] = num;
        }
        return list;
    }

    private static RecapStreak? ParseNullableStreak(JsonElement obj, string name)
    {
        if (!obj.TryGetProperty(name, out var prop)) throw new JsonException($"Missing required property '{name}'.");
        if (prop.ValueKind == JsonValueKind.Null) return null;
        if (prop.ValueKind != JsonValueKind.Object) throw new JsonException($"Property '{name}' must be null or an object.");
        return new RecapStreak(RequireInt32(prop, "days"), RequireString(prop, "from"), RequireString(prop, "to"));
    }

    private static RecapBiggestDay? ParseNullableBiggestDay(JsonElement obj, string name)
    {
        if (!obj.TryGetProperty(name, out var prop)) throw new JsonException($"Missing required property '{name}'.");
        if (prop.ValueKind == JsonValueKind.Null) return null;
        if (prop.ValueKind != JsonValueKind.Object) throw new JsonException($"Property '{name}' must be null or an object.");
        return new RecapBiggestDay(RequireString(prop, "day"), RequireInt64(prop, "listenedMs"));
    }

    internal static JsonElement RequireObject(JsonElement obj, string name)
    {
        if (!obj.TryGetProperty(name, out var prop) || prop.ValueKind != JsonValueKind.Object)
            throw new JsonException($"Property '{name}' must be an object.");
        return prop;
    }

    internal static JsonElement RequireArray(JsonElement obj, string name)
    {
        if (!obj.TryGetProperty(name, out var prop) || prop.ValueKind != JsonValueKind.Array)
            throw new JsonException($"Property '{name}' must be an array.");
        return prop;
    }

    internal static string RequireString(JsonElement obj, string name)
    {
        if (!obj.TryGetProperty(name, out var prop) || prop.ValueKind != JsonValueKind.String)
            throw new JsonException($"Property '{name}' must be a string.");
        return prop.GetString()!;
    }

    internal static string? RequireNullableString(JsonElement obj, string name)
    {
        if (!obj.TryGetProperty(name, out var prop))
            throw new JsonException($"Missing required property '{name}'.");
        return prop.ValueKind switch
        {
            JsonValueKind.Null => null,
            JsonValueKind.String => prop.GetString(),
            _ => throw new JsonException($"Property '{name}' must be null or a string."),
        };
    }

    internal static string? OptionalString(JsonElement obj, string name)
    {
        if (!obj.TryGetProperty(name, out var prop)) return null;
        if (prop.ValueKind != JsonValueKind.String)
            throw new JsonException($"Optional property '{name}' must be a string when present.");
        return prop.GetString();
    }

    internal static bool RequireBool(JsonElement obj, string name)
    {
        if (!obj.TryGetProperty(name, out var prop) || prop.ValueKind is not (JsonValueKind.True or JsonValueKind.False))
            throw new JsonException($"Property '{name}' must be a boolean.");
        return prop.GetBoolean();
    }

    internal static bool? OptionalBool(JsonElement obj, string name)
    {
        if (!obj.TryGetProperty(name, out var prop)) return null;
        if (prop.ValueKind is not (JsonValueKind.True or JsonValueKind.False))
            throw new JsonException($"Optional property '{name}' must be a boolean when present.");
        return prop.GetBoolean();
    }

    internal static int RequireInt32(JsonElement obj, string name)
    {
        if (!obj.TryGetProperty(name, out var prop) || prop.ValueKind != JsonValueKind.Number || !prop.TryGetInt32(out int value))
            throw new JsonException($"Property '{name}' must be an integer.");
        return value;
    }

    internal static int? RequireNullableInt32(JsonElement obj, string name)
    {
        if (!obj.TryGetProperty(name, out var prop))
            throw new JsonException($"Missing required property '{name}'.");
        if (prop.ValueKind == JsonValueKind.Null) return null;
        if (prop.ValueKind != JsonValueKind.Number || !prop.TryGetInt32(out int value))
            throw new JsonException($"Property '{name}' must be null or an integer.");
        return value;
    }

    internal static int? OptionalInt32(JsonElement obj, string name)
    {
        if (!obj.TryGetProperty(name, out var prop)) return null;
        if (prop.ValueKind != JsonValueKind.Number || !prop.TryGetInt32(out int value))
            throw new JsonException($"Optional property '{name}' must be an integer when present.");
        return value;
    }

    internal static long RequireInt64(JsonElement obj, string name)
    {
        if (!obj.TryGetProperty(name, out var prop) || prop.ValueKind != JsonValueKind.Number || !prop.TryGetInt64(out long value))
            throw new JsonException($"Property '{name}' must be a number.");
        return value;
    }

    internal static double RequireFiniteDouble(JsonElement obj, string name)
    {
        if (!obj.TryGetProperty(name, out var prop) || prop.ValueKind != JsonValueKind.Number)
            throw new JsonException($"Property '{name}' must be a number.");
        double value = prop.GetDouble();
        if (!double.IsFinite(value))
            throw new JsonException($"Property '{name}' must be finite.");
        return value;
    }

    internal static int RequireProtocol(JsonElement obj)
    {
        int protocol = RequireInt32(obj, "protocol");
        if (protocol != Protocol)
            throw new JsonException($"Unsupported recap bridge protocol version: {protocol}.");
        return protocol;
    }

    internal static RecapSafeAreaInsets? OptionalSafeArea(JsonElement obj, string name)
    {
        if (!obj.TryGetProperty(name, out var prop)) return null;
        if (prop.ValueKind != JsonValueKind.Object)
            throw new JsonException($"Optional property '{name}' must be an object.");
        return new RecapSafeAreaInsets(
            RequireFiniteDouble(prop, "top"),
            RequireFiniteDouble(prop, "bottom"),
            RequireFiniteDouble(prop, "left"),
            RequireFiniteDouble(prop, "right"));
    }

    internal static RecapCapabilities? OptionalCapabilities(JsonElement obj, string name)
    {
        if (!obj.TryGetProperty(name, out var prop)) return null;
        if (prop.ValueKind != JsonValueKind.Object)
            throw new JsonException($"Optional property '{name}' must be an object.");
        return new RecapCapabilities(
            OptionalBool(prop, "share"),
            OptionalBool(prop, "motionArt"),
            OptionalBool(prop, "audio"),
            OptionalBool(prop, "keyboardHints"));
    }
}

internal sealed class RecapTrackBridgeConverter : JsonConverter<RecapTrack>
{
    public override RecapTrack Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        using var doc = JsonDocument.ParseValue(ref reader);
        var el = doc.RootElement;
        if (el.ValueKind != JsonValueKind.Object) throw new JsonException("Track must be an object.");
        LibraryItem? item = null;
        if (!el.TryGetProperty("item", out var libEl))
            throw new JsonException("Track missing required property 'item'.");
        if (libEl.ValueKind == JsonValueKind.Object)
            item = libEl.Deserialize<LibraryItem>(options);
        else if (libEl.ValueKind != JsonValueKind.Null)
            throw new JsonException("Track 'item' must be null or an object.");

        return new RecapTrack(
            RecapBridge.RequireString(el, "key"),
            RecapBridge.RequireString(el, "title"),
            RecapBridge.RequireString(el, "artist"),
            RecapBridge.RequireNullableString(el, "album"),
            RecapBridge.RequireNullableString(el, "artwork"),
            RecapBridge.RequireString(el, "source"),
            RecapBridge.RequireInt64(el, "listenedMs"),
            RecapBridge.RequireInt32(el, "plays"),
            item);
    }

    public override void Write(Utf8JsonWriter writer, RecapTrack value, JsonSerializerOptions options)
    {
        writer.WriteStartObject();
        writer.WriteString("key", value.Key);
        writer.WriteString("title", value.Title);
        writer.WriteString("artist", value.Artist);
        if (value.Album is null) writer.WriteNull("album");
        else writer.WriteString("album", value.Album);
        if (value.Artwork is null) writer.WriteNull("artwork");
        else writer.WriteString("artwork", value.Artwork);
        writer.WriteString("source", value.Source);
        writer.WriteNumber("listenedMs", value.ListenedMs);
        writer.WriteNumber("plays", value.Plays);
        writer.WritePropertyName("item");
        if (value.Item is null) writer.WriteNullValue();
        else JsonSerializer.Serialize(writer, value.Item, options);
        writer.WriteEndObject();
    }
}

internal sealed class RecapCommandConverter : JsonConverter<RecapCommand>
{
    public override RecapCommand Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        using var doc = JsonDocument.ParseValue(ref reader);
        var el = doc.RootElement;
        if (el.ValueKind != JsonValueKind.Object) throw new JsonException("Command must be an object.");
        string type = RecapBridge.RequireString(el, "type");
        return type switch
        {
            "next" => new RecapNextCommand(),
            "prev" => new RecapPrevCommand(),
            "togglePause" => new RecapTogglePauseCommand(),
            "toggleMute" => new RecapToggleMuteCommand(),
            "share" => new RecapShareCommand(),
            "close" => new RecapCloseCommand(),
            "seekSlide" => new RecapSeekSlideCommand(
                RecapBridge.RequireInt32(el, "index"),
                RecapBridge.RequireBool(el, "settled"),
                RecapBridge.OptionalBool(el, "animateEntrance")),
            _ => throw new JsonException($"Unknown recap command type: {type}"),
        };
    }

    public override void Write(Utf8JsonWriter writer, RecapCommand value, JsonSerializerOptions options)
    {
        writer.WriteStartObject();
        writer.WriteString("type", value.Type);
        if (value is RecapSeekSlideCommand seek)
        {
            writer.WriteNumber("index", seek.Index);
            writer.WriteBoolean("settled", seek.Settled);
            if (seek.AnimateEntrance is bool anim)
                writer.WriteBoolean("animateEntrance", anim);
        }
        writer.WriteEndObject();
    }
}

internal sealed class RecapHostToPlayerMessageConverter : JsonConverter<RecapHostToPlayerMessage>
{
    public override RecapHostToPlayerMessage Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        using var doc = JsonDocument.ParseValue(ref reader);
        var el = doc.RootElement;
        if (el.ValueKind != JsonValueKind.Object) throw new JsonException("Host message must be an object.");
        RecapBridge.RequireProtocol(el);
        string type = RecapBridge.RequireString(el, "type");

        RecapHostToPlayerMessage message = type switch
        {
            "init" => ReadInit(el),
            "updateSummary" => new RecapUpdateSummaryMessage(RecapBridge.ParseSummaryElement(RecapBridge.RequireObject(el, "summary"))),
            "audioState" => new RecapAudioStateMessage(
                RecapBridge.RequireBool(el, "started"),
                RecapBridge.RequireBool(el, "muted"),
                RecapBridge.OptionalBool(el, "playing")),
            "setPaused" => ReadSetPaused(el),
            "motionResolved" => new RecapMotionResolvedMessage(
                RecapBridge.RequireString(el, "slideId"),
                RecapBridge.RequireNullableString(el, "trackKey"),
                RecapBridge.RequireNullableString(el, "url"),
                RecapBridge.OptionalInt32(el, "width"),
                RecapBridge.OptionalInt32(el, "height")),
            "shareResult" => new RecapShareResultMessage(
                RecapBridge.RequireString(el, "requestId"),
                RecapBridge.RequireBool(el, "ok"),
                RecapBridge.OptionalString(el, "error")),
            "command" => new RecapCommandMessage(
                JsonSerializer.Deserialize<RecapCommand>(RecapBridge.RequireObject(el, "command").GetRawText(), options)
                    ?? throw new JsonException("Command must not be null.")),
            _ => throw new JsonException($"Unknown recap host message type: {type}"),
        };

        if (!RecapBridge.IsValidHostMessage(message))
            throw new JsonException($"Host message '{type}' failed contract validation.");
        return message;
    }

    private static RecapInitMessage ReadInit(JsonElement el)
    {
        var payloadEl = RecapBridge.RequireObject(el, "payload");
        var payload = new RecapInitPayload(
            RecapBridge.ParseSummaryElement(RecapBridge.RequireObject(payloadEl, "summary")),
            RecapBridge.RequireString(payloadEl, "locale"),
            RecapBridge.RequireString(payloadEl, "platform"),
            RecapBridge.OptionalBool(payloadEl, "reducedMotion"),
            RecapBridge.OptionalSafeArea(payloadEl, "safeArea"),
            RecapBridge.OptionalInt32(payloadEl, "initialSlideIndex"),
            RecapBridge.OptionalBool(payloadEl, "initialPaused"),
            RecapBridge.OptionalBool(payloadEl, "audioStarted"),
            RecapBridge.OptionalBool(payloadEl, "audioMuted"),
            RecapBridge.OptionalCapabilities(payloadEl, "capabilities"));
        return new RecapInitMessage(payload);
    }

    private static RecapSetPausedMessage ReadSetPaused(JsonElement el)
    {
        bool paused = RecapBridge.RequireBool(el, "paused");
        string? reason = RecapBridge.OptionalString(el, "reason");
        if (reason is not null && !RecapBridge.IsValidPauseReason(reason))
            throw new JsonException($"Invalid pause reason: {reason}");
        return new RecapSetPausedMessage(paused, reason);
    }

    public override void Write(Utf8JsonWriter writer, RecapHostToPlayerMessage value, JsonSerializerOptions options)
    {
        writer.WriteStartObject();
        writer.WriteNumber("protocol", value.Protocol);
        writer.WriteString("type", value.Type);
        switch (value)
        {
            case RecapInitMessage init:
                writer.WritePropertyName("payload");
                JsonSerializer.Serialize(writer, init.Payload, options);
                break;
            case RecapUpdateSummaryMessage update:
                writer.WritePropertyName("summary");
                JsonSerializer.Serialize(writer, update.Summary, options);
                break;
            case RecapAudioStateMessage audio:
                writer.WriteBoolean("started", audio.Started);
                writer.WriteBoolean("muted", audio.Muted);
                if (audio.Playing is bool playing) writer.WriteBoolean("playing", playing);
                break;
            case RecapSetPausedMessage paused:
                writer.WriteBoolean("paused", paused.Paused);
                if (paused.Reason is not null) writer.WriteString("reason", paused.Reason);
                break;
            case RecapMotionResolvedMessage motion:
                writer.WriteString("slideId", motion.SlideId);
                if (motion.TrackKey is null) writer.WriteNull("trackKey");
                else writer.WriteString("trackKey", motion.TrackKey);
                if (motion.Url is null) writer.WriteNull("url");
                else writer.WriteString("url", motion.Url);
                if (motion.Width is int width) writer.WriteNumber("width", width);
                if (motion.Height is int height) writer.WriteNumber("height", height);
                break;
            case RecapShareResultMessage share:
                writer.WriteString("requestId", share.RequestId);
                writer.WriteBoolean("ok", share.Ok);
                if (share.Error is not null) writer.WriteString("error", share.Error);
                break;
            case RecapCommandMessage cmd:
                writer.WritePropertyName("command");
                JsonSerializer.Serialize(writer, cmd.Command, options);
                break;
            default:
                throw new JsonException($"Unsupported recap host message type: {value.GetType().Name}");
        }
        writer.WriteEndObject();
    }
}

internal sealed class RecapPlayerToHostMessageConverter : JsonConverter<RecapPlayerToHostMessage>
{
    public override RecapPlayerToHostMessage Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        using var doc = JsonDocument.ParseValue(ref reader);
        var el = doc.RootElement;
        if (el.ValueKind != JsonValueKind.Object) throw new JsonException("Player message must be an object.");
        RecapBridge.RequireProtocol(el);
        string type = RecapBridge.RequireString(el, "type");

        RecapPlayerToHostMessage message = type switch
        {
            "ready" => new RecapReadyMessage(),
            "toggleMute" => new RecapToggleMuteMessage(),
            "slideChanged" => new RecapSlideChangedMessage(
                RecapBridge.RequireInt32(el, "index"),
                RecapBridge.RequireInt32(el, "total"),
                RecapBridge.RequireString(el, "slideId"),
                RecapBridge.RequireNullableString(el, "trackKey"),
                RecapBridge.RequireInt32(el, "contiguousDwellMs"),
                RecapBridge.RequireString(el, "announcement"),
                el.TryGetProperty("cue", out var cue) ? cue.GetInt32() : null,
                el.TryGetProperty("positionMs", out var pos) ? pos.GetInt32() : null),
            "shareChunk" => new RecapShareChunkMessage(
                RecapBridge.RequireString(el, "requestId"), RecapBridge.RequireString(el, "filename"),
                RecapBridge.RequireInt32(el, "offset"), RecapBridge.RequireBool(el, "last"),
                RecapBridge.RequireString(el, "base64")),
            "seen" => new RecapSeenMessage(RecapBridge.RequireString(el, "periodId")),
            "playbackPaused" => new RecapPlaybackPausedMessage(RecapBridge.RequireBool(el, "paused")),
            "requestMotionArt" => new RecapRequestMotionArtMessage(
                RecapBridge.RequireString(el, "slideId"),
                RecapBridge.RequireNullableString(el, "trackKey")),
            "sharePng" => new RecapSharePngMessage(
                RecapBridge.RequireString(el, "requestId"),
                RecapBridge.RequireString(el, "slideId"),
                RecapBridge.RequireString(el, "filename"),
                RecapBridge.RequireString(el, "title"),
                RecapBridge.RequireString(el, "mime"),
                RecapBridge.RequireString(el, "base64")),
            "close" => new RecapCloseMessage(RecapBridge.RequireString(el, "reason")),
            "error" => new RecapErrorMessage(
                RecapBridge.RequireString(el, "code"),
                RecapBridge.RequireString(el, "message")),
            _ => throw new JsonException($"Unknown recap player message type: {type}"),
        };

        if (!RecapBridge.IsValidPlayerMessage(message))
            throw new JsonException($"Player message '{type}' failed contract validation.");
        return message;
    }

    public override void Write(Utf8JsonWriter writer, RecapPlayerToHostMessage value, JsonSerializerOptions options)
    {
        writer.WriteStartObject();
        writer.WriteNumber("protocol", value.Protocol);
        writer.WriteString("type", value.Type);
        switch (value)
        {
            case RecapReadyMessage:
            case RecapToggleMuteMessage:
                break;
            case RecapSlideChangedMessage slide:
                writer.WriteNumber("index", slide.Index);
                writer.WriteNumber("total", slide.Total);
                writer.WriteString("slideId", slide.SlideId);
                if (slide.TrackKey is null) writer.WriteNull("trackKey");
                else writer.WriteString("trackKey", slide.TrackKey);
                writer.WriteNumber("contiguousDwellMs", slide.ContiguousDwellMs);
                writer.WriteString("announcement", slide.Announcement);
                if (slide.Cue is int cue) writer.WriteNumber("cue", cue);
                if (slide.PositionMs is int pos) writer.WriteNumber("positionMs", pos);
                break;
            case RecapShareChunkMessage part:
                writer.WriteString("requestId", part.RequestId);
                writer.WriteString("filename", part.Filename);
                writer.WriteNumber("offset", part.Offset);
                writer.WriteBoolean("last", part.Last);
                writer.WriteString("base64", part.Base64);
                break;
            case RecapSeenMessage seen:
                writer.WriteString("periodId", seen.PeriodId);
                break;
            case RecapPlaybackPausedMessage paused:
                writer.WriteBoolean("paused", paused.Paused);
                break;
            case RecapRequestMotionArtMessage req:
                writer.WriteString("slideId", req.SlideId);
                if (req.TrackKey is null) writer.WriteNull("trackKey");
                else writer.WriteString("trackKey", req.TrackKey);
                break;
            case RecapSharePngMessage png:
                writer.WriteString("requestId", png.RequestId);
                writer.WriteString("slideId", png.SlideId);
                writer.WriteString("filename", png.Filename);
                writer.WriteString("title", png.Title);
                writer.WriteString("mime", png.Mime);
                writer.WriteString("base64", png.Base64);
                break;
            case RecapCloseMessage close:
                writer.WriteString("reason", close.Reason);
                break;
            case RecapErrorMessage err:
                writer.WriteString("code", err.Code);
                writer.WriteString("message", err.Message);
                break;
            default:
                throw new JsonException($"Unsupported recap player message type: {value.GetType().Name}");
        }
        writer.WriteEndObject();
    }
}
