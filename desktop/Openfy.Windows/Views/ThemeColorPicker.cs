using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Openfy.Core;
using Openfy.Windows.Services;

namespace Openfy.Windows.Views;

/// <summary>
/// Personalización «Color» row (Colorful batch 4): the 12 presets drawn with their real accent in the active style and
/// mode, plus Personalizado with hue/intensity sliders, a hex field and a live preview. Choosing a colour rebuilds the
/// window like a theme change; slider moves preview at once and apply after a short pause.
/// </summary>
public sealed partial class MainWindow
{
    private const double SwatchSize = 34, SwatchHit = 44;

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

        var row = new VariableSizedWrapGrid { Orientation = Orientation.Horizontal, ItemWidth = SwatchHit + 4, ItemHeight = SwatchHit + 4 };
        AutomationProperties.SetName(row, I18n.T("settings.personalization.color.groupLabel", ("style", styleName)));
        foreach (var preset in Palette.Presets)
        {
            var tokens = Palette.Transfer(reference, referenceClay, preset.Seed).Tokens;
            bool selected = current.Preset == preset.Id;
            var swatch = Swatch(new SolidColorBrush(Ui.Brush(tokens["accent"]).Color), tokens["onAccent"], selected, PresetName(preset));
            swatch.Click += (_, _) => { if (!selected) _ = apply(new ColorChoice(Preset: preset.Id)); };
            row.Children.Add(swatch);
        }

        // Personalizado: a hue ring with a plus glyph opens the custom panel below the row.
        var hues = new LinearGradientBrush { StartPoint = new(0, 0), EndPoint = new(1, 1) };
        for (int i = 0; i <= 6; i++) hues.GradientStops.Add(new GradientStop { Offset = i / 6.0, Color = Ui.Brush(Palette.FromOklch(0.75, 0.13, i * 60)).Color });
        bool customSelected = current.Custom is not null;
        var customSwatch = Swatch(hues, "#FFFFFF", customSelected, customLabel, plus: !customSelected);
        row.Children.Add(customSwatch);
        block.Children.Add(row);

        var panel = CustomColorPanel(style, resolved, reference, referenceClay, current, apply);
        panel.Visibility = customSelected ? Visibility.Visible : Visibility.Collapsed;
        customSwatch.Click += (_, _) => panel.Visibility = panel.Visibility == Visibility.Visible ? Visibility.Collapsed : Visibility.Visible;
        block.Children.Add(panel);
        return block;
    }

    private static Button Swatch(Brush fill, string ink, bool selected, string name, bool plus = false)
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
        var button = new Button
        {
            Content = ring, Width = SwatchHit + 2, Height = SwatchHit + 2, Padding = new(0), MinWidth = 0, MinHeight = 0,
            Background = null, BorderThickness = new(0), CornerRadius = new(SwatchHit), Tag = ClayVisuals.KeepGeometryTag,
            HorizontalContentAlignment = HorizontalAlignment.Center, VerticalContentAlignment = VerticalAlignment.Center
        };
        AutomationProperties.SetName(button, name);
        AutomationProperties.SetItemStatus(button, selected ? I18n.T("settings.personalization.selectedState") : "");
        ToolTipService.SetToolTip(button, name);
        return button;
    }

    private StackPanel CustomColorPanel(string style, string resolved, IReadOnlyDictionary<string, string> reference, ClayTokens? referenceClay, ColorChoice current, Func<ColorChoice, Task> apply)
    {
        string seed = ThemeColors.Seed(current);
        var (_, startChroma, startHue) = Palette.ToOklch(seed);
        var panel = new StackPanel { Spacing = 12, Padding = new(16), CornerRadius = new(Ui.IsClay ? ClayVisuals.ContainerRadius : 12), Background = Ui.Brush(Ui.P.Raised), BorderBrush = Ui.Brush(Ui.P.GlassBorder), BorderThickness = new(1) };
        panel.Children.Add(Ui.Text(I18n.T("settings.personalization.color.customTitle"), 14, true));

        var hue = new Slider { Minimum = 0, Maximum = 359, StepFrequency = 1, Value = Math.Round(startHue), Header = I18n.T("settings.personalization.color.hue") };
        var tone = new Slider { Minimum = 0, Maximum = 100, StepFrequency = 1, Value = Math.Round(Math.Clamp(startChroma / 0.16, 0, 1) * 100), Header = I18n.T("settings.personalization.color.tone") };
        AutomationProperties.SetName(hue, I18n.T("settings.personalization.color.hue"));
        AutomationProperties.SetName(tone, I18n.T("settings.personalization.color.tone"));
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

        var debounce = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(700) };
        debounce.Tick += (_, _) => { debounce.Stop(); _ = apply(new ColorChoice(Custom: candidate)); };
        Ui.OnRelease(panel, debounce.Stop);
        bool syncing = false;
        void FromSliders()
        {
            if (syncing) return;
            string next = Palette.FromOklch(0.76, tone.Value / 100 * 0.16, hue.Value);
            syncing = true; hex.Text = next; syncing = false;
            error.Visibility = Visibility.Collapsed;
            Paint(next);
            debounce.Stop(); debounce.Start();
        }
        hue.ValueChanged += (_, _) => FromSliders();
        tone.ValueChanged += (_, _) => FromSliders();

        void ApplyHex()
        {
            if (Palette.NormalizeSeed(hex.Text) is not { } typed)
            {
                error.Text = I18n.T("settings.personalization.color.invalidHex");
                error.Visibility = Visibility.Visible;
                return;
            }
            error.Visibility = Visibility.Collapsed;
            var (_, c, h) = Palette.ToOklch(typed);
            syncing = true; hue.Value = Math.Round(h); tone.Value = Math.Round(Math.Clamp(c / 0.16, 0, 1) * 100); syncing = false;
            Paint(typed);
            debounce.Stop();
            _ = apply(new ColorChoice(Custom: typed));
        }
        applyButton.Click += (_, _) => ApplyHex();
        hex.KeyDown += (_, args) => { if (args.Key == global::Windows.System.VirtualKey.Enter) { args.Handled = true; ApplyHex(); } };

        var hexRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Bottom };
        hexRow.Children.Add(hex); applyButton.VerticalAlignment = VerticalAlignment.Bottom; hexRow.Children.Add(applyButton);
        var controls = new StackPanel { Spacing = 8 };
        controls.Children.Add(hue); controls.Children.Add(tone); controls.Children.Add(hexRow); controls.Children.Add(error); controls.Children.Add(notice);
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
