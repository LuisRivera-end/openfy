using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Openfy.Core;

namespace Openfy.Windows.Views;

internal static class MinimalVisuals
{
    internal const double ControlRadius = 4, PanelRadius = 8, PageTitle = 32, SectionTitle = 20;
    internal const string TintedText = "#F4F4F5", TintedLine = "#FFFFFF1F", TintedOutline = "#FFFFFF73";
    internal static ThemePalette Dark => Themes.Get(ThemeStartup.Theme, "dark");
    internal static Brush Clear => new SolidColorBrush(Microsoft.UI.Colors.Transparent);

    internal static double Pixel(FrameworkElement element) => 1 / (element.XamlRoot?.RasterizationScale ?? 1);

    internal static void Hairline(FrameworkElement element, Action<double> set)
    {
        element.UseLayoutRounding = true;
        set(Pixel(element));
        XamlRoot? root = null;
        global::Windows.Foundation.TypedEventHandler<XamlRoot, XamlRootChangedEventArgs> changed = (_, _) => set(Pixel(element));
        RoutedEventHandler loaded = (_, _) =>
        {
            if (root == element.XamlRoot) return;
            if (root != null) root.Changed -= changed;
            root = element.XamlRoot;
            if (root != null) root.Changed += changed;
            set(Pixel(element));
        };
        element.Loaded += loaded;
        Ui.OnRelease(element, () =>
        {
            element.Loaded -= loaded;
            if (root != null) root.Changed -= changed;
        });
    }

    internal static void Focus(FrameworkElement element, bool inward = false, Brush? color = null)
    {
        element.UseSystemFocusVisuals = true;
        element.FocusVisualPrimaryBrush = color ?? Ui.Brush(Ui.P.Focus);
        element.FocusVisualPrimaryThickness = new(2);
        element.FocusVisualSecondaryThickness = new(0);
        element.FocusVisualMargin = new(inward ? -2 : 2);
    }

    internal static void Flat(Button button, bool inward = false)
    {
        button.Background = Clear;
        button.Resources["ButtonBackgroundDisabled"] = Clear;
        button.BorderThickness = new(0);
        button.CornerRadius = new(inward ? PanelRadius : ControlRadius);
        ButtonStates(button, Ui.Brush(Ui.P.Raised), Ui.Brush(Ui.P.Raised));
        Focus(button, inward);
    }

    internal static void Outline(Button button, bool selected = false,
        SolidColorBrush? border = null, SolidColorBrush? foreground = null,
        SolidColorBrush? hover = null, SolidColorBrush? press = null,
        SolidColorBrush? pressedBorder = null, SolidColorBrush? focus = null)
    {
        border ??= Ui.Brush(selected ? Ui.P.ChipSelected : Ui.P.GlassBorder);
        foreground ??= Ui.Brush(Ui.P.Text);
        hover ??= Ui.Brush(Ui.P.Raised);
        button.Background = Clear;
        button.Resources["ButtonBackgroundDisabled"] = Clear;
        button.BorderBrush = border;
        button.Foreground = foreground;
        button.CornerRadius = new(ControlRadius);
        button.BorderThickness = new(1);
        ButtonStates(button, hover, press ?? hover, border, pressedBorder ?? border, foreground);
        Focus(button, color: focus);
    }

    internal static void Chip(Button button, bool selected)
    {
        Outline(button, selected);
        button.FontWeight = selected ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal;
    }

    internal static void Tab(Button button, bool selected, bool showStaticUnderline = true)
    {
        Flat(button);
        button.CornerRadius = new(0);
        var accent = Ui.Brush(Ui.P.Accent);
        var ink = selected ? accent : Ui.Brush(Ui.P.Text);
        button.Foreground = ink;
        button.BorderBrush = accent;
        button.BorderThickness = new(0, 0, 0, selected && showStaticUnderline ? 2 : 0);
        ButtonStates(button, Ui.Brush(Ui.P.Raised), Ui.Brush(Ui.P.Raised), accent, text: ink);
        button.FontWeight = selected ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal;
    }

    internal static void ButtonStates(Button button, SolidColorBrush hover, SolidColorBrush press,
        SolidColorBrush? outline = null, SolidColorBrush? pressedOutline = null, SolidColorBrush? text = null)
    {
        var states = StateBrushes.Register(button, "ButtonBackgroundPointerOver", "ButtonBackgroundPressed",
            "ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed", "ButtonForegroundPointerOver", "ButtonForegroundPressed");
        var clear = (SolidColorBrush)Clear;
        states.Follow(hover, "ButtonBackgroundPointerOver").Follow(press, "ButtonBackgroundPressed")
            .Follow(outline ?? clear, "ButtonBorderBrushPointerOver")
            .Follow(pressedOutline ?? outline ?? clear, "ButtonBorderBrushPressed")
            .Follow(text ?? Ui.Brush(Ui.P.Text), "ButtonForegroundPointerOver", "ButtonForegroundPressed");
    }

    internal static void Play(Button button, ThemePalette palette)
    {
        button.Background = Ui.Brush(palette.Accent);
        button.Foreground = Ui.Brush(palette.OnAccent);
        button.CornerRadius = new(ControlRadius);
        button.BorderThickness = new(0);
        ButtonStates(button, Ui.Brush(palette.AccentHover), Ui.Brush(palette.AccentPressed), text: (SolidColorBrush)button.Foreground);
        Focus(button, color: Ui.Brush(palette.Focus));
        if (button.Content is FrameworkElement icon) Ui.Tint(icon, button.Foreground);
    }

    internal static void PaintSlider(Slider slider, ThemePalette palette, bool tinted)
    {
        var outline = ArtistThemes.Color(tinted ? TintedOutline : palette.GlassBorder);
        var accent = ArtistThemes.Color(palette.Accent);
        var keys = new[] { "SliderTrackFill", "SliderTrackFillPointerOver", "SliderTrackFillPressed",
            "SliderTrackValueFill", "SliderTrackValueFillPointerOver", "SliderTrackValueFillPressed",
            "SliderThumbBackground", "SliderThumbBackgroundPointerOver", "SliderThumbBackgroundPressed",
            "SliderOuterThumbBackground", "SliderThumbBorderBrush" };
        // Adopt the existing Fill brushes before registering the rest of the template's state keys.
        StateBrushes.Adopt(slider, keys);
        var states = StateBrushes.Register(slider, keys);
        foreach (string key in keys)
            states.Set(key.StartsWith("SliderTrackFill") || key == "SliderThumbBorderBrush" ? outline : accent, key);
        slider.CornerRadius = new(ControlRadius);
        if (!slider.Resources.ContainsKey("SliderThumbCornerRadius"))
            slider.Resources["SliderThumbCornerRadius"] = new CornerRadius(2);
        slider.Background = (Brush)slider.Resources["SliderTrackFill"];
        Focus(slider, color: Ui.Brush(palette.Focus));
    }

    internal static void ShapeSwitch(ToggleSwitch toggle)
    {
        // Keep WinUI's drag thumb, keyboard handling and automation peer. Shape the named
        // template parts after the native template has been applied.
        void Apply(DependencyObject node)
        {
            if (node is Rectangle { Name: "OuterBorder" or "SwitchKnobBounds" or "SwitchKnobOff" } rect)
            {
                rect.RadiusX = rect.RadiusY = ControlRadius;
                if (rect.Name != "SwitchKnobOff" && rect.StrokeThickness > 0)
                    rect.StrokeThickness = Pixel(toggle);
            }
            else if (node is Border { Name: "SwitchKnobOn" } knob)
                knob.CornerRadius = new(ControlRadius);
            for (int i = 0; i < VisualTreeHelper.GetChildrenCount(node); i++)
                Apply(VisualTreeHelper.GetChild(node, i));
        }
        toggle.ApplyTemplate();
        Apply(toggle);
        Focus(toggle);
    }

    internal static void Scope(ResourceDictionary resources, ThemePalette palette)
    {
        var outline = Ui.Brush(palette.GlassBorder);
        var surface = Ui.Brush(palette.Surface);
        var raised = Ui.Brush(palette.Raised);
        var focus = Ui.Brush(palette.Focus);
        resources["ControlCornerRadius"] = new CornerRadius(ControlRadius);
        resources["OverlayCornerRadius"] = new CornerRadius(PanelRadius);
        resources["SliderThumbCornerRadius"] = new CornerRadius(2);
        resources["SliderHorizontalThumbWidth"] = resources["SliderHorizontalThumbHeight"] = 12d;
        resources["SliderTrackCornerRadius"] = new CornerRadius(ControlRadius);
        resources["FocusVisualPrimaryBrush"] = focus;
        resources["FocusVisualSecondaryThickness"] = new Thickness(0);
        foreach (string key in new[] { "MenuFlyoutPresenterBackground", "FlyoutPresenterBackground", "ComboBoxDropDownBackground",
            "ContentDialogBackground", "ToolTipBackground", "SolidBackgroundFillColorFlyoutBrush" })
            resources[key] = surface;
        foreach (string key in new[] { "MenuFlyoutPresenterBorderBrush", "FlyoutBorderBrush", "ComboBoxDropDownBorderBrush",
            "ContentDialogBorderBrush", "ToolTipBorderBrush" })
            resources[key] = outline;
        foreach (string state in new[] { "", "PointerOver", "Pressed" })
        {
            resources["ButtonBackground" + state] = state == "" ? Clear : raised;
            resources["ButtonBorderBrush" + state] = outline;
            resources["ComboBoxBackground" + state] = state == "" ? surface : raised;
            resources["ComboBoxBorderBrush" + state] = outline;
            resources["ToggleSwitchFillOff" + state] = state == "" ? surface : raised;
            resources["ToggleSwitchStrokeOff" + state] = outline;
            resources["ToggleSwitchKnobFillOff" + state] = Ui.Brush(palette.TextMuted);
            resources["CheckBoxCheckBackgroundStrokeUnchecked" + state] = outline;
            resources["CheckBoxCheckBackgroundFillUnchecked" + state] = state == "" ? surface : raised;
            resources["RadioButtonOuterEllipseStroke" + state] = outline;
            resources["RadioButtonOuterEllipseFill" + state] = state == "" ? surface : raised;
            resources["SliderTrackFill" + state] = outline;
            resources["SliderTrackValueFill" + state] = Ui.Brush(palette.Accent);
        }
        resources["TextControlBackground"] = surface;
        resources["TextControlBackgroundPointerOver"] = raised;
        resources["TextControlBackgroundFocused"] = surface;
        resources["TextControlBorderBrush"] = resources["TextControlBorderBrushPointerOver"] = outline;
        resources["TextControlBorderBrushFocused"] = focus;
    }
}
