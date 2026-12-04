using System.Text.Json;
using System.Text.Json.Serialization;

namespace Openfy.Core;

/// <summary>A palette colour: a preset id (shared/palette/presets.json) or a custom #RRGGBB seed. Exactly one is set.</summary>
public sealed record ColorChoice(
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? Preset = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? Custom = null);

/// <summary>
/// Native twin of shared/utils/theme-colors.ts: style ids, legacy theme ids and per-style colours,
/// pinned by tests/fixtures/theme-migration-contract.json.
/// </summary>
public static class ThemeColors
{
    public static readonly IReadOnlyDictionary<string, string> LegacyThemeIds = new Dictionary<string, string>
    {
        ["lilac-glass"] = "glass",
        ["lilac-clay"] = "clay",
        ["lilac-minimal"] = "minimal",
        ["lilac-material"] = "material",
    };
    public static readonly IReadOnlyList<string> PaletteStyles = ["glass", "clay", "minimal", "material"];
    private static readonly string[] WindowsStyles = ["classic", "glass", "clay", "minimal"];
    private static readonly string[] AndroidStyles = ["classic", "glass", "clay", "minimal", "material"];

    /// <summary>The style id for a stored theme value on <paramref name="platform"/> ("web", "windows" or "android"), or null when unknown.</summary>
    public static string? MigrateThemeId(string? value, string platform = "windows")
    {
        if (value is null) return null;
        string id = LegacyThemeIds.GetValueOrDefault(value) ?? value;
        return (platform == "android" ? AndroidStyles : WindowsStyles).Contains(id) ? id : null;
    }

    public static ColorChoice? Normalize(ColorChoice? choice)
    {
        if (choice is null) return null;
        if (choice.Preset is { } preset && Palette.Presets.Any(p => p.Id == preset)) return new ColorChoice(Preset: preset);
        return Palette.NormalizeSeed(choice.Custom) is { } custom ? new ColorChoice(Custom: custom) : null;
    }

    public static Dictionary<string, ColorChoice> Normalize(IReadOnlyDictionary<string, ColorChoice?>? colors)
    {
        var result = new Dictionary<string, ColorChoice>(StringComparer.Ordinal);
        if (colors is null) return result;
        foreach (var style in PaletteStyles)
            if (colors.TryGetValue(style, out var choice) && Normalize(choice) is { } normalized) result[style] = normalized;
        return result;
    }

    /// <summary>Normalises a JSON value: an object, or a string holding the object's JSON text.</summary>
    public static Dictionary<string, ColorChoice> Normalize(JsonElement value)
    {
        if (value.ValueKind == JsonValueKind.String)
        {
            try { value = JsonSerializer.Deserialize<JsonElement>(value.GetString()!); }
            catch (JsonException) { return []; }
        }
        if (value.ValueKind != JsonValueKind.Object) return [];
        var raw = new Dictionary<string, ColorChoice?>(StringComparer.Ordinal);
        foreach (var property in value.EnumerateObject())
        {
            if (property.Value.ValueKind != JsonValueKind.Object) continue;
            string? Read(string name) => property.Value.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;
            raw[property.Name] = new ColorChoice(Read("preset"), Read("custom"));
        }
        return Normalize(raw);
    }

    /// <summary>The Lila logo colours (shared/branding/logos.json) recoloured to a seed, as colorLogo in shared/utils/theme-colors.ts.</summary>
    public static (string Bg, string Accent, string LightBg, string LightAccent) ColorLogo(string seed)
    {
        var tokens = Palette.Transfer(new Dictionary<string, string> { ["bg"] = "#09090B", ["accent"] = "#C3B2EE", ["lightBg"] = "#E9E1F7", ["lightAccent"] = "#6E54B5" }, null, seed).Tokens;
        return (tokens["bg"], tokens["accent"], tokens["lightBg"], tokens["lightAccent"]);
    }

    /// <summary>The official Openfy SVG mark recoloured for the colour logo (dark: bg + accent; light: lightBg + lightAccent).</summary>
    public static string ColorLogoSvg(string seed, bool light)
    {
        using var stream = typeof(ThemeColors).Assembly.GetManifestResourceStream("Openfy.Branding.openfy.svg")!;
        using var reader = new StreamReader(stream);
        var (bg, accent, lightBg, lightAccent) = ColorLogo(seed);
        return reader.ReadToEnd()
            .Replace("#09090b", (light ? lightBg : bg).ToLowerInvariant(), StringComparison.OrdinalIgnoreCase)
            .Replace("#1ed760", (light ? lightAccent : accent).ToLowerInvariant(), StringComparison.OrdinalIgnoreCase);
    }

    public static ColorChoice Default => new(Preset: Palette.DefaultPreset);

    public static ColorChoice For(IReadOnlyDictionary<string, ColorChoice> colors, string style) => colors.GetValueOrDefault(style) ?? Default;

    /// <summary>The seed hex of a choice; unknown presets and invalid customs fall back to the default preset.</summary>
    public static string Seed(ColorChoice? choice)
    {
        string fallback = Palette.Presets.First(p => p.Id == Palette.DefaultPreset).Seed;
        if (choice?.Preset is { } preset) return Palette.Presets.FirstOrDefault(p => p.Id == preset)?.Seed ?? fallback;
        if (choice?.Custom is { } custom) return Palette.NormalizeSeed(custom) ?? fallback;
        return fallback;
    }
}

/// <summary>Reads settings.json <c>themeColors</c> leniently: a malformed value or entry is dropped instead of failing the whole settings file.</summary>
public sealed class ThemeColorsConverter : JsonConverter<Dictionary<string, ColorChoice>>
{
    public override Dictionary<string, ColorChoice> Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        using var document = JsonDocument.ParseValue(ref reader);
        return ThemeColors.Normalize(document.RootElement.Clone());
    }

    public override void Write(Utf8JsonWriter writer, Dictionary<string, ColorChoice> value, JsonSerializerOptions options)
    {
        writer.WriteStartObject();
        foreach (var (style, choice) in value)
        {
            writer.WritePropertyName(style);
            writer.WriteStartObject();
            if (choice.Preset is { } preset) writer.WriteString("preset", preset);
            else if (choice.Custom is { } custom) writer.WriteString("custom", custom);
            writer.WriteEndObject();
        }
        writer.WriteEndObject();
    }
}
