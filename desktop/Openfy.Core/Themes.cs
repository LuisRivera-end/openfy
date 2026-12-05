using System.Reflection;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Openfy.Core;

/// <summary>The radius ladder of a clay theme, in device-independent pixels.</summary>
public sealed record ClayRadius(int Shell, int Card, int Art, int Control);

/// <summary>The pebble accent: solid fill, gloss highlight and bounce light.</summary>
public sealed record ClayPebble(string Fill, string Gloss, string Bounce);

/// <summary>
/// Clay tokens of one theme and mode, as in shared/themes/*.json. <see cref="Raised"/> is the mode's raised colour, filled in by <see cref="Themes.Clay"/>.
/// </summary>
public sealed record ClayTokens(
    [property: JsonPropertyName("radius")] ClayRadius Radii,
    string Well,
    string Boundary,
    string DropContact,
    string DropAmbient,
    string Highlight,
    string Shade,
    string Pressed,
    ClayPebble Pebble)
{
    [JsonIgnore] public string Raised { get; init; } = "";
}

/// <summary>
/// Native twin of shared/utils/themes.ts: reads the embedded shared/themes/*.json, applies the Windows
/// overrides and builds <see cref="ThemePalette"/> values. Unknown themes or modes fall back to Clásico.
/// </summary>
public static class Themes
{
    public const string ClassicId = "classic";
    public const string SystemMode = "system";

    private sealed record Definition(string Id, string Name, string Philosophy, string[] Modes,
        Dictionary<string, Dictionary<string, string>> Tokens,
        Dictionary<string, Dictionary<string, Dictionary<string, string>>>? Platforms,
        string? Surface = null,
        string? Style = null,
        Dictionary<string, ClayTokens>? Clay = null,
        string? DisplayFont = null,
        string? Seed = null);

    private static readonly Lazy<IReadOnlyList<Definition>> definitions = new(Load);

    private static IReadOnlyList<Definition> Load()
    {
        var assembly = typeof(Themes).Assembly;
        return assembly.GetManifestResourceNames().Where(name => name.StartsWith("Openfy.Themes.", StringComparison.Ordinal)).Order()
            .Select(name => { using var stream = assembly.GetManifestResourceStream(name)!; return JsonSerializer.Deserialize<Definition>(stream, Contracts.Json)!; })
            .ToArray();
    }

    private static Definition? FindNormalized(string? id)
    {
        string normalized = IsKnown(id) ? id! : ClassicId;
        return definitions.Value.FirstOrDefault(theme => theme.Id == normalized);
    }

    public static IReadOnlyList<string> Ids => definitions.Value.Select(theme => theme.Id).ToArray();
    public static bool IsKnown(string? id) => definitions.Value.Any(theme => theme.Id == id);
    public static string Name(string id) => definitions.Value.FirstOrDefault(theme => theme.Id == id)?.Name ?? id;
    public static string Philosophy(string id) => definitions.Value.FirstOrDefault(theme => theme.Id == id)?.Philosophy ?? "";
    public static IReadOnlyList<string> Modes(string id) => definitions.Value.FirstOrDefault(theme => theme.Id == id)?.Modes ?? ["dark"];
    public static string? Surface(string? id) => FindNormalized(id)?.Surface;
    public static string? Style(string? id) => FindNormalized(id)?.Style;
    public static bool IsLiquid(string? id) => string.Equals(Surface(id), "liquid", StringComparison.OrdinalIgnoreCase);
    public static bool IsClay(string? id) => string.Equals(Surface(id), "clay", StringComparison.OrdinalIgnoreCase);
    public static bool IsMinimal(string? id) => string.Equals(Surface(id), "minimal", StringComparison.OrdinalIgnoreCase);

    /// <summary>The colour each coloured style uses (settings.json <c>themeColors</c>), set by the app when it applies a theme. Empty means Lila everywhere.</summary>
    public static IReadOnlyDictionary<string, ColorChoice> Colors { get; set; } = new Dictionary<string, ColorChoice>();

    /// <summary>True for styles that take a palette colour (every theme with a seed: Glass, Clay, Minimal).</summary>
    public static bool IsColor(string? id) => FindNormalized(id)?.Seed is not null;

    /// <summary>The seed the style is shown with under <see cref="Colors"/>, or null for Clásico.</summary>
    public static string? Seed(string? id) => IsColor(id) ? ThemeColors.Seed(ThemeColors.For(Colors, FindNormalized(id)!.Id)) : null;

    private static readonly Dictionary<(string Id, string Mode, string Seed), (ThemePalette Palette, ClayTokens? Clay, bool Adjusted)> recoloured = [];

    /// <summary>Recolours a coloured style to its seed with the shared palette engine (Palette.cs); cached per id, mode and seed.</summary>
    private static (ThemePalette Palette, ClayTokens? Clay, bool Adjusted) Recoloured(string id, string mode, string seed)
    {
        lock (recoloured)
        {
            if (recoloured.TryGetValue((id, mode, seed), out var hit)) return hit;
            var theme = definitions.Value.First(t => t.Id == id);
            var result = Palette.Transfer(Values(theme, mode), theme.Clay?.GetValueOrDefault(mode), seed);
            var palette = Build(id, mode, result.Tokens);
            var entry = (palette, result.Clay is { } c ? c with { Raised = palette.Raised } : null, result.Adjusted);
            if (recoloured.Count > 64) recoloured.Clear();
            recoloured[(id, mode, seed)] = entry;
            return entry;
        }
    }

    /// <summary>True when the active custom colour of <paramref name="id"/> had to be corrected for contrast (never reported for presets).</summary>
    public static bool Adjusted(string? id, string resolvedMode)
    {
        if (!IsColor(id) || ThemeColors.For(Colors, FindNormalized(id)!.Id).Custom is null) return false;
        var theme = FindNormalized(id)!;
        string mode = theme.Tokens.ContainsKey(resolvedMode) ? resolvedMode : theme.Modes[0];
        return Recoloured(theme.Id, mode, Seed(id)!).Adjusted;
    }

    public static ClayTokens? Clay(string? id, string resolvedMode)
    {
        var theme = FindNormalized(id);
        if (theme?.Clay is null || theme.Clay.Count == 0) return null;
        string mode = theme.Clay.ContainsKey(resolvedMode) ? resolvedMode : theme.Modes[0];
        if (theme.Seed is not null && Seed(theme.Id) is { } seed && seed != Palette.LilacSeed) return Recoloured(theme.Id, mode, seed).Clay;
        return theme.Clay.GetValueOrDefault(mode) is { } clay ? clay with { Raised = Get(theme.Id, mode).Raised } : null;
    }

    /// <summary>Raw tokens and clay block of a theme JSON and mode, without platform overrides: the reference the palette engine recolours.</summary>
    public static (IReadOnlyDictionary<string, string> Tokens, ClayTokens? Clay) Reference(string id, string resolvedMode)
    {
        var theme = definitions.Value.First(theme => theme.Id == id);
        string mode = theme.Tokens.ContainsKey(resolvedMode) ? resolvedMode : theme.Modes[0];
        return (theme.Tokens[mode], theme.Clay?.GetValueOrDefault(mode));
    }

    /// <summary>The bundled display font family of the theme (shared/fonts), or null when it uses the system font.</summary>
    public static string? DisplayFont(string? id) => FindNormalized(id)?.DisplayFont;

    /// <summary>A single-mode theme always uses it; "system" follows the operating system.</summary>
    public static string ResolveMode(string theme, string mode, bool systemDark)
    {
        var modes = Modes(IsKnown(theme) ? theme : ClassicId);
        if (modes.Count == 1) return modes[0];
        string wanted = mode is "light" or "dark" ? mode : systemDark ? "dark" : "light";
        return modes.Contains(wanted) ? wanted : modes[0];
    }

    /// <summary>True when the theme or the mode actually shown would change (Clásico or a matching "Sistema" never rebuild).</summary>
    public static bool Changes(string fromTheme, string fromResolved, string toTheme, string toMode, bool systemDark) =>
        fromTheme != (IsKnown(toTheme) ? toTheme : ClassicId) || fromResolved != ResolveMode(toTheme, toMode, systemDark);

    /// <summary>Like <see cref="Changes(string, string, string, string, bool)"/>, also true when the style's colour (seed) changes.</summary>
    public static bool Changes(string fromTheme, string fromResolved, string? fromSeed, string toTheme, string toMode, string? toSeed, bool systemDark) =>
        Changes(fromTheme, fromResolved, toTheme, toMode, systemDark) || fromSeed != toSeed;

    /// <summary>The palette to use; Clásico dark is the compiled <see cref="ThemePalette.Classic"/>, pinned to its JSON by tests.</summary>
    public static ThemePalette Get(string id, string resolvedMode)
    {
        string normalized = IsKnown(id) ? id : ClassicId;
        if (normalized == ClassicId && resolvedMode != "light") return ThemePalette.Classic;
        return FromJson(normalized, resolvedMode);
    }

    public static ThemePalette FromJson(string id, string resolvedMode)
    {
        var theme = definitions.Value.First(theme => theme.Id == id);
        string mode = theme.Tokens.ContainsKey(resolvedMode) ? resolvedMode : theme.Modes[0];
        if (theme.Seed is not null && Seed(id) is { } seed && seed != Palette.LilacSeed) return Recoloured(id, mode, seed).Palette;
        return Build(id, mode, Values(theme, mode));
    }

    private static Dictionary<string, string> Values(Definition theme, string mode)
    {
        var values = new Dictionary<string, string>(theme.Tokens[mode], StringComparer.Ordinal);
        if (theme.Platforms?.GetValueOrDefault("windows")?.GetValueOrDefault(mode) is { } overrides)
            foreach (var (key, value) in overrides) values[key] = value;
        return values;
    }

    private static ThemePalette Build(string id, string mode, IReadOnlyDictionary<string, string> tokens)
    {
        var values = new Dictionary<string, string>(tokens, StringComparer.OrdinalIgnoreCase);
        var constructor = typeof(ThemePalette).GetConstructors().Single(c => c.GetParameters().Length > 1);
        object?[] arguments = constructor.GetParameters()
            .Select(parameter => (object?)(values.TryGetValue(parameter.Name!, out var value) ? value
                : throw new InvalidDataException($"El tema {id} ({mode}) no define {parameter.Name}.")))
            .ToArray();
        return (ThemePalette)constructor.Invoke(arguments);
    }
}
