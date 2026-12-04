using System.Globalization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Openfy.Core;
using Openfy.Windows.Services;

namespace Openfy.Windows.Views;

/// <summary>
/// Personalización «Color» row (Colorful batch 4): the 12 presets drawn with their real accent in the active style and
/// mode, plus Personalizado with hue, saturation and brightness (HSV, as the PWA and Android pickers), a hex field and a
/// live preview. The swatches are RadioButtons inside a RadioButtons group (radio semantics and arrow keys). Choosing a
/// colour rebuilds the window like a theme change, so the custom sliders preview at once and apply when a drag ends.
/// </summary>
public sealed partial class MainWindow
{
    private const double SwatchSize = 34, SwatchHit = 44;

    private static readonly Lazy<ControlTemplate> swatchTemplate = new(() => (ControlTemplate)XamlReader.Load(
        "<ControlTemplate xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\" TargetType=\"RadioButton\">" +
        "<Border Background=\"Transparent\"><ContentPresenter Content=\"{TemplateBinding Content}\" HorizontalAlignment=\"Center\" VerticalAlignment=\"Center\"/></Border>" +
        "</ControlTemplate>"));

    private FrameworkElement ThemeColorSection(string style, Func<ColorChoice, Task> apply)
    {
        string resolved = Themes.Modes(style).Contains(ThemeStartup.Resolved) ? ThemeStartup.Resolved : Themes.Modes(style)[0];
        var (reference, referenceClay) = Themes.Reference(style, resolved);
        var current = ThemeColors.For(model.Settings.ThemeColors, style);
        bool spanish = I18n.CurrentLocale.StartsWith("es", StringComparison.OrdinalIgnoreCase);
        string PresetName(PalettePreset preset) => preset.Name.GetValueOrDefault(spanish ? "es" : "en") ?? preset.Id;
        string styleName = Themes.Name(style);
        string customLabel = I18n.T("settings.personalization.color.custom");
        string currentName = current.Preset is { } presetId && Palette.Presets.FirstOrDefault(p => p.Id == presetId) is { } chosen ? PresetName(chosen) : customLabel;

        var block = new StackPanel { Spacing = 10, Padding = new(0, 4, 0, 12) };
        var head = new Grid();
        head.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        head.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        head.Children.Add(Ui.Text(I18n.T("settings.personalization.color.title"), 15, true));
        var summary = Ui.Muted($"{styleName}: {currentName}", 12);
        summary.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(summary, 1); head.Children.Add(summary);
        block.Children.Add(head);

        var group = new RadioButtons { MaxColumns = Palette.Presets.Count + 1 };
        AutomationProperties.SetName(group, I18n.T("settings.personalization.color.groupLabel", ("style", styleName)));
        int selectedIndex = -1;
        for (int i = 0; i < Palette.Presets.Count; i++)
        {
            var preset = Palette.Presets[i];
            var tokens = Palette.Transfer(reference, referenceClay, preset.Seed).Tokens;
            bool selected = current.Preset == preset.Id;
            if (selected) selectedIndex = i;
            group.Items.Add(Swatch(Ui.Brush(tokens["accent"]), tokens["onAccent"], selected, PresetName(preset)));
        }

        // Personalizado: a hue ring with a plus glyph; selecting it opens the custom panel below the row.
        var hues = new LinearGradientBrush { StartPoint = new(0, 0), EndPoint = new(1, 1) };
        for (int i = 0; i <= 6; i++) hues.GradientStops.Add(new GradientStop { Offset = i / 6.0, Color = Ui.Brush(HsvToHex(i * 60, 0.55, 0.92)).Color });
        bool customSelected = current.Custom is not null;
        if (customSelected) selectedIndex = Palette.Presets.Count;
        var customSwatch = Swatch(hues, "#FFFFFF", customSelected, customLabel, plus: !customSelected);
        group.Items.Add(customSwatch);
        group.SelectedIndex = selectedIndex;
        block.Children.Add(group);

        var panel = CustomColorPanel(style, reference, referenceClay, current, apply);
        panel.Visibility = customSelected ? Visibility.Visible : Visibility.Collapsed;
        block.Children.Add(panel);

        SelectionChangedEventHandler changed = (_, _) =>
        {
            int index = group.SelectedIndex;
            if (index < 0) return;
            if (index == Palette.Presets.Count) { panel.Visibility = Visibility.Visible; return; }
            panel.Visibility = Visibility.Collapsed;
            if (current.Preset != Palette.Presets[index].Id) _ = apply(new ColorChoice(Preset: Palette.Presets[index].Id));
        };
        group.SelectionChanged += changed;
        Ui.OnRelease(group, () => group.SelectionChanged -= changed);
        customSwatch.Click += (_, _) => { if (customSelected) panel.Visibility = panel.Visibility == Visibility.Visible ? Visibility.Collapsed : Visibility.Visible; };

        SizeChangedEventHandler resized = (_, args) => group.MaxColumns = Math.Max(4, (int)(args.NewSize.Width / (SwatchHit + 6)));
        group.SizeChanged += resized; Ui.OnRelease(group, () => group.SizeChanged -= resized);
        return block;
    }

    private static RadioButton Swatch(Brush fill, string ink, bool selected, string name, bool plus = false)
    {
        var face = new Grid { Width = SwatchSize, Height = SwatchSize };
        face.Children.Add(new Ellipse { Fill = fill, Stroke = Ui.Brush(Ui.P.GlassBorder), StrokeThickness = 1 });
        if (selected || plus)
        {
            var glyph = Ui.Icon(selected ? "check" : "plus", 16);
            Ui.Tint(glyph, Ui.Brush(selected ? ink : "#FFFFFF"));
            glyph.HorizontalAlignment = HorizontalAlignment.Center; glyph.VerticalAlignment = VerticalAlignment.Center;
            face.Children.Add(glyph);
        }
        // The selection ring keeps a gap so it reads on any fill; selection is never shown by colour alone (check mark).
        var ring = new Border
        {
            Width = SwatchSize + 8, Height = SwatchSize + 8, CornerRadius = new((SwatchSize + 8) / 2), Padding = new(3),
            BorderBrush = selected ? Ui.Brush(Ui.P.Text) : null, BorderThickness = new(selected ? 2 : 0), Child = face,
            Tag = ClayVisuals.KeepGeometryTag
        };
        var button = new RadioButton
        {
            Template = swatchTemplate.Value, Content = ring, Width = SwatchHit + 2, Height = SwatchHit + 2, MinWidth = 0,
            Padding = new(0), UseSystemFocusVisuals = true, Tag = ClayVisuals.KeepGeometryTag, IsChecked = selected
        };
        AutomationProperties.SetName(button, name);
        ToolTipService.SetToolTip(button, name);
        return button;
    }

    /// <summary>HSV (hue 0–360, saturation and value 0–1) to #RRGGBB, as the PWA and Android pickers.</summary>
    private static string HsvToHex(double h, double s, double v)
    {
        h = ((h % 360) + 360) % 360;
        double c = v * s, x = c * (1 - Math.Abs(h / 60 % 2 - 1)), m = v - c;
        var (r, g, b) = h < 60 ? (c, x, 0d) : h < 120 ? (x, c, 0d) : h < 180 ? (0d, c, x) : h < 240 ? (0d, x, c) : h < 300 ? (x, 0d, c) : (c, 0d, x);
        static int B(double value) => (int)Math.Round(Math.Clamp(value, 0, 1) * 255);
        return string.Create(CultureInfo.InvariantCulture, $"#{B(r + m):X2}{B(g + m):X2}{B(b + m):X2}");
    }

    private static (double H, double S, double V) HexToHsv(string hex)
    {
        int n = int.Parse(hex.AsSpan(1, 6), NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture);
        double r = ((n >> 16) & 255) / 255.0, g = ((n >> 8) & 255) / 255.0, b = (n & 255) / 255.0;
        double max = Math.Max(r, Math.Max(g, b)), min = Math.Min(r, Math.Min(g, b)), d = max - min;
        double h = d == 0 ? 0 : max == r ? 60 * (((g - b) / d) % 6) : max == g ? 60 * ((b - r) / d + 2) : 60 * ((r - g) / d + 4);
        return ((h + 360) % 360, max == 0 ? 0 : d / max, max);
    }

    private StackPanel CustomColorPanel(string style, IReadOnlyDictionary<string, string> reference, ClayTokens? referenceClay, ColorChoice current, Func<ColorChoice, Task> apply)
    {
        string seed = ThemeColors.Seed(current);
        var (startHue, startSaturation, startValue) = HexToHsv(seed);
        var panel = new StackPanel { Spacing = 12, Padding = new(16), CornerRadius = new(Ui.IsClay ? ClayVisuals.ContainerRadius : 12), Background = Ui.Brush(Ui.P.Raised), BorderBrush = Ui.Brush(Ui.P.GlassBorder), BorderThickness = new(1) };
        panel.Children.Add(Ui.Text(I18n.T("settings.personalization.color.customTitle"), 14, true));

        Slider MakeSlider(string key, double max, double value)
        {
            var slider = new Slider { Minimum = 0, Maximum = max, StepFrequency = 1, Value = Math.Round(value), Header = I18n.T(key) };
            AutomationProperties.SetName(slider, I18n.T(key));
            return slider;
        }
        var hue = MakeSlider("settings.personalization.color.hue", 359, startHue);
        var tone = MakeSlider("settings.personalization.color.tone", 100, startSaturation * 100);
        var brightness = MakeSlider("settings.personalization.color.brightness", 100, startValue * 100);
        var hex = new TextBox { Text = seed, Header = I18n.T("settings.personalization.color.hex"), MaxLength = 7, Width = 140 };
        var applyButton = Ui.Button(I18n.T("settings.personalization.color.apply"), () => { });
        var error = Ui.Muted("", 12); error.Foreground = Ui.Brush(Ui.P.Danger); error.Visibility = Visibility.Collapsed;
        var notice = Ui.Muted(I18n.T("settings.personalization.color.adjusted"), 12); notice.Visibility = Visibility.Collapsed;
        AutomationProperties.SetLiveSetting(notice, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);

        // Live preview of the style with the candidate colour, drawn from the engine result.
        var preview = new Border { CornerRadius = new(10), Padding = new(12), BorderThickness = new(1) };
        var previewTitle = Ui.Text(I18n.T("settings.personalization.color.preview", ("style", Themes.Name(style))), 12, true);
        var previewCard = new Border { CornerRadius = new(8), Padding = new(10), Margin = new(0, 8, 0, 0) };
        var previewSong = Ui.Text("Luz de azotea", 13, true);
        var previewArtist = Ui.Text("Valeria Solís", 12);
        var previewPlay = new Border { Width = 34, Height = 34, CornerRadius = new(17), HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center };
        var cardGrid = new Grid(); var songText = new StackPanel { Spacing = 2 }; songText.Children.Add(previewSong); songText.Children.Add(previewArtist);
        cardGrid.Children.Add(songText); cardGrid.Children.Add(previewPlay); previewCard.Child = cardGrid;
        var previewStack = new StackPanel(); previewStack.Children.Add(previewTitle); previewStack.Children.Add(previewCard); preview.Child = previewStack;

        string candidate = seed;
        void Paint(string next)
        {
            candidate = next;
            var result = Palette.Transfer(reference, referenceClay, next);
            var t = result.Tokens;
            preview.Background = Ui.Brush(t["bg"]); preview.BorderBrush = Ui.Brush(t["frameEdge"]);
            previewTitle.Foreground = Ui.Brush(t["textMuted"]);
            previewCard.Background = Ui.Brush(t["surface"]);
            previewSong.Foreground = Ui.Brush(t["text"]); previewArtist.Foreground = Ui.Brush(t["textMuted"]);
            previewPlay.Background = Ui.Brush(t["accent"]);
            notice.Visibility = result.Adjusted ? Visibility.Visible : Visibility.Collapsed;
        }

        // A colour change rebuilds the window, so it never happens mid-drag: pointer drags apply on release, keyboard
        // changes after a short pause.
        bool dragging = false;
        var debounce = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(600) };
        debounce.Tick += (_, _) =>
        {
            debounce.Stop();
            if (dragging) return;
            if (candidate != ThemeColors.Seed(current)) _ = apply(new ColorChoice(Custom: candidate));
        };
        Ui.OnRelease(panel, debounce.Stop);
        bool syncing = false;
        void FromSliders()
        {
            if (syncing) return;
            string next = HsvToHex(hue.Value, tone.Value / 100, brightness.Value / 100);
            syncing = true; hex.Text = next; syncing = false;
            error.Visibility = Visibility.Collapsed;
            Paint(next);
            debounce.Stop(); debounce.Start();
        }
        foreach (var slider in new[] { hue, tone, brightness })
        {
            slider.ValueChanged += (_, _) => FromSliders();
            slider.AddHandler(UIElement.PointerPressedEvent, new PointerEventHandler((_, _) => dragging = true), handledEventsToo: true);
            slider.AddHandler(UIElement.PointerReleasedEvent, new PointerEventHandler((_, _) => { dragging = false; debounce.Stop(); debounce.Start(); }), handledEventsToo: true);
            slider.AddHandler(UIElement.PointerCaptureLostEvent, new PointerEventHandler((_, _) => { if (!dragging) return; dragging = false; debounce.Stop(); debounce.Start(); }), handledEventsToo: true);
        }

        void ApplyHex()
        {
            if (Palette.NormalizeSeed(hex.Text) is not { } typed)
            {
                error.Text = I18n.T("settings.personalization.color.invalidHex");
                error.Visibility = Visibility.Visible;
                return;
            }
            error.Visibility = Visibility.Collapsed;
            var (h, s, v) = HexToHsv(typed);
            syncing = true; hue.Value = Math.Round(h); tone.Value = Math.Round(s * 100); brightness.Value = Math.Round(v * 100); syncing = false;
            Paint(typed);
            debounce.Stop();
            _ = apply(new ColorChoice(Custom: typed));
        }
        applyButton.Click += (_, _) => ApplyHex();
        hex.KeyDown += (_, args) => { if (args.Key == global::Windows.System.VirtualKey.Enter) { args.Handled = true; ApplyHex(); } };

        var hexRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Bottom };
        hexRow.Children.Add(hex); applyButton.VerticalAlignment = VerticalAlignment.Bottom; hexRow.Children.Add(applyButton);
        var controls = new StackPanel { Spacing = 8 };
        foreach (var element in new FrameworkElement[] { hue, tone, brightness, hexRow, error, notice }) controls.Children.Add(element);
        var layout = new Grid { ColumnSpacing = 16 };
        layout.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        layout.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        layout.Children.Add(controls);
        Grid.SetColumn(preview, 1); layout.Children.Add(preview);
        panel.Children.Add(layout);
        Paint(seed);
        return panel;
    }
}
