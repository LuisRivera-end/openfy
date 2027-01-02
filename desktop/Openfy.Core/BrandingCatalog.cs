using System.Text.Json;

namespace Openfy.Core;

public sealed record FontCatalogEntry(
    string Id,
    string? LabelKey,
    string Name,
    string Category,
    string? Web,
    string? Windows,
    string? Android);

/// <summary>
/// Shared catalog of font presets (shared/fonts/catalog.json).
/// </summary>
public static class BrandingCatalog
{
    public const string DefaultFont = "openfy";
    public const string CustomFontPrefix = "custom:";
    public const string SystemFontPrefix = "system:";
    public const long MaxCustomFontBytes = 20L * 1024 * 1024;

    private sealed record FontDocument(FontCatalogEntry[] Fonts);

    private static readonly Lazy<IReadOnlyList<FontCatalogEntry>> fonts = new(() =>
    {
        using var stream = typeof(BrandingCatalog).Assembly.GetManifestResourceStream("Openfy.Branding.fonts.json")!;
        return JsonSerializer.Deserialize<FontDocument>(stream, Contracts.Json)!.Fonts;
    });

    public static IReadOnlyList<FontCatalogEntry> Fonts => fonts.Value;
    public static IReadOnlyList<FontCatalogEntry> WindowsFontPresets =>
        fonts.Value.Where(font => !string.IsNullOrEmpty(font.Windows)).ToArray();

    public static bool IsCustomFontChoice(string? value) => IsHex16(value);

    private static bool IsHex16(string? value)
    {
        if (string.IsNullOrEmpty(value) || !value.StartsWith(CustomFontPrefix, StringComparison.Ordinal) || value.Length != CustomFontPrefix.Length + 16)
            return false;
        foreach (char c in value.AsSpan(CustomFontPrefix.Length))
            if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return false;
        return true;
    }

    public static bool IsSystemFontChoice(string? value) =>
        !string.IsNullOrEmpty(value) && value.StartsWith(SystemFontPrefix, StringComparison.Ordinal) && value.Length > SystemFontPrefix.Length;

    public static bool IsWindowsPresetId(string? value) =>
        !string.IsNullOrEmpty(value) && fonts.Value.Any(font => font.Id == value && !string.IsNullOrEmpty(font.Windows));

    public static string NormalizeWindowsFontChoice(string? value)
    {
        if (string.IsNullOrWhiteSpace(value)) return DefaultFont;
        if (IsWindowsPresetId(value) || IsHex16(value) || IsSystemFontChoice(value)) return value;
        return DefaultFont;
    }
}
