using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;
using Openfy.Windows.Services;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    private static readonly string[] ThemeModes = ["light", "dark", "system"];

    /// <summary>Ajustes → Personalización: theme cards and the light/dark/system mode, applied immediately.</summary>
    private void PersonalizationSettings()
    {
        var themeModeLabels = new[] { I18n.T("settings.personalization.modes.light"), I18n.T("settings.personalization.modes.dark"), I18n.T("settings.personalization.modes.system") };
        var section = personalizationSection = SettingsSection(I18n.T("settings.personalization.title"));
        section.Children.Add(Ui.Muted(I18n.T("settings.personalization.subtitle"), 12));
        var cards = new Grid { ColumnSpacing = 14, RowSpacing = 14, Margin = new(0, 16, 0, 8) };
        var mode = new RadioButtons { MaxColumns = 3, ItemsSource = themeModeLabels, SelectedIndex = Array.IndexOf(ThemeModes, model.Settings.ThemeMode) };
        AutomationProperties.SetName(mode, I18n.T("settings.personalization.modeTitle"));
        var modeNote = Ui.Muted("", 12);
        var restart = new InfoBar { IsOpen = false, IsClosable = false, Severity = InfoBarSeverity.Informational, Title = I18n.T("desktop.personalization.applyErrorTitle"), Margin = new(0, 12, 0, 0) };
        Button? restartButton = null;
        restartButton = Ui.Button(I18n.T("desktop.personalization.restartNow"), async () => {
            restartButton!.IsEnabled = false;
            if (await ((App)Application.Current).RestartAsync()) return;
            restartButton.IsEnabled = true; restart.Severity = InfoBarSeverity.Error;
            restart.Message = I18n.T("desktop.personalization.restartFailed");
        });
        restart.ActionButton = restartButton;
        bool updating = false, switching = false;

        void SetControlsEnabled(bool enabled)
        {
            bool single = Themes.Modes(model.Settings.Theme).Count == 1;
            mode.IsEnabled = enabled && !single;
            for (int i = 0; i < cards.Children.Count; i++)
                if (cards.Children[i] is Button card) card.IsEnabled = enabled;
        }

        void Refresh()
        {
            bool single = Themes.Modes(model.Settings.Theme).Count == 1;
            mode.IsEnabled = !switching && !single;
            // A single-mode theme shows the mode it really uses, not the stored preference.
            updating = true; mode.SelectedIndex = single ? Array.IndexOf(ThemeModes, Themes.Modes(model.Settings.Theme)[0]) : Array.IndexOf(ThemeModes, model.Settings.ThemeMode); updating = false;
            modeNote.Text = single ? I18n.T("settings.personalization.modeLockedNote") : I18n.T("settings.personalization.modeNote");
            for (int i = 0; i < cards.Children.Count; i++) if (cards.Children[i] is Button card && card.Tag is string id) PaintThemeCard(card, id == model.Settings.Theme);
        }

        async Task ApplyChoiceAsync()
        {
            Refresh();
            await model.PersistAsync();
            if (!ThemeStartup.Changes(model.Settings.Theme, model.Settings.ThemeMode)) { restart.IsOpen = false; return; }
            switching = true; SetControlsEnabled(false);
            bool applied = false;
            try { applied = await ((App)Application.Current).ApplyThemeAsync(fromPersonalization: true); }
            finally { switching = false; }
            if (applied) return;
            SetControlsEnabled(true);
            restart.IsOpen = true;
        }

        void Choose(string id) { if (switching) return; model.Settings.Theme = id; _ = model.RunAsync(ApplyChoiceAsync); }

        var items = Themes.Ids.Select(id => (FrameworkElement)ThemeCard(id, () => Choose(id))).Concat([ComingSoonCard(), ComingSoonCard()]).ToArray();
        for (int i = 0; i < items.Length; i++) cards.Children.Add(items[i]);
        void Layout(double width)
        {
            int columns = width < 560 ? 2 : 4;
            cards.ColumnDefinitions.Clear(); cards.RowDefinitions.Clear();
            for (int c = 0; c < columns; c++) cards.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            for (int r = 0; r < (items.Length + columns - 1) / columns; r++) cards.RowDefinitions.Add(new() { Height = GridLength.Auto });
            for (int i = 0; i < items.Length; i++) { Grid.SetColumn(items[i], i % columns); Grid.SetRow(items[i], i / columns); }
        }
        Layout(900);
        SizeChangedEventHandler resized = (_, args) => Layout(args.NewSize.Width);
        cards.SizeChanged += resized; Ui.OnRelease(cards, () => cards.SizeChanged -= resized);
        section.Children.Add(cards);

        SelectionChangedEventHandler modeChanged = (_, _) => {
            if (updating || switching || mode.SelectedIndex < 0 || !mode.IsEnabled) return;
            model.Settings.ThemeMode = ThemeModes[mode.SelectedIndex];
            _ = model.RunAsync(ApplyChoiceAsync);
        };
        mode.SelectionChanged += modeChanged; Ui.OnRelease(mode, () => mode.SelectionChanged -= modeChanged);
        var modeBlock = new StackPanel { Spacing = 6 }; modeBlock.Children.Add(mode); modeBlock.Children.Add(modeNote);
        section.Children.Add(SettingRow(I18n.T("settings.personalization.modeTitle"), I18n.T("desktop.personalization.modeDescription"), modeBlock));
        section.Children.Add(restart);
        Refresh();
    }

    private static string ThemeName(string id)
    {
        string key = $"settings.personalization.themes.{id}.name";
        string text = I18n.T(key);
        return text == key ? Themes.Name(id) : text;
    }

    private static string ThemePhilosophy(string id)
    {
        string key = $"settings.personalization.themes.{id}.philosophy";
        string text = I18n.T(key);
        return text == key ? Themes.Philosophy(id) : text;
    }

    private Button ThemeCard(string id, Action choose)
    {
        string resolved = Themes.Modes(id).Contains(ThemeStartup.Resolved) ? ThemeStartup.Resolved : Themes.Modes(id)[0];
        var palette = Themes.Get(id, resolved);
        // A miniature of the app drawn with that theme's own colours, whatever theme is active.
        var preview = new Grid { Height = 92, CornerRadius = new(10), Background = Ui.Brush(palette.Bg), Padding = new(10) };
        preview.ColumnDefinitions.Add(new() { Width = new(34) }); preview.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        var rail = new StackPanel { Spacing = 6 };
        rail.Children.Add(new Border { Width = 10, Height = 10, CornerRadius = new(5), Background = Ui.Brush(palette.Accent), HorizontalAlignment = HorizontalAlignment.Left });
        foreach (double width in new[] { 22.0, 16, 18 }) rail.Children.Add(new Border { Width = width, Height = 3, CornerRadius = new(2), Background = Ui.Brush(palette.TextMuted), HorizontalAlignment = HorizontalAlignment.Left });
        preview.Children.Add(rail);
        var body = new Grid { RowSpacing = 6 }; Grid.SetColumn(body, 1);
        body.RowDefinitions.Add(new() { Height = new(1, GridUnitType.Star) }); body.RowDefinitions.Add(new() { Height = new(18) });
        var tiles = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5 };
        for (int i = 0; i < 3; i++) tiles.Children.Add(new Border { Width = 26, Height = 30, CornerRadius = new(5), Background = Ui.Brush(palette.Raised) });
        body.Children.Add(tiles);
        var player = new Border { CornerRadius = new(9), Background = Ui.Brush(palette.Glass), BorderBrush = Ui.Brush(palette.GlassBorder), BorderThickness = new(1) };
        player.Child = new Border { Width = 34, Height = 3, CornerRadius = new(2), Background = Ui.Brush(palette.Accent), VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
        Grid.SetRow(player, 1); body.Children.Add(player);
        preview.Children.Add(body);
        var specularOverlay = new Border { IsHitTestVisible = false };
        Grid.SetColumnSpan(specularOverlay, 2);
        preview.Children.Add(specularOverlay);

        string displayName = ThemeName(id);
        string displayPhilosophy = ThemePhilosophy(id);
        var name = Ui.Text(displayName, 14, true);
        var check = new Border { Width = 22, Height = 22, CornerRadius = new(11), Background = Ui.Brush(Ui.P.Accent), Child = Ui.Icon("check", 14), Visibility = Visibility.Collapsed, HorizontalAlignment = HorizontalAlignment.Right };
        Ui.Tint((FrameworkElement)check.Child, Ui.Brush(Ui.P.OnAccent));
        var heading = new Grid(); heading.Children.Add(name); heading.Children.Add(check);
        var text = new StackPanel { Spacing = 4 }; text.Children.Add(heading);
        var philosophy = Ui.Row(Ui.Muted(displayPhilosophy, 12));
        if (Themes.Modes(id).Count == 1) philosophy.Children.Add(new Border { CornerRadius = new(10), Padding = new(8, 2, 8, 2), Background = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x12)), Child = Ui.Muted(I18n.T("settings.personalization.darkOnlyBadge"), 11) });
        text.Children.Add(philosophy);
        var content = new StackPanel { Spacing = 12 }; content.Children.Add(preview); content.Children.Add(text);
        var card = new Button { Tag = id, Content = content, Padding = new(10), CornerRadius = new(14), HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch, Background = Ui.Brush(Ui.P.Surface), BorderThickness = new(2) };
        StateBrushes.Register(card, "ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed", "ButtonBackgroundPointerOver", "ButtonBackgroundPressed")
            .Set(ArtistThemes.Color(Ui.P.SurfaceAlt), "ButtonBackgroundPointerOver")
            .Set(ArtistThemes.Color(Ui.P.Raised), "ButtonBackgroundPressed");
        AutomationProperties.SetName(card, I18n.T("settings.personalization.themeCardAria", ("name", displayName), ("philosophy", displayPhilosophy)));
        RoutedEventHandler clicked = (_, _) => choose();
        card.Click += clicked; Ui.OnRelease(card, () => card.Click -= clicked);
        MotionUi.AttachTactile(card, TactileKind.Card);
        MotionSpecular.Attach(card, specularOverlay, cornerRadius: 10f, radius: 150f, peakAlpha: 0x38);
        return card;
    }

    private static void PaintThemeCard(Button card, bool selected)
    {
        var border = ArtistThemes.Color(selected ? Ui.P.Accent : ThemePalette.WithAlpha(Ui.P.Overlay, 0x12));
        card.BorderBrush = new SolidColorBrush(border);
        StateBrushes.Of(card)?
            .Set(selected ? border : ArtistThemes.Color(ThemePalette.WithAlpha(Ui.P.Overlay, 0x24)), "ButtonBorderBrushPointerOver")
            .Set(selected ? border : ArtistThemes.Color(ThemePalette.WithAlpha(Ui.P.Overlay, 0x30)), "ButtonBorderBrushPressed");
        if (card.Content is StackPanel { Children: [_, StackPanel { Children: [Grid heading, ..] }] } && heading.Children.OfType<Border>().FirstOrDefault() is { } check)
            check.Visibility = selected ? Visibility.Visible : Visibility.Collapsed;
        AutomationProperties.SetItemStatus(card, selected ? I18n.T("settings.personalization.selectedState") : "");
        // Narrator does not reliably read ItemStatus on a button, so the name carries the state too.
        if (card.Tag is string id)
        {
            string displayName = ThemeName(id);
            string displayPhilosophy = ThemePhilosophy(id);
            AutomationProperties.SetName(card, I18n.T(selected ? "settings.personalization.themeCardSelectedAria" : "settings.personalization.themeCardAria", ("name", displayName), ("philosophy", displayPhilosophy)));
        }
    }

    private static FrameworkElement ComingSoonCard()
    {
        var placeholder = new Border { Height = 92, CornerRadius = new(10), BorderBrush = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x1A)), BorderThickness = new(1), Child = Ui.Icon("clock", 20) };
        ((FrameworkElement)placeholder.Child).HorizontalAlignment = HorizontalAlignment.Center; ((FrameworkElement)placeholder.Child).VerticalAlignment = VerticalAlignment.Center;
        string soon = I18n.T("settings.personalization.comingSoon");
        string soonDesc = I18n.T("settings.personalization.comingSoonPhilosophy");
        var text = new StackPanel { Spacing = 4 }; text.Children.Add(Ui.Muted(soon, 14)); text.Children.Add(Ui.Muted(soonDesc, 12));
        var content = new StackPanel { Spacing = 12, Opacity = .6 }; content.Children.Add(placeholder); content.Children.Add(text);
        var card = new Border { Padding = new(10), CornerRadius = new(14), Background = Ui.Brush(Ui.P.Surface), BorderBrush = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x0D)), BorderThickness = new(2), Child = content };
        AutomationProperties.SetName(card, $"{soon}, {soonDesc}");
        return card;
    }
}
