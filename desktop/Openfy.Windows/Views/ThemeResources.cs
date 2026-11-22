using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;

namespace Openfy.Windows.Views;

/// <summary>
/// Recolours the application-wide brushes declared in App.xaml from the active palette. The brushes are
/// recoloured in place, never replaced, because controls hold references to them (see StateBrushes).
/// </summary>
public static class ThemeResources
{
    public static void Apply(ResourceDictionary resources, ThemePalette palette) => Write(resources, palette, add: false);

    /// <summary>
    /// Pins the same keys with new brushes in an element's own dictionary (they win over the application ones), for
    /// windows that keep fixed colours whatever the theme.
    /// </summary>
    public static void Override(ResourceDictionary resources, ThemePalette palette)
    {
        if (ThemePalette.Current == palette) return; // The application brushes already have these colours (Clásico).
        Write(resources, palette, add: true);
    }

    private static void Write(ResourceDictionary resources, ThemePalette palette, bool add)
    {
        void Set(string key, string color)
        {
            if (add) resources[key] = Ui.Brush(color);
            else if (resources.TryGetValue(key, out var value) && value is SolidColorBrush brush) brush.Color = Ui.Brush(color).Color;
        }
        string Overlay(byte alpha) => ThemePalette.WithAlpha(palette.Overlay, alpha);
        Set("OpenfyGreen", palette.Accent);
        Set("OpenfyBackground", palette.Bg);
        Set("AccentFillColorDefaultBrush", palette.Accent);
        Set("TextFillColorPrimaryBrush", palette.Text);
        Set("TextFillColorSecondaryBrush", palette.TextMuted);
        Set("ControlStrongStrokeColorDefaultBrush", Overlay(0x4D));
        Set("ButtonBackgroundPointerOver", Overlay(0x16));
        Set("ButtonBackgroundPressed", Overlay(0x20));
        Set("ButtonBorderBrushPointerOver", Overlay(0x10));
        Set("ButtonBorderBrushPressed", Overlay(0x10));
        Set("ButtonForegroundPointerOver", palette.Text);
        Set("ListViewItemBackgroundSelected", Overlay(0x08));
        Set("ListViewItemBackgroundSelectedPointerOver", Overlay(0x10));
        Set("ListViewItemBackgroundPointerOver", Overlay(0x0A));
        Set("TextControlBackground", Overlay(0x08));
        Set("TextControlBorderBrush", Overlay(0x15));
        Set("TextControlBorderBrushFocused", palette.Focus);
        Set("FocusVisualPrimaryBrush", palette.Focus);
        Set("FocusVisualSecondaryBrush", palette.Bg);
        resources["SystemAccentColor"] = Ui.Brush(palette.Accent).Color;
        if (add) return;
        // Switches otherwise take the Windows accent colour; themes give them their own accent and on-accent knob.
        // (Apply only runs for themes other than Clásico, so Clásico keeps the WinUI defaults.)
        foreach (var (state, color) in new[] { ("", palette.Accent), ("PointerOver", palette.AccentHover), ("Pressed", palette.AccentPressed) })
        {
            resources["ToggleSwitchFillOn" + state] = Ui.Brush(color);
            resources["ToggleSwitchStrokeOn" + state] = Ui.Brush(color);
            resources["ToggleSwitchKnobFillOn" + state] = Ui.Brush(palette.OnAccent);
        }
    }
}
