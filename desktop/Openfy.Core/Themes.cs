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
        string? DisplayFont = null);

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

    public static ClayTokens? Clay(string? id, string resolvedMode)
    {
        var theme = FindNormalized(id);
        if (theme?.Clay is null || theme.Clay.Count == 0) return null;
        string mode = theme.Clay.ContainsKey(resolvedMode) ? resolvedMode : theme.Modes[0];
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
        var values = new Dictionary<string, string>(theme.Tokens[mode], StringComparer.OrdinalIgnoreCase);
        if (theme.Platforms?.GetValueOrDefault("windows")?.GetValueOrDefault(mode) is { } overrides)
            foreach (var (key, value) in overrides) values[key] = value;
        var constructor = typeof(ThemePalette).GetConstructors().Single(c => c.GetParameters().Length > 1);
        object?[] arguments = constructor.GetParameters()
            .Select(parameter => (object?)(values.TryGetValue(parameter.Name!, out var value) ? value
                : throw new InvalidDataException($"El tema {id} ({mode}) no define {parameter.Name}.")))
            .ToArray();
        return (ThemePalette)constructor.Invoke(arguments);
    }
}
