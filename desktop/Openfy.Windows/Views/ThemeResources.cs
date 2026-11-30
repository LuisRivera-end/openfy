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
    private const string FixedScopeKey = "OpenfyFixedPalette";
    private static Dictionary<string, global::Windows.UI.Color>? classicSnapshot;

    internal static bool IsFixedPaletteTree(DependencyObject? node)
    {
        while (node != null)
        {
            if (node is FrameworkElement fe && fe.Resources.ContainsKey(FixedScopeKey))
                return true;
            node = VisualTreeHelper.GetParent(node);
        }
        return false;
    }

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
            rootResources["ToggleSwitchFillOn" + state] = Ui.Brush(Ui.IsClay ? palette.Accent : color);
            rootResources["ToggleSwitchStrokeOn" + state] = Ui.Brush(Ui.IsClay ? palette.Accent : color);
            rootResources["ToggleSwitchKnobFillOn" + state] = Ui.Brush(Ui.IsClay ? palette.Raised : palette.OnAccent);
        }
        if (Ui.IsMinimal) MinimalVisuals.Scope(rootResources, palette);
        if (Ui.IsClay)
        {
            var border = Ui.Brush(palette.GlassBorder);
            var surface = Ui.Brush(palette.Surface);
            var raised = Ui.Brush(palette.Raised);
            var focus = Ui.Brush(palette.Focus);
            var onAccent = Ui.Brush(palette.OnAccent);
            var pressedSurface = new SolidColorBrush(ClayVisuals.PressedColor(palette.Surface));
            rootResources["ControlCornerRadius"] = new CornerRadius(14);
            rootResources["OverlayCornerRadius"] = new CornerRadius(ClayVisuals.ContainerRadius);
            rootResources["FocusVisualPrimaryBrush"] = focus;
            rootResources["FocusVisualSecondaryBrush"] = Ui.Brush(palette.Bg);
            rootResources["AccentFillColorSecondaryBrush"] = Ui.Brush(palette.AccentHover);
            rootResources["AccentFillColorTertiaryBrush"] = Ui.Brush(palette.AccentPressed);
            rootResources["TextOnAccentFillColorPrimaryBrush"] = onAccent;
            rootResources["TextOnAccentFillColorSecondaryBrush"] = onAccent;
            // Switches, selects, inputs, checkboxes, and radio controls get explicit >= 3:1 borders & opaque clay fills.
            foreach (var state in new[] { "", "PointerOver", "Pressed" })
            {
                string accentState = state == "PointerOver" ? palette.AccentHover : state == "Pressed" ? palette.AccentPressed : palette.Accent;
                var accentBrush = Ui.Brush(accentState);
                rootResources["ToggleSwitchFillOff" + state] = state == "Pressed" ? pressedSurface : raised;
                rootResources["ToggleSwitchStrokeOff" + state] = border;
                rootResources["ToggleSwitchKnobFillOff" + state] = Ui.Brush(palette.TextMuted);
                rootResources["CheckBoxCheckBackgroundStrokeUnchecked" + state] = border;
                rootResources["CheckBoxCheckBackgroundFillUnchecked" + state] = state == "Pressed" ? pressedSurface : surface;
                rootResources["CheckBoxCheckBackgroundFillChecked" + state] = accentBrush;
                rootResources["CheckBoxCheckBackgroundStrokeChecked" + state] = accentBrush;
                rootResources["CheckBoxCheckGlyphForegroundChecked" + state] = onAccent;
                rootResources["CheckBoxCheckBackgroundFillIndeterminate" + state] = accentBrush;
                rootResources["CheckBoxCheckBackgroundStrokeIndeterminate" + state] = accentBrush;
                rootResources["CheckBoxCheckGlyphForegroundIndeterminate" + state] = onAccent;
                rootResources["RadioButtonOuterEllipseStroke" + state] = border;
                rootResources["RadioButtonOuterEllipseFill" + state] = state == "Pressed" ? pressedSurface : surface;
                rootResources["RadioButtonOuterEllipseCheckedFill" + state] = accentBrush;
                rootResources["RadioButtonOuterEllipseCheckedStroke" + state] = accentBrush;
                rootResources["RadioButtonCheckGlyphFill" + state] = onAccent;
            }
            var disabledOnAccent = Ui.Brush(ThemePalette.WithAlpha(palette.OnAccent, 0x99));
            rootResources["CheckBoxCheckGlyphForegroundCheckedDisabled"] = disabledOnAccent;
            rootResources["CheckBoxCheckGlyphForegroundIndeterminateDisabled"] = disabledOnAccent;
            rootResources["RadioButtonCheckGlyphFillDisabled"] = disabledOnAccent;
            rootResources["TextControlBackground"] = surface;
            rootResources["TextControlBackgroundPointerOver"] = raised;
            rootResources["TextControlBackgroundFocused"] = surface;
            rootResources["TextControlBorderBrush"] = border;
            rootResources["TextControlBorderBrushPointerOver"] = border;
            rootResources["TextControlBorderBrushFocused"] = focus;
            rootResources["ComboBoxBackground"] = surface;
            rootResources["ComboBoxBackgroundPointerOver"] = raised;
            rootResources["ComboBoxBackgroundPressed"] = pressedSurface;
            rootResources["ComboBoxBorderBrush"] = border;
            rootResources["ComboBoxBorderBrushPointerOver"] = border;
            rootResources["ComboBoxBorderBrushPressed"] = focus;
            rootResources["ComboBoxDropDownBackground"] = surface;
            rootResources["ComboBoxDropDownBorderBrush"] = border;
        }
    }

    /// <summary>
    /// Pins the same keys with new brushes in an element's own dictionary (they win over the application ones), for
    /// windows that keep fixed colours whatever the theme.
    /// </summary>
    public static void Override(ResourceDictionary resources, ThemePalette palette)
    {
        resources[FixedScopeKey] = true;
        Write(resources, palette, add: true);
    }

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
