using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;

namespace Openfy.Windows.Views;

/// <summary>
/// Recolours the application-wide brushes declared in App.xaml from the active palette. The brushes are
/// recoloured in place, never replaced, because controls hold references to them (see StateBrushes).
/// Keys that would be added or replaced (ToggleSwitch* and SystemAccentColor) are scoped to each new window root.
/// </summary>
public static class ThemeResources
{
    private static Dictionary<string, global::Windows.UI.Color>? classicSnapshot;

    private static IEnumerable<(string Key, string Color)> BrushEntries(ThemePalette palette)
    {
        string Overlay(byte alpha) => ThemePalette.WithAlpha(palette.Overlay, alpha);
        return [
            ("OpenfyGreen", palette.Accent),
            ("OpenfyBackground", palette.Bg),
            ("AccentFillColorDefaultBrush", palette.Accent),
            ("TextFillColorPrimaryBrush", palette.Text),
            ("TextFillColorSecondaryBrush", palette.TextMuted),
            ("ControlStrongStrokeColorDefaultBrush", Overlay(0x4D)),
            ("ButtonBackgroundPointerOver", Overlay(0x16)),
            ("ButtonBackgroundPressed", Overlay(0x20)),
            ("ButtonBorderBrushPointerOver", Overlay(0x10)),
            ("ButtonBorderBrushPressed", Overlay(0x10)),
            ("ButtonForeground", palette.Text),
            ("ButtonForegroundPointerOver", palette.Text),
            ("ButtonForegroundPressed", palette.Text),
            ("ButtonForegroundDisabled", ThemePalette.WithAlpha(palette.Text, 0x66)),
            ("ListViewItemBackgroundSelected", Overlay(0x08)),
            ("ListViewItemBackgroundSelectedPointerOver", Overlay(0x10)),
            ("ListViewItemBackgroundPointerOver", Overlay(0x0A)),
            ("TextControlBackground", Overlay(0x08)),
            ("TextControlBorderBrush", Overlay(0x15)),
            ("TextControlBorderBrushFocused", palette.Focus),
            ("FocusVisualPrimaryBrush", palette.Focus),
            ("FocusVisualSecondaryBrush", palette.Bg),
        ];
    }

    /// <summary>Captures the original Clásico brush colours from App.xaml before any theme is applied.</summary>
    public static void Snapshot(ResourceDictionary resources)
    {
        if (classicSnapshot != null) return;
        classicSnapshot = [];
        foreach (var (key, _) in BrushEntries(ThemePalette.Classic))
            if (resources.TryGetValue(key, out var value) && value is SolidColorBrush brush)
                classicSnapshot[key] = brush.Color;
    }

    public static void ApplyFont(ResourceDictionary resources, FontFamily? customFont) =>
        resources["ContentControlThemeFontFamily"] = customFont ?? new FontFamily("Segoe UI Variable Text");

    public static void Apply(ResourceDictionary resources, ThemePalette palette)
    {
        if (palette == ThemePalette.Classic && classicSnapshot != null)
        {
            foreach (var (key, color) in classicSnapshot)
                if (resources.TryGetValue(key, out var value) && value is SolidColorBrush brush)
                    brush.Color = color;
            return;
        }
        Write(resources, palette, add: false);
    }

    /// <summary>
    /// Writes keys that cannot be recoloured in place (ToggleSwitch brushes and SystemAccentColor) into a new
    /// window root's dictionary before its controls are created. Clásico keeps the WinUI defaults.
    /// </summary>
    public static void Scope(ResourceDictionary rootResources, ThemePalette palette)
    {
        if (palette == ThemePalette.Classic) return;
        rootResources["SystemAccentColor"] = Ui.Brush(palette.Accent).Color;
        // Switches otherwise take the Windows accent colour; themes give them their own accent and on-accent knob.
        foreach (var (state, color) in new[] { ("", palette.Accent), ("PointerOver", palette.AccentHover), ("Pressed", palette.AccentPressed) })
        {
            rootResources["ToggleSwitchFillOn" + state] = Ui.Brush(color);
            rootResources["ToggleSwitchStrokeOn" + state] = Ui.Brush(color);
            rootResources["ToggleSwitchKnobFillOn" + state] = Ui.Brush(palette.OnAccent);
        }
    }

    /// <summary>
    /// Pins the same keys with new brushes in an element's own dictionary (they win over the application ones), for
    /// windows that keep fixed colours whatever the theme.
    /// </summary>
    public static void Override(ResourceDictionary resources, ThemePalette palette) =>
        Write(resources, palette, add: true);

    private static void Write(ResourceDictionary resources, ThemePalette palette, bool add)
    {
        foreach (var (key, color) in BrushEntries(palette))
        {
            if (add) resources[key] = Ui.Brush(color);
            else if (resources.TryGetValue(key, out var value) && value is SolidColorBrush brush) brush.Color = Ui.Brush(color).Color;
        }
        if (add) resources["SystemAccentColor"] = Ui.Brush(palette.Accent).Color;
    }
}
