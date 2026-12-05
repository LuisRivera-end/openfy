using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;
using Openfy.Windows.Services;
using UISettings = global::Windows.UI.ViewManagement.UISettings;
using UIColorType = global::Windows.UI.ViewManagement.UIColorType;

namespace Openfy.Windows.Views;

/// <summary>
/// Chooses the palette, logo, and font before any window exists, from the saved Personalización settings,
/// so the splash and the main window open in the right appearance, and updates them live.
/// </summary>
public static class ThemeStartup
{
    public static string Theme { get; private set; } = Themes.ClassicId;
    public static string Mode { get; private set; } = Themes.SystemMode;
    public static string Resolved { get; private set; } = "dark";
    public static string LogoChoice { get; private set; } = BrandingCatalog.AutoLogo;
    public static ResolvedWindowsLogo Logo { get; private set; } = new(
        Path.Combine(AppContext.BaseDirectory, "Assets", "Openfy.png"),
        Path.Combine(AppContext.BaseDirectory, "Assets", "Openfy.ico"),
        false,
        "classic");
    public static string FontChoice { get; private set; } = BrandingCatalog.DefaultFont;
    public static FontFamily? CustomFont { get; private set; }
    public static bool Light => Resolved == "light";
    public static ElementTheme ElementTheme => Light ? ElementTheme.Light : ElementTheme.Dark;

    /// <summary>Windows' app mode: a light background colour means light mode.</summary>
    public static bool SystemDark()
    {
        try { var background = new UISettings().GetColorValue(UIColorType.Background); return background.R + background.G + background.B < 384; }
        catch { return true; }
    }

    /// <summary>Never throws: an unreadable settings file or theme opens Openfy in Clásico.</summary>
    public static void Load(string stateDirectory)
    {
        Branding.SyncUserFonts(stateDirectory);
        try
        {
            var settings = JsonSerializer.Deserialize<DesktopSettings>(File.ReadAllText(Path.Combine(stateDirectory, "settings.json")), Contracts.Json);
            Select(settings?.Theme ?? Themes.ClassicId, settings?.ThemeMode ?? Themes.SystemMode, settings?.ThemeColors);
            SelectLogo(settings?.Logo ?? BrandingCatalog.AutoLogo, stateDirectory);
            SelectFont(settings?.Font ?? BrandingCatalog.DefaultFont, stateDirectory);
        }
        catch (Exception error)
        {
            LoadError = error is FileNotFoundException or DirectoryNotFoundException ? null : error;
            try { Select(Themes.ClassicId, Themes.SystemMode); } catch { ThemePalette.Current = ThemePalette.Classic; }
            SelectLogo(BrandingCatalog.AutoLogo, stateDirectory);
            SelectFont(BrandingCatalog.DefaultFont, stateDirectory);
        }
    }

    /// <summary>Why the saved theme could not be read (logged once the session log exists); null when there was simply no file.</summary>
    public static Exception? LoadError { get; private set; }

    /// <summary>The seed the active style is shown with (null for Clásico).</summary>
    public static string? Seed { get; private set; }

    /// <summary>Selects style, mode and (when given) the per-style colours; the palette is recoloured by <see cref="Themes"/>.</summary>
    public static void Select(string theme, string mode, IReadOnlyDictionary<string, ColorChoice>? colors = null)
    {
        if (colors != null) Themes.Colors = new Dictionary<string, ColorChoice>(colors);
        string migrated = ThemeColors.MigrateThemeId(theme, "windows") ?? theme;
        Theme = Themes.IsKnown(migrated) ? migrated : Themes.ClassicId;
        Seed = Themes.Seed(Theme);
        Mode = mode is "light" or "dark" ? mode : Themes.SystemMode;
        Resolved = Themes.ResolveMode(Theme, Mode, SystemDark());
        ThemePalette.Current = Themes.Get(Theme, Resolved);
    }

    public static void SelectLogo(string logoChoice, string stateDirectory)
    {
        LogoChoice = BrandingCatalog.NormalizeLogoChoice(logoChoice);
        Logo = Branding.ResolveLogo(LogoChoice, Theme, Resolved, stateDirectory);
    }

    public static void SelectFont(string fontChoice, string stateDirectory)
    {
        FontChoice = BrandingCatalog.NormalizeWindowsFontChoice(fontChoice);
        var (_, singleFont) = Branding.ResolveFontFamily(FontChoice, stateDirectory);
        CustomFont = singleFont;
    }

    /// <summary>True when style, shown mode or the style's colour would change.</summary>
    public static bool Changes(string theme, string mode, IReadOnlyDictionary<string, ColorChoice> colors)
    {
        string? toSeed = Themes.IsColor(theme) ? ThemeColors.Seed(ThemeColors.For(colors, theme)) : null;
        return Themes.Changes(Theme, Resolved, Seed, theme, mode, toSeed, SystemDark());
    }

    public static bool FontChanges(string fontChoice, string stateDirectory)
    {
        string normalized = BrandingCatalog.NormalizeWindowsFontChoice(fontChoice);
        if (normalized != FontChoice) return true;
        var (_, next) = Branding.ResolveFontFamily(normalized, stateDirectory);
        return (next?.Source ?? "") != (CustomFont?.Source ?? "");
    }
}
