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
    public static void Apply(ResourceDictionary resources, ThemePalette palette)
    {
        void Set(string key, string color) { if (resources.TryGetValue(key, out var value) && value is SolidColorBrush brush) brush.Color = Ui.Brush(color).Color; }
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
    }
}
