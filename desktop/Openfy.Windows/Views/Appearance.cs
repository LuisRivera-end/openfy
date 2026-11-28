using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Openfy.Windows.Views;

/// <summary>Applies presentation without replacing windows or the audio model.</summary>
public static class Appearance
{
    private sealed record ElementStyle(Action Apply, bool PreserveTemplate);
    // Stored on the XAML element itself so CsWinRT wrapper recycling never drops a control's style callback.
    private static readonly DependencyProperty StyleProperty = DependencyProperty.RegisterAttached(
        "OpenfyAppearanceStyle", typeof(object), typeof(Appearance), new PropertyMetadata(null));

    internal static void SetStyle(FrameworkElement element, Action apply, bool preserveTemplate = false)
    {
        element.SetValue(StyleProperty, new ElementStyle(apply, preserveTemplate));
        apply();
    }

    internal static void Release(FrameworkElement element) => element.ClearValue(StyleProperty);

    public static void Attach(FrameworkElement root)
    {
        RoutedEventHandler loaded = (_, _) => Apply(root);
        root.Loaded += loaded;
        Ui.OnRelease(root, () => root.Loaded -= loaded);
        Apply(root);
    }

    public static void Apply(DependencyObject node)
    {
        // Each step is idempotent when dynamic content is styled repeatedly.
        if (node is FrameworkElement element && element.GetValue(StyleProperty) is ElementStyle style)
        {
            style.Apply();
            if (style.PreserveTemplate) return;
        }
        else
            ApplyDefaults(node);
        for (int i = 0; i < VisualTreeHelper.GetChildrenCount(node); i++) Apply(VisualTreeHelper.GetChild(node, i));
    }

    private static void ApplyDefaults(DependencyObject node)
    {
        bool minimal = Ui.IsMinimal && !ThemeResources.IsFixedPaletteTree(node);
        if (minimal)
        {
            if (node is UIElement visual)
            {
                if (visual.Shadow != null) visual.Shadow = null;
                if (visual.Translation != System.Numerics.Vector3.Zero) visual.Translation = System.Numerics.Vector3.Zero;
            }
            if (node is ToggleSwitch toggle) MinimalVisuals.ShapeSwitch(toggle);
            if (node is Control control && control is not ToggleSwitch)
            {
                if (control.CornerRadius.TopLeft > MinimalVisuals.ControlRadius && control is not Button)
                    control.CornerRadius = new(MinimalVisuals.ControlRadius);
                if (control.IsTabStop && control.ReadLocalValue(FrameworkElement.FocusVisualPrimaryBrushProperty) == DependencyProperty.UnsetValue)
                    MinimalVisuals.Focus(control, inward: control is ListViewItem or GridViewItem);
            }
            if (node is Border { CornerRadius.TopLeft: > MinimalVisuals.PanelRadius } panel)
                panel.CornerRadius = new(MinimalVisuals.PanelRadius);
        }
        if (node is TextBlock text)
        {
            if (ThemeStartup.CustomFont is { } customFont) text.FontFamily = customFont;
            if (minimal)
            {
                if (text.FontWeight.Weight > 600) text.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
                if (text.FontSize is >= 18 and < 28 && !Equals(text.Tag, "display")) text.FontSize = MinimalVisuals.SectionTitle;
            }
            else if (!Equals(text.Tag, "display"))
                text.FontSize = text.FontSize switch { >= 48 => 48, >= 30 => 32, >= 18 => 22, >= 13 => 14, >= 11 => 12, _ => text.FontSize };
        }
        bool clay = Ui.IsClay && !ThemeResources.IsFixedPaletteTree(node);
        if (clay && node is ToggleSwitch claySwitch)
            ClayVisuals.StyleSwitch(claySwitch);
        if (!minimal && !clay && node is Border border && border.CornerRadius.TopLeft >= 10 && !Equals(border.Tag, "home-artwork") && !Equals(border.Tag, "ambient-preview") && !Equals(border.Tag, "loading-placeholder") && !Equals(border.Tag, ClayVisuals.KeepGeometryTag)) {
            border.CornerRadius = new(16);
            border.Background = border.Background is AcrylicBrush && Ui.IsLiquid ? Ui.Glass(Ui.P.GlassSolid, .8) : Ui.Brush(Ui.P.Surface);
        }
        if (!minimal && !clay && node is Button button && button.CornerRadius.TopLeft > 0 && (button.Width != button.Height || double.IsNaN(button.Width)))
            button.CornerRadius = new(12);
        if (node is Grid grid && grid.Padding.Left == 9 && grid.Padding.Top == 9)
            grid.Padding = new(12);
    }
}
