using System.Text.Json;

namespace Openfy.Core;

public sealed record OfficialLogoDefinition(
    string Id,
    string LabelKey,
    string[] ThemeIds,
    string Bg,
    string Accent,
    string? LightBg,
    string? LightAccent,
    string WindowsPrefix,
    string AndroidDrawable,
    string AndroidAlias);

public sealed record FontCatalogEntry(
    string Id,
    string? LabelKey,
    string Name,
    string Category,
    string? Web,
    string? Windows,
    string? Android);

/// <summary>
/// Shared catalog of official logos (shared/branding/logos.json) and font presets (shared/fonts/catalog.json).
/// </summary>
public static class BrandingCatalog
{
    public const string AutoLogo = "auto";
    public const string CustomLogo = "custom";
    public const string DefaultFont = "openfy";
    public const string CustomFontPrefix = "custom:";
    public const string SystemFontPrefix = "system:";
    public const long MaxCustomFontBytes = 20L * 1024 * 1024;
    public const long MaxCustomLogoBytes = 5L * 1024 * 1024;

    private sealed record LogoDocument(OfficialLogoDefinition[] Logos);
    private sealed record FontDocument(FontCatalogEntry[] Fonts);

    private static readonly Lazy<IReadOnlyList<OfficialLogoDefinition>> logos = new(() =>
    {
        using var stream = typeof(BrandingCatalog).Assembly.GetManifestResourceStream("Openfy.Branding.logos.json")!;
        return JsonSerializer.Deserialize<LogoDocument>(stream, Contracts.Json)!.Logos;
    });

    private static readonly Lazy<IReadOnlyList<FontCatalogEntry>> fonts = new(() =>
    {
        using var stream = typeof(BrandingCatalog).Assembly.GetManifestResourceStream("Openfy.Branding.fonts.json")!;
        return JsonSerializer.Deserialize<FontDocument>(stream, Contracts.Json)!.Fonts;
    });

    public static IReadOnlyList<OfficialLogoDefinition> Logos => logos.Value;
    public static IReadOnlyList<FontCatalogEntry> Fonts => fonts.Value;
    public static IReadOnlyList<FontCatalogEntry> WindowsFontPresets =>
        fonts.Value.Where(font => !string.IsNullOrEmpty(font.Windows)).ToArray();

    public static bool IsOfficialLogoId(string? value) =>
        !string.IsNullOrEmpty(value) && logos.Value.Any(logo => logo.Id == value);

    public static bool IsValidLogoChoice(string? value) =>
        value is AutoLogo or CustomLogo || IsOfficialLogoId(value);

    public static string NormalizeLogoChoice(string? value) =>
        IsValidLogoChoice(value) ? value! : AutoLogo;

    public static OfficialLogoDefinition LogoForTheme(string themeId) =>
        logos.Value.FirstOrDefault(logo => logo.ThemeIds.Contains(themeId)) ?? logos.Value[0];

    public static OfficialLogoDefinition LogoById(string id) =>
        logos.Value.FirstOrDefault(logo => logo.Id == id) ?? logos.Value[0];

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

    public static (string PngAsset, string IcoAsset, string Variant) ResolveWindowsAssets(string logoChoice, string themeId, string resolvedMode, bool hasCustom)
    {
        string normalized = NormalizeLogoChoice(logoChoice);
        if (normalized == CustomLogo && hasCustom) return ("custom.png", "custom.ico", CustomLogo);
        var official = normalized is AutoLogo or CustomLogo ? LogoForTheme(themeId) : LogoById(normalized);
        bool useLight = resolvedMode == "light" && !string.IsNullOrEmpty(official.LightBg) && !string.IsNullOrEmpty(official.LightAccent);
        string png = useLight ? $"{official.WindowsPrefix}-light.png" : $"{official.WindowsPrefix}.png";
        string ico = $"{official.WindowsPrefix}.ico";
        return (png, ico, useLight ? $"{official.Id}-light" : official.Id);
    }

    /// <summary>
    /// Returns the normalised page tint seed for the in-app sidebar logo when a tinted artist/album page is open,
    /// or null when the logo should keep its global variant (no tint, custom image, or explicit classic green).
    /// </summary>
    public static string? ResolvePageTintLogoSeed(string logoChoice, bool isCustom, string? pageTintHex)
    {
        if (isCustom) return null;
        if (string.Equals(NormalizeLogoChoice(logoChoice), "classic", StringComparison.OrdinalIgnoreCase)) return null;
        return Palette.NormalizeSeed(pageTintHex);
    }
}
