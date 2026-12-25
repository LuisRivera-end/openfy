using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;
using Openfy.Windows.Services;
using Windows.Storage.Pickers;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    private static readonly string[] ThemeModes = ["light", "dark", "system"];
    private string personalizationTab = "theme";

    private static string NormalizePersonalizationTab(string? tab) => tab switch
    {
        "logo" or "font" or "language" => tab,
        _ => "theme",
    };

    /// <summary>Ajustes → Personalización: tabbed theme/mode, logo, font, and language settings, applied immediately.</summary>
    private void PersonalizationSettings()
    {
        personalizationTab = NormalizePersonalizationTab(personalizationTab);
        catalog.Children.Add(PersonalizationTabBar());
        catalog.Children.Add(ThemeLivePreview());
        var section = personalizationSection = SettingsSection();

        var restart = new InfoBar
        {
            IsOpen = false, IsClosable = false, Severity = InfoBarSeverity.Informational,
            Title = I18n.T("desktop.personalization.applyErrorTitle"),
            Margin = new(0, 12, 0, 0)
        };
        Button? restartButton = null;
        restartButton = Ui.Button(I18n.T("desktop.personalization.restartNow"), async () =>
        {
            restartButton!.IsEnabled = false;
            if (await ((App)Application.Current).RestartAsync()) return;
            restartButton.IsEnabled = true; restart.Severity = InfoBarSeverity.Error;
            restart.Message = I18n.T("desktop.personalization.restartFailed");
        });
        restart.ActionButton = restartButton;

        switch (personalizationTab)
        {
            case "logo":
                LogoSettingsSection(section);
                break;
            case "font":
                FontSettingsSection(section, restart);
                section.Children.Add(restart);
                break;
            case "language":
                LanguageSettingsSection(section);
                break;
            default:
                ThemeSettingsSection(section, restart);
                break;
        }

        var credit = Ui.Muted(I18n.T("settings.personalization.credit"), 12);
        credit.HorizontalAlignment = HorizontalAlignment.Center;
        credit.TextAlignment = TextAlignment.Center;
        credit.Margin = new(0, 4, 0, 16);
        catalog.Children.Add(credit);
    }

    private FrameworkElement PersonalizationTabBar()
    {
        var tabDefs = new[]
        {
            ("theme", I18n.T("settings.personalization.tabs.theme")),
            ("logo", I18n.T("settings.personalization.tabs.logo")),
            ("font", I18n.T("settings.personalization.tabs.font")),
            ("language", I18n.T("settings.personalization.tabs.language")),
        };
        var tabs = Ui.Wrap();
        void SelectTab(string key)
        {
            if (personalizationTab == key) return;
            personalizationTab = key;
            BuildCatalog();
            Appearance.Apply(catalog);
        }

        if (Ui.IsClay)
        {
            var tabGroup = new ClayVisuals.ClayChoiceGroup { Margin = new(0, 0, 0, 8), Children = { tabs } };
            AutomationProperties.SetName(tabGroup, I18n.T("settings.personalization.title"));
            foreach (var (key, name) in tabDefs)
            {
                var tab = Ui.Button(name, () => SelectTab(key), name, choice: true);
                bool selected = personalizationTab == key;
                ClayVisuals.StyleChoice(tab, selected);
                tabs.Children.Add(selected ? tab : ClayVisuals.WrapCardWithShadow(tab, (float)ClayVisuals.PillRadius, blurRadius: 12, offsetY: 5));
            }
            return tabGroup;
        }

        Button? selectedTab = null;
        var chipBg = ArtistThemes.Color(Ui.P.ChipSelected);
        var chipFg = ArtistThemes.Color(Ui.P.OnChipSelected);
        var transparentColor = ArtistThemes.Color(ThemePalette.WithAlpha(Ui.P.Overlay, 0x00));
        MotionSelectionPill? pill = null;
        FrameworkElement tabsHost = Ui.IsMinimal
            ? MotionSelectionPill.Wrap(tabs, out pill, ArtistThemes.Color(Ui.P.Accent), cornerRadius: 0f, groupKey: "personalizationTabs", underlineHeight: 2f)
            : MotionSelectionPill.Wrap(tabs, out pill, chipBg, cornerRadius: 20f, groupKey: "personalizationTabs");
        tabsHost.Margin = new(0, 0, 0, 8);
        foreach (var (key, name) in tabDefs)
        {
            var tab = Ui.Button(name, () => SelectTab(key), name);
            var tabStates = StateBrushes.Register(tab, TrackHeadingStateKeys);
            if (Ui.IsMinimal)
            {
                if (personalizationTab == key) selectedTab = tab;
                MinimalVisuals.Tab(tab, personalizationTab == key, showStaticUnderline: !(pill?.IsActive == true));
            }
            else if (personalizationTab == key)
            {
                selectedTab = tab;
                tab.Background = new SolidColorBrush(pill!.IsActive ? transparentColor : chipBg);
                tab.Foreground = new SolidColorBrush(chipFg);
                var hoverBg = pill!.IsActive ? transparentColor : chipBg;
                tabStates.Set(hoverBg, "ButtonBackgroundPointerOver", "ButtonBackgroundPressed")
                    .Set(chipFg, "ButtonForegroundPointerOver", "ButtonForegroundPressed");
            }
            AutomationProperties.SetItemStatus(tab, personalizationTab == key ? I18n.T("settings.personalization.selectedState") : "");
            tabs.Children.Add(tab);
        }
        Action? syncTab = null;
        syncTab = () =>
        {
            if (selectedTab == null || pill == null) return;
            if (Ui.IsMinimal)
            {
                selectedTab.BorderThickness = new(0, 0, 0, pill.IsActive ? 0 : 2);
            }
            else
            {
                selectedTab.Background = new SolidColorBrush(pill.IsActive ? transparentColor : chipBg);
                StateBrushes.Of(selectedTab)?.Set(pill.IsActive ? transparentColor : chipBg, "ButtonBackgroundPointerOver", "ButtonBackgroundPressed");
            }
            pill.Select(selectedTab);
        };
        if (pill != null)
        {
            MotionUi.Changed += syncTab;
            Ui.OnRelease(tabsHost, () => MotionUi.Changed -= syncTab);
            pill.Select(selectedTab);
        }
        return tabsHost;
    }

    private FrameworkElement ThemeLivePreview()
    {
        string themeId = Themes.IsKnown(model.Settings.Theme) ? model.Settings.Theme : Themes.ClassicId;
        string themeKey = $"settings.personalization.themes.{themeId}.name";
        string themeName = I18n.T(themeKey);
        if (themeName == themeKey) themeName = Themes.Name(themeId);

        var rootBox = new StackPanel { Spacing = 8, Margin = new(0, 6, 0, 16) };
        AutomationProperties.SetName(rootBox, I18n.T("settings.personalization.color.preview", ("style", themeName)));

        var chipLabel = Ui.Muted(I18n.T("settings.personalization.color.previewChip"), 12);
        chipLabel.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
        AutomationProperties.SetAccessibilityView(chipLabel, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);
        rootBox.Children.Add(chipLabel);

        var surfaceBrush = Ui.IsGlass ? (Brush)Ui.Glass(Ui.P.GlassSolid, .82) : Ui.Brush(Ui.IsMinimal || Ui.IsClay ? Ui.P.Surface : Ui.P.Raised);
        var borderBrush = Ui.Brush(Ui.IsGlass ? Ui.P.GlassBorder : Ui.P.Line);
        var frameRadius = new CornerRadius(Ui.IsMinimal ? MinimalVisuals.PanelRadius : 16);
        var playerRadius = new CornerRadius(Ui.IsMinimal ? MinimalVisuals.ControlRadius : 12);
        var dockRadius = new CornerRadius(Ui.IsMinimal ? MinimalVisuals.ControlRadius : 24);

        var art = new Border
        {
            Width = 30,
            Height = 30,
            CornerRadius = new(Ui.IsMinimal ? 2 : 7),
            Background = Ui.Gradient(Ui.P.Accent, Ui.P.Focus),
            Tag = ClayVisuals.KeepGeometryTag,
        };
        var songTitle = Ui.Text(I18n.T("player.nowPlaying"), 12, true);
        songTitle.MaxLines = 1;
        songTitle.TextTrimming = TextTrimming.CharacterEllipsis;
        var songSub = Ui.Muted($"Openfy · {themeName}", 10.5);
        songSub.MaxLines = 1;
        songSub.TextTrimming = TextTrimming.CharacterEllipsis;
        var songMeta = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center };
        songMeta.Children.Add(songTitle);
        songMeta.Children.Add(songSub);
        Grid.SetColumn(songMeta, 1);

        var playIcon = Ui.Icon("play", 15);
        Ui.Tint(playIcon, Ui.Brush(Ui.P.Text));
        var nextIcon = Ui.Icon("next", 15);
        Ui.Tint(nextIcon, Ui.Brush(Ui.P.Text));
        var controls = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, VerticalAlignment = VerticalAlignment.Center };
        controls.Children.Add(playIcon);
        controls.Children.Add(nextIcon);
        Grid.SetColumn(controls, 2);

        var playerRow = new Grid { ColumnSpacing = 10, Padding = new(12, 8, 12, 8) };
        playerRow.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        playerRow.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        playerRow.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        playerRow.Children.Add(art);
        playerRow.Children.Add(songMeta);
        playerRow.Children.Add(controls);

        var progressTrack = new Grid { Height = 2, Background = Ui.Brush(Ui.P.Line) };
        progressTrack.ColumnDefinitions.Add(new() { Width = new(42, GridUnitType.Star) });
        progressTrack.ColumnDefinitions.Add(new() { Width = new(58, GridUnitType.Star) });
        progressTrack.Children.Add(new Border { Background = Ui.Brush(Ui.P.Accent) });

        var playerStack = new StackPanel { Spacing = 0 };
        playerStack.Children.Add(playerRow);
        playerStack.Children.Add(progressTrack);

        var playerCard = new Border
        {
            CornerRadius = playerRadius,
            Background = surfaceBrush,
            BorderBrush = borderBrush,
            BorderThickness = new(1),
            Child = playerStack,
            Tag = ClayVisuals.KeepGeometryTag,
        };

        var dockGrid = new Grid { ColumnSpacing = 4, Padding = new(4) };
        var dockTabs = new[]
        {
            ("home", I18n.T("nav.home"), true),
            ("search", I18n.T("nav.search"), false),
            ("library", I18n.T("nav.library"), false),
            ("download", I18n.T("nav.downloads"), false),
        };
        for (int i = 0; i < dockTabs.Length; i++)
        {
            dockGrid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            var (iconName, labelText, active) = dockTabs[i];
            string tintHex = active ? (Ui.IsMinimal || !Ui.Themed ? Ui.P.Text : Ui.P.Accent) : Ui.P.TextMuted;
            var tabIcon = Ui.Icon(iconName, 15);
            Ui.Tint(tabIcon, Ui.Brush(tintHex));
            tabIcon.HorizontalAlignment = HorizontalAlignment.Center;
            var tabLabel = Ui.Text(labelText, 10, active);
            tabLabel.Foreground = Ui.Brush(tintHex);
            tabLabel.HorizontalAlignment = HorizontalAlignment.Center;
            tabLabel.MaxLines = 1;
            tabLabel.TextTrimming = TextTrimming.CharacterEllipsis;
            var tabStack = new StackPanel { Spacing = 2, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
            tabStack.Children.Add(tabIcon);
            tabStack.Children.Add(tabLabel);

            var cell = new Grid { Padding = new(4, 6, 4, 6) };
            if (active && Ui.IsMinimal)
            {
                cell.Children.Add(new Border
                {
                    Height = 2,
                    Background = Ui.Brush(Ui.P.Accent),
                    VerticalAlignment = VerticalAlignment.Top,
                    Margin = new(12, -6, 12, 0),
                });
            }
            cell.Children.Add(tabStack);

            var tabBorder = new Border
            {
                CornerRadius = new(Ui.IsMinimal ? 0 : 20),
                Child = cell,
                Tag = ClayVisuals.KeepGeometryTag,
            };
            if (active && !Ui.IsMinimal)
            {
                tabBorder.Background = Ui.IsClay
                    ? ClayVisuals.WellFill()
                    : Ui.Brush(Ui.IsGlass
                        ? ThemePalette.WithAlpha(Ui.P.Accent, ThemeStartup.Light ? (byte)0x1F : (byte)0x2E)
                        : ThemePalette.WithAlpha(Ui.P.Overlay, 0x1A));
            }
            Grid.SetColumn(tabBorder, i);
            dockGrid.Children.Add(tabBorder);
        }

        var dockBar = new Border
        {
            CornerRadius = dockRadius,
            Background = surfaceBrush,
            BorderBrush = borderBrush,
            BorderThickness = new(1),
            Child = dockGrid,
            Tag = ClayVisuals.KeepGeometryTag,
        };

        var frameInner = new StackPanel { Spacing = 8 };
        frameInner.Children.Add(playerCard);
        frameInner.Children.Add(dockBar);

        var frame = new Border
        {
            CornerRadius = frameRadius,
            Background = Ui.Brush(Ui.P.Bg),
            BorderBrush = Ui.Brush(Ui.P.Line),
            BorderThickness = new(1),
            Padding = new(10),
            Child = frameInner,
            IsHitTestVisible = false,
            Tag = ClayVisuals.KeepGeometryTag,
        };
        AutomationProperties.SetAccessibilityView(frame, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);
        rootBox.Children.Add(frame);
        return rootBox;
    }

    private void LanguageSettingsSection(StackPanel section)
    {
        var (row, _) = SettingsChoiceRow(
            I18n.T("locale.title"),
            I18n.T("locale.description"),
            [
                ("system", I18n.T("locale.system"), "system"),
                ("es-MX", I18n.T("locale.esMX"), "es-MX"),
                ("en-US", I18n.T("locale.enUS"), "en-US"),
            ],
            model.Settings.Language,
            chosen =>
            {
                if (chosen == model.Settings.Language) return;
                model.Settings.Language = chosen;
                _ = model.RunAsync(async () =>
                {
                    await model.PersistAsync();
                    await ((App)Application.Current).ApplyLanguageAsync(fromPersonalization: true);
                });
            },
            automationPrefix: "language-choice");
        section.Children.Add(row);
    }

    private void ThemeSettingsSection(StackPanel section, InfoBar restart)
    {
        var themeModeLabels = new[] { I18n.T("settings.personalization.modes.light"), I18n.T("settings.personalization.modes.dark"), I18n.T("settings.personalization.modes.system") };
        var themeModeIcons = new[] { "sun", "moon", "monitor" };
        section.Children.Add(Ui.Muted(I18n.T("settings.personalization.subtitle"), 12));
        Grid cards = Ui.IsClay ? new ClayVisuals.ClayChoiceGroup() : new Grid();
        cards.ColumnSpacing = cards.RowSpacing = 14;
        cards.Margin = new(0, 16, 0, 8);

        Grid modeSegments = Ui.IsClay ? new ClayVisuals.ClayChoiceGroup() : new Grid();
        modeSegments.ColumnSpacing = 6;
        modeSegments.RowSpacing = 6;
        AutomationProperties.SetName(modeSegments, I18n.T("settings.personalization.modeTitle"));

        Border modeWell = new()
        {
            Child = modeSegments,
            Padding = new(Ui.IsMinimal ? 4 : 6),
            BorderBrush = Ui.Brush(Ui.IsClay ? ClayVisuals.Tokens.Boundary : Ui.P.Line),
            BorderThickness = new(Ui.IsClay ? ClayVisuals.Rim : 1),
            Background = Ui.IsClay ? ClayVisuals.WellFill() : Ui.Brush(Ui.IsMinimal ? Ui.P.Bg : Ui.P.Raised),
            CornerRadius = new(Ui.IsMinimal ? MinimalVisuals.ControlRadius : 22),
            Tag = ClayVisuals.KeepGeometryTag,
        };
        AutomationProperties.SetName(modeWell, I18n.T("settings.personalization.modeTitle"));

        var modeNote = Ui.Muted("", 12);
        bool switching = false;
        int currentModeIndex = Math.Max(0, Array.IndexOf(ThemeModes, model.Settings.ThemeMode));
        var modeButtonMeta = new List<(Button Button, FrameworkElement Icon, TextBlock Label)>(themeModeLabels.Length);

        static Button? CardButton(UIElement element) => element as Button ?? Ui.Find<Button>(element);

        void PaintModeSegments(int selectedIndex, bool enabled)
        {
            for (int i = 0; i < modeButtonMeta.Count; i++)
            {
                var (seg, segIcon, segLabel) = modeButtonMeta[i];
                bool selected = i == selectedIndex;
                seg.IsEnabled = enabled;
                if (Ui.IsClay)
                {
                    ClayVisuals.StyleChoice(seg, selected, raisedSelection: true);
                    segLabel.Foreground = seg.Foreground;
                    Ui.Tint(segIcon, seg.Foreground);
                }
                else if (Ui.IsMinimal)
                {
                    MinimalVisuals.Chip(seg, selected);
                    segLabel.Foreground = seg.Foreground;
                    Ui.Tint(segIcon, seg.Foreground);
                }
                else
                {
                    var bg = selected ? Ui.P.ChipSelected : ThemePalette.WithAlpha(Ui.P.Overlay, 0x00);
                    var fg = selected ? Ui.P.OnChipSelected : Ui.P.TextMuted;
                    var hoverBg = selected ? Ui.P.ChipSelected : ThemePalette.WithAlpha(Ui.P.Overlay, 0x0D);
                    seg.Background = Ui.Brush(bg);
                    seg.Foreground = Ui.Brush(fg);
                    seg.BorderThickness = new(0);
                    segLabel.Foreground = Ui.Brush(fg);
                    segLabel.FontWeight = selected ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal;
                    Ui.Tint(segIcon, Ui.Brush(fg));
                    StateBrushes.Register(seg,
                        "ButtonBackgroundPointerOver", "ButtonBackgroundPressed",
                        "ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed",
                        "ButtonForegroundPointerOver", "ButtonForegroundPressed")
                        .Set(ArtistThemes.Color(hoverBg), "ButtonBackgroundPointerOver", "ButtonBackgroundPressed")
                        .Set(global::Windows.UI.Color.FromArgb(0, 0, 0, 0), "ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed")
                        .Set(ArtistThemes.Color(selected ? Ui.P.OnChipSelected : Ui.P.Text), "ButtonForegroundPointerOver", "ButtonForegroundPressed");
                }
                AutomationProperties.SetItemStatus(seg, selected ? I18n.T("settings.personalization.selectedState") : "");
            }
        }

        void SetControlsEnabled(bool enabled)
        {
            bool single = Themes.Modes(model.Settings.Theme).Count == 1;
            PaintModeSegments(currentModeIndex, enabled && !single);
            for (int i = 0; i < cards.Children.Count; i++)
                if (CardButton(cards.Children[i]) is { } card) card.IsEnabled = enabled;
        }

        void Refresh()
        {
            bool single = Themes.Modes(model.Settings.Theme).Count == 1;
            // A single-mode theme shows the mode it really uses, not the stored preference.
            currentModeIndex = single ? Array.IndexOf(ThemeModes, Themes.Modes(model.Settings.Theme)[0]) : Array.IndexOf(ThemeModes, model.Settings.ThemeMode);
            if (currentModeIndex < 0) currentModeIndex = 2;
            PaintModeSegments(currentModeIndex, !switching && !single);
            modeNote.Text = single ? I18n.T("settings.personalization.modeLockedNote") : I18n.T("settings.personalization.modeNote");
            for (int i = 0; i < cards.Children.Count; i++) if (CardButton(cards.Children[i]) is { Tag: string id } card) PaintThemeCard(card, id == model.Settings.Theme);
        }

        async Task ApplyChoiceAsync()
        {
            Refresh();
            await model.PersistAsync();
            if (!ThemeStartup.Changes(model.Settings.Theme, model.Settings.ThemeMode, model.Settings.ThemeColors)) { restart.IsOpen = false; return; }
            switching = true; SetControlsEnabled(false);
            bool applied = false;
            try { applied = await ((App)Application.Current).ApplyThemeAsync(fromPersonalization: true); }
            finally { switching = false; }
            if (applied) return;
            SetControlsEnabled(true);
            restart.IsOpen = true;
        }

        void Choose(string id) { if (switching) return; model.Settings.Theme = id; _ = model.RunAsync(ApplyChoiceAsync); }

        if (Ui.IsClay) AutomationProperties.SetName(cards, I18n.T("settings.personalization.title"));
        // The row holds four cards: the «Próximamente» placeholder only fills a free slot.
        var items = Themes.Ids.Select(ThemeCardItem).Concat(Themes.Ids.Count < 4 ? [ComingSoonCard()] : Array.Empty<FrameworkElement>()).ToArray();
        FrameworkElement ThemeCardItem(string id) => ThemeCard(id, () => Choose(id));
        for (int i = 0; i < items.Length; i++) cards.Children.Add(items[i]);

        for (int i = 0; i < themeModeLabels.Length; i++)
        {
            int index = i;
            var segIcon = Ui.Icon(themeModeIcons[i], 15);
            var segLabel = Ui.Text(themeModeLabels[i], 13);
            var segContent = Ui.Row(segIcon, segLabel);
            segContent.Spacing = 6;
            segContent.HorizontalAlignment = HorizontalAlignment.Center;
            var segment = Ui.Button(themeModeLabels[i], () =>
            {
                bool single = Themes.Modes(model.Settings.Theme).Count == 1;
                if (switching || single || currentModeIndex == index) return;
                model.Settings.ThemeMode = ThemeModes[index];
                _ = model.RunAsync(ApplyChoiceAsync);
            }, choice: true);
            segment.Content = segContent;
            segment.MinHeight = 36;
            segment.Height = 36;
            segment.Padding = new(14, 0, 14, 0);
            segment.HorizontalAlignment = HorizontalAlignment.Stretch;
            if (!Ui.IsMinimal) segment.CornerRadius = new(Ui.IsClay ? ClayVisuals.PillRadius : 18);
            modeButtonMeta.Add((segment, segIcon, segLabel));
            modeSegments.Children.Add(segment);
        }

        void Layout(double width)
        {
            int columns = Ui.IsMinimal ? MinimalPickerColumns(width, cards.ColumnSpacing) : width < 560 ? 2 : 4;
            cards.ColumnDefinitions.Clear(); cards.RowDefinitions.Clear();
            for (int c = 0; c < columns; c++) cards.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            for (int r = 0; r < (items.Length + columns - 1) / columns; r++) cards.RowDefinitions.Add(new() { Height = GridLength.Auto });
            for (int i = 0; i < items.Length; i++) { Grid.SetColumn(items[i], i % columns); Grid.SetRow(items[i], i / columns); }

            bool stacked = width < 460 || (Ui.IsMinimal && transparencySettings.TextScaleFactor > 1.3);
            modeSegments.ColumnDefinitions.Clear();
            modeSegments.RowDefinitions.Clear();
            for (int i = 0; i < modeSegments.Children.Count; i++)
            {
                if (stacked) modeSegments.RowDefinitions.Add(new() { Height = GridLength.Auto });
                else modeSegments.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
                Grid.SetColumn((FrameworkElement)modeSegments.Children[i], stacked ? 0 : i);
                Grid.SetRow((FrameworkElement)modeSegments.Children[i], stacked ? i : 0);
            }
            if (Ui.IsClay) ClayVisuals.SetPill(modeWell, stacked ? ClayVisuals.ContainerRadius : ClayVisuals.PillRadius);
            else if (!Ui.IsMinimal) modeWell.CornerRadius = new(stacked ? 14 : 22);
        }
        Layout(900);
        SizeChangedEventHandler resized = (_, args) => Layout(args.NewSize.Width);
        cards.SizeChanged += resized; Ui.OnRelease(cards, () => cards.SizeChanged -= resized);
        section.Children.Add(cards);
        if (Themes.IsColor(model.Settings.Theme))
            section.Children.Add(ThemeColorSection(model.Settings.Theme, choice => model.RunAsync(async () =>
            {
                if (switching) return;
                model.Settings.ThemeColors = new Dictionary<string, ColorChoice>(model.Settings.ThemeColors) { [model.Settings.Theme] = choice };
                await ApplyChoiceAsync();
            })));

        var modeBlock = new StackPanel { Spacing = 8 };
        modeBlock.Children.Add(modeWell);
        modeBlock.Children.Add(modeNote);
        AddSettingRow(section, SettingRow(I18n.T("settings.personalization.modeTitle"), I18n.T("desktop.personalization.modeDescription"), modeBlock));
        section.Children.Add(restart);
        Refresh();
    }

    private void LogoSettingsSection(StackPanel section)
    {
        var block = new StackPanel { Spacing = 12, Margin = new(0), Padding = new(0, 4, 0, 16) };
        var head = new Grid { ColumnSpacing = 16 };
        head.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        head.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        var titleCopy = new StackPanel { Spacing = 4 };
        titleCopy.Children.Add(Ui.Text(I18n.T("settings.personalization.logo.title"), 15, true));
        titleCopy.Children.Add(Ui.Muted(I18n.T("settings.personalization.logo.subtitle"), 12));
        head.Children.Add(titleCopy);

        var errorText = Ui.Muted("", 12);
        errorText.Foreground = Ui.Brush(Ui.P.Danger);
        errorText.Visibility = Visibility.Collapsed;

        Grid logoCards = Ui.IsClay ? new ClayVisuals.ClayChoiceGroup() : new Grid();
        logoCards.ColumnSpacing = logoCards.RowSpacing = 14;
        if (Ui.IsClay) AutomationProperties.SetName(logoCards, I18n.T("settings.personalization.logo.title"));
        var actionButtons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        Grid.SetColumn(actionButtons, 1);
        head.Children.Add(actionButtons);

        Button? importBtn = null;
        Button? removeBtn = null;
        void RefreshLogos()
        {
            bool hasCustom = Branding.HasCustomLogo(model.Store.Root);
            if (importBtn != null) importBtn.Content = I18n.T(hasCustom ? "settings.personalization.logo.changeImage" : "settings.personalization.logo.importImage");
            if (removeBtn != null) removeBtn.Visibility = hasCustom ? Visibility.Visible : Visibility.Collapsed;

            if (Ui.IsClay)
                foreach (var child in logoCards.Children) Ui.ReleaseTree(child);
            logoCards.Children.Clear();
            var entries = new List<(string Id, string Title, string Desc, string? PngPath, bool IsCustom)>();
            var autoResolved = Branding.ResolveLogo(BrandingCatalog.AutoLogo, ThemeStartup.Theme, ThemeStartup.Resolved, model.Store.Root);
            entries.Add((BrandingCatalog.AutoLogo, I18n.T("settings.personalization.logo.auto"), I18n.T("settings.personalization.logo.autoDesc"), autoResolved.PngPath, false));
            foreach (var official in BrandingCatalog.Logos)
            {
                var res = Branding.ResolveLogo(official.Id, ThemeStartup.Theme, ThemeStartup.Resolved, model.Store.Root);
                string desc = official.Id == "classic" ? I18n.T("settings.personalization.logo.classicDesc")
                    : official.Id == "lilac" ? I18n.T("settings.personalization.logo.lilacDesc")
                    : I18n.T(official.LabelKey);
                entries.Add((official.Id, I18n.T(official.LabelKey), desc, res.PngPath, false));
            }
            entries.Add((BrandingCatalog.CustomLogo, I18n.T("settings.personalization.logo.custom"), I18n.T("settings.personalization.logo.customDesc"),
                hasCustom ? Branding.CustomLogoPngPath(model.Store.Root) : null, true));

            foreach (var item in entries)
            {
                bool selected = model.Settings.Logo == item.Id;
                var box = new Border { Height = 72, CornerRadius = new(Ui.IsClay ? ClayVisuals.ArtRadius : 10), Background = Ui.Brush(Ui.P.Raised), BorderBrush = Ui.Brush(Ui.IsClay ? Ui.P.GlassBorder : ThemePalette.WithAlpha(Ui.P.Overlay, 0x10)), BorderThickness = new(1), Tag = ClayVisuals.KeepGeometryTag };
                if (item.PngPath != null)
                {
                    var img = Ui.Image(44);
                    Branding.SetLogoImage(img, item.PngPath);
                    box.Child = new Border { Width = 44, Height = 44, CornerRadius = new(item.IsCustom ? 22 : 10), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Child = img, Tag = "home-artwork" };
                }
                else
                {
                    var icon = Ui.Icon("plus", 22);
                    ((FrameworkElement)icon).HorizontalAlignment = HorizontalAlignment.Center;
                    ((FrameworkElement)icon).VerticalAlignment = VerticalAlignment.Center;
                    box.Child = icon;
                }

                var check = new Border { Width = 22, Height = 22, CornerRadius = new(11), Background = Ui.IsClay ? null : Ui.Brush(Ui.P.Accent), Child = Ui.Icon("check", 14), Visibility = selected ? Visibility.Visible : Visibility.Collapsed, HorizontalAlignment = HorizontalAlignment.Right, Tag = ClayVisuals.KeepGeometryTag };
                Ui.Tint((FrameworkElement)check.Child, Ui.Brush(Ui.IsClay ? Ui.P.Accent : Ui.P.OnAccent));
                var label = Ui.Text(item.Title, 14, !Ui.IsClay || selected);
                var heading = new Grid(); heading.Children.Add(label); heading.Children.Add(check);
                var text = new StackPanel { Spacing = 4 }; text.Children.Add(heading); text.Children.Add(Ui.Muted(item.Desc, 12));
                var content = new StackPanel { Spacing = 10 }; content.Children.Add(box); content.Children.Add(text);
                Button card = Ui.IsClay ? new ClayVisuals.ClayChoice() : new Button();
                card.Content = content;
                card.Padding = new(Ui.IsClay ? 12 : 10);
                card.CornerRadius = new(Ui.IsClay ? ClayVisuals.ContainerRadius : 14);
                card.HorizontalAlignment = HorizontalAlignment.Stretch;
                card.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                card.Background = Ui.Brush(Ui.P.Surface);
                card.BorderBrush = Ui.Brush(selected ? Ui.P.Accent : ThemePalette.WithAlpha(Ui.P.Overlay, 0x12));
                card.BorderThickness = new(2);
                if (card is ClayVisuals.ClayChoice choice)
                {
                    AutomationProperties.SetAutomationId(card, "clay-logo-" + item.Id);
                    AutomationProperties.SetItemStatus(card, selected ? "Seleccionado" : "");
                    choice.SetSelected(selected);
                    ClayVisuals.StyleButton(card, selected: selected, radius: ClayVisuals.ContainerRadius);
                    label.Foreground = card.Foreground;
                }
                if (Ui.IsMinimal) MinimalPickerCard(card, selected, check);
                string aria = selected
                    ? I18n.T("settings.personalization.logo.cardSelectedAria", ("name", item.Title))
                    : I18n.T("settings.personalization.logo.cardAria", ("name", item.Title));
                AutomationProperties.SetName(card, aria);
                RoutedEventHandler clicked = (_, _) => {
                    errorText.Visibility = Visibility.Collapsed;
                    if (item.Id == BrandingCatalog.CustomLogo && !Branding.HasCustomLogo(model.Store.Root))
                    {
                        importBtn?.Focus(FocusState.Programmatic);
                        _ = PickLogoAsync();
                        return;
                    }
                    model.Settings.Logo = item.Id;
                    ((App)Application.Current).ApplyLogo();
                    RefreshLogos();
                    _ = model.RunAsync(model.PersistAsync);
                };
                card.Click += clicked;
                Ui.OnRelease(card, () => card.Click -= clicked);
                if (Ui.IsClay)
                {
                    var wrapped = ClayVisuals.WrapCardWithShadow(card, (float)ClayVisuals.ContainerRadius, isChrome: true, blurRadius: 18f, offsetY: 6f);
                    if (selected) ClayVisuals.StyleButton(card, selected: true, radius: ClayVisuals.ContainerRadius);
                    logoCards.Children.Add(wrapped);
                }
                else
                {
                    logoCards.Children.Add(card);
                }
            }
            LayoutLogos(logoCards.ActualWidth > 0 ? logoCards.ActualWidth : 900);
        }

        void LayoutLogos(double width)
        {
            int count = logoCards.Children.Count;
            if (count == 0) return;
            int columns = width < 560 ? 2 : 4;
            logoCards.ColumnDefinitions.Clear(); logoCards.RowDefinitions.Clear();
            for (int c = 0; c < columns; c++) logoCards.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            for (int r = 0; r < (count + columns - 1) / columns; r++) logoCards.RowDefinitions.Add(new() { Height = GridLength.Auto });
            for (int i = 0; i < count; i++)
            {
                var child = (FrameworkElement)logoCards.Children[i];
                Grid.SetColumn(child, i % columns);
                Grid.SetRow(child, i / columns);
            }
        }

        async Task PickLogoAsync()
        {
            errorText.Visibility = Visibility.Collapsed;
            var picker = new FileOpenPicker();
            foreach (string ext in new[] { ".png", ".jpg", ".jpeg", ".webp", ".bmp", ".gif" }) picker.FileTypeFilter.Add(ext);
            WinRT.Interop.InitializeWithWindow.Initialize(picker, WindowsIntegration.Handle(this));
            var file = await picker.PickSingleFileAsync();
            if (file == null) return;
            try
            {
                await Branding.ImportLogoAsync(file.Path, model.Store.Root);
                model.Settings.Logo = BrandingCatalog.CustomLogo;
                ((App)Application.Current).ApplyLogo();
                RefreshLogos();
                await model.PersistAsync();
            }
            catch
            {
                errorText.Text = I18n.T("settings.personalization.logo.invalidFile");
                errorText.Visibility = Visibility.Visible;
            }
        }

        importBtn = Ui.Button(I18n.T("settings.personalization.logo.importImage"), () => _ = model.RunAsync(PickLogoAsync));
        removeBtn = Ui.Button(I18n.T("settings.personalization.logo.removeImage"), () => {
            errorText.Visibility = Visibility.Collapsed;
            Branding.ClearCustomLogo(model.Store.Root);
            if (model.Settings.Logo == BrandingCatalog.CustomLogo) model.Settings.Logo = BrandingCatalog.AutoLogo;
            ((App)Application.Current).ApplyLogo();
            RefreshLogos();
            _ = model.RunAsync(model.PersistAsync);
        });
        actionButtons.Children.Add(importBtn);
        actionButtons.Children.Add(removeBtn);

        SizeChangedEventHandler logoResized = (_, args) => LayoutLogos(args.NewSize.Width);
        logoCards.SizeChanged += logoResized;
        Ui.OnRelease(logoCards, () => logoCards.SizeChanged -= logoResized);

        block.Children.Add(head);
        block.Children.Add(logoCards);
        block.Children.Add(errorText);
        block.Children.Add(Ui.Muted(I18n.T("settings.personalization.logo.disclaimer"), 11));
        section.Children.Add(block);
        RefreshLogos();
    }

    private void FontSettingsSection(StackPanel section, InfoBar restart)
    {
        var block = new StackPanel { Spacing = 12, Margin = new(0), Padding = new(0, 4, 0, 16) };
        var head = new Grid { ColumnSpacing = 16 };
        head.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        head.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        var titleCopy = new StackPanel { Spacing = 4 };
        titleCopy.Children.Add(Ui.Text(I18n.T("settings.personalization.font.title"), 15, true));
        titleCopy.Children.Add(Ui.Muted(I18n.T("settings.personalization.font.subtitle"), 12));
        head.Children.Add(titleCopy);

        var errorText = Ui.Muted("", 12);
        errorText.Foreground = Ui.Brush(Ui.P.Danger);
        errorText.Visibility = Visibility.Collapsed;

        var fontListPanel = new StackPanel { Spacing = 8 };
        var fontScroller = new ScrollViewer { Content = fontListPanel, MaxHeight = 320, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
        var installed = Branding.InstalledFamilies();
        var installedSet = new HashSet<string>(installed, StringComparer.OrdinalIgnoreCase);

        var curatedWinFamilies = new HashSet<string>(
            BrandingCatalog.WindowsFontPresets.Where(p => p.Windows != null && p.Windows != BrandingCatalog.DefaultFont).Select(p => p.Windows!),
            StringComparer.OrdinalIgnoreCase);
        var otherFamilies = installed.Where(f => !curatedWinFamilies.Contains(f)).ToArray();

        var otherCombo = new ComboBox { PlaceholderText = I18n.T("settings.personalization.font.otherPlaceholder"), MinWidth = 220, ItemsSource = otherFamilies };
        if (Ui.IsClay) ClayVisuals.StyleInput(otherCombo);
        AutomationProperties.SetName(otherCombo, I18n.T("settings.personalization.font.otherInstalled"));
        bool updatingCombo = false;

        async Task ApplyFontSelectionAsync(string nextFont)
        {
            errorText.Visibility = Visibility.Collapsed;
            model.Settings.Font = nextFont;
            await model.PersistAsync();
            if (!await ((App)Application.Current).ApplyFontAsync(fromPersonalization: true))
                restart.IsOpen = true;
        }

        void RefreshFontList()
        {
            foreach (var child in fontListPanel.Children) Ui.ReleaseTree(child);
            fontListPanel.Children.Clear();

            var items = new List<(string Id, string Label, FontFamily PreviewFont, string? CustomId)>();
            foreach (var custom in Branding.LoadCustomFonts(model.Store.Root))
            {
                items.Add((BrandingCatalog.CustomFontPrefix + custom.Id, custom.DisplayName,
                    new FontFamily($"ms-appx:///UserFonts/{custom.Id}.{custom.Format}#{custom.Family}"), custom.Id));
            }
            foreach (var preset in BrandingCatalog.WindowsFontPresets)
            {
                if (preset.Id != BrandingCatalog.DefaultFont && (preset.Windows == null || !installedSet.Contains(preset.Windows)))
                    continue;
                string label = !string.IsNullOrEmpty(preset.LabelKey) ? I18n.T(preset.LabelKey) : preset.Name;
                var ff = preset.Id == BrandingCatalog.DefaultFont ? new FontFamily("Segoe UI Variable Text") : new FontFamily(preset.Windows!);
                items.Add((preset.Id, label, ff, null));
            }

            foreach (var item in items)
            {
                bool selected = model.Settings.Font == item.Id;
                var row = new Grid
                {
                    ColumnSpacing = 8,
                    CornerRadius = new(Ui.IsClay ? ClayVisuals.ArtRadius : 12),
                    Background = Ui.Brush(Ui.P.Surface),
                    BorderBrush = Ui.Brush(selected ? Ui.P.Accent : (Ui.IsClay ? Ui.P.GlassBorder : ThemePalette.WithAlpha(Ui.P.Overlay, 0x12))),
                    BorderThickness = new(selected ? 2 : 1),
                };
                row.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
                row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });

                var copy = new Grid { ColumnSpacing = 12 };
                copy.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
                copy.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
                copy.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
                var nameRow = Ui.Row(Ui.Text(item.Label, 13, true));
                nameRow.Spacing = 8;
                if (item.CustomId != null)
                {
                    nameRow.Children.Add(new Border
                    {
                        CornerRadius = new(10),
                        Padding = new(8, 2, 8, 2),
                        Background = Ui.Brush(Ui.IsClay ? Ui.P.Raised : ThemePalette.WithAlpha(Ui.P.Overlay, 0x12)),
                        BorderBrush = Ui.IsClay ? Ui.Brush(Ui.P.GlassBorder) : null,
                        BorderThickness = new(Ui.IsClay ? 1 : 0),
                        Tag = ClayVisuals.KeepGeometryTag,
                        Child = Ui.Muted(I18n.T("settings.personalization.font.importedGroup"), 11)
                    });
                }
                copy.Children.Add(nameRow);

                var sample = new TextBlock
                {
                    Text = I18n.T("settings.personalization.font.sample"),
                    FontSize = 14,
                    FontFamily = item.PreviewFont,
                    Foreground = Ui.Brush(Ui.P.TextMuted),
                    VerticalAlignment = VerticalAlignment.Center,
                    TextTrimming = TextTrimming.CharacterEllipsis,
                    MaxLines = 1,
                };
                Grid.SetColumn(sample, 1);
                copy.Children.Add(sample);

                var check = new Border { Width = 22, Height = 22, CornerRadius = new(11), Background = Ui.Brush(Ui.P.Accent), Child = Ui.Icon("check", 14), Visibility = selected ? Visibility.Visible : Visibility.Collapsed, VerticalAlignment = VerticalAlignment.Center, Tag = ClayVisuals.KeepGeometryTag };
                Ui.Tint((FrameworkElement)check.Child, Ui.Brush(Ui.P.OnAccent));
                Grid.SetColumn(check, 2);
                copy.Children.Add(check);

                var optionBtn = new Button
                {
                    Content = copy,
                    MinHeight = 46,
                    Padding = new(14, 8, 14, 8),
                    HorizontalAlignment = HorizontalAlignment.Stretch,
                    HorizontalContentAlignment = HorizontalAlignment.Stretch,
                    Background = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0)),
                    BorderThickness = new(0),
                };
                if (Ui.IsClay) ClayVisuals.StyleFocus(optionBtn);
                AutomationProperties.SetName(optionBtn, item.Label + (selected ? ", " + I18n.T("settings.personalization.selectedState") : ""));
                RoutedEventHandler chooseClick = (_, _) => _ = model.RunAsync(() => ApplyFontSelectionAsync(item.Id));
                optionBtn.Click += chooseClick;
                Ui.OnRelease(optionBtn, () => optionBtn.Click -= chooseClick);
                row.Children.Add(optionBtn);

                if (item.CustomId is { } customId)
                {
                    var removeBtn = Ui.IconButton("trash", $"{I18n.T("settings.personalization.font.remove")} {item.Label}", () => {
                        Branding.DeleteCustomFont(customId, model.Store.Root);
                        string next = model.Settings.Font == item.Id ? BrandingCatalog.DefaultFont : model.Settings.Font;
                        _ = model.RunAsync(() => ApplyFontSelectionAsync(next));
                    });
                    removeBtn.Margin = new(0, 0, 6, 0);
                    Grid.SetColumn(removeBtn, 1);
                    row.Children.Add(removeBtn);
                }
                fontListPanel.Children.Add(row);
            }

            updatingCombo = true;
            if (BrandingCatalog.IsSystemFontChoice(model.Settings.Font))
            {
                string sysName = model.Settings.Font[BrandingCatalog.SystemFontPrefix.Length..];
                otherCombo.SelectedIndex = Array.FindIndex(otherFamilies, f => f.Equals(sysName, StringComparison.OrdinalIgnoreCase));
            }
            else
            {
                otherCombo.SelectedIndex = -1;
            }
            updatingCombo = false;
        }

        async Task PickFontAsync()
        {
            errorText.Visibility = Visibility.Collapsed;
            var picker = new FileOpenPicker();
            picker.FileTypeFilter.Add(".ttf");
            picker.FileTypeFilter.Add(".otf");
            WinRT.Interop.InitializeWithWindow.Initialize(picker, WindowsIntegration.Handle(this));
            var file = await picker.PickSingleFileAsync();
            if (file == null) return;
            try
            {
                var entry = Branding.ImportFont(file.Path, model.Store.Root);
                await ApplyFontSelectionAsync(BrandingCatalog.CustomFontPrefix + entry.Id);
            }
            catch (InvalidOperationException ex) when (ex.Message == "FONT_LIMIT")
            {
                errorText.Text = I18n.T("settings.personalization.font.limitReached");
                errorText.Visibility = Visibility.Visible;
            }
            catch
            {
                errorText.Text = I18n.T("settings.personalization.font.invalidNativeFile");
                errorText.Visibility = Visibility.Visible;
            }
        }

        var importFontBtn = Ui.Button(I18n.T("settings.personalization.font.importFont"), () => _ = model.RunAsync(PickFontAsync));
        Grid.SetColumn(importFontBtn, 1);
        head.Children.Add(importFontBtn);

        SelectionChangedEventHandler otherChanged = (_, _) => {
            if (updatingCombo || otherCombo.SelectedIndex < 0) return;
            string chosen = otherFamilies[otherCombo.SelectedIndex];
            _ = model.RunAsync(() => ApplyFontSelectionAsync(BrandingCatalog.SystemFontPrefix + chosen));
        };
        otherCombo.SelectionChanged += otherChanged;
        Ui.OnRelease(otherCombo, () => otherCombo.SelectionChanged -= otherChanged);

        block.Children.Add(head);
        block.Children.Add(fontScroller);
        if (otherFamilies.Length > 0)
            block.Children.Add(SettingRow(I18n.T("settings.personalization.font.otherInstalled"), I18n.T("settings.personalization.font.subtitle"), otherCombo));
        block.Children.Add(errorText);
        block.Children.Add(Ui.Muted(I18n.T("settings.personalization.font.disclaimer"), 11));
        section.Children.Add(block);
        RefreshFontList();
    }

    private FrameworkElement ThemeCard(string id, Action choose)
    {
        string resolved = Themes.Modes(id).Contains(ThemeStartup.Resolved) ? ThemeStartup.Resolved : Themes.Modes(id)[0];
        var palette = Themes.Get(id, resolved);
        // A miniature of the app drawn with that theme's own colours, whatever theme is active.
        var preview = new Grid { Height = 92, CornerRadius = new(Ui.IsClay ? ClayVisuals.ArtRadius : 10), Background = Ui.Brush(palette.Bg), Padding = new(10) };
        preview.ColumnDefinitions.Add(new() { Width = new(34) }); preview.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        var rail = new StackPanel { Spacing = 6 };
        rail.Children.Add(new Border { Width = 10, Height = 10, CornerRadius = new(5), Background = Ui.Brush(palette.Accent), HorizontalAlignment = HorizontalAlignment.Left });
        foreach (double width in new[] { 22.0, 16, 18 }) rail.Children.Add(new Border { Width = width, Height = 3, CornerRadius = new(2), Background = Ui.Brush(palette.TextMuted), HorizontalAlignment = HorizontalAlignment.Left });
        preview.Children.Add(rail);
        var body = new Grid { RowSpacing = 6 }; Grid.SetColumn(body, 1);
        body.RowDefinitions.Add(new() { Height = new(1, GridUnitType.Star) }); body.RowDefinitions.Add(new() { Height = new(18) });
        var tiles = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5 };
        bool isClay = Themes.IsClay(id);
        var clay = isClay ? Themes.Clay(id, resolved) : null;
        string clayStroke = resolved == "light" ? clay?.DropContact ?? palette.FrameEdge : clay?.Highlight ?? palette.FrameEdge;
        for (int i = 0; i < 3; i++) tiles.Children.Add(new Border
        {
            Width = 26, Height = 30, CornerRadius = new(isClay ? 7 : 5),
            Background = Ui.Brush(isClay ? (resolved == "dark" ? palette.Raised : palette.Surface) : palette.Raised),
            BorderBrush = isClay ? Ui.Brush(clayStroke) : null,
            BorderThickness = new(isClay ? 1 : 0)
        });
        body.Children.Add(tiles);
        var player = isClay
            ? new Border
            {
                CornerRadius = new(9),
                Background = Ui.Brush(palette.PlayerGlass),
                BorderBrush = Ui.Brush(clayStroke),
                BorderThickness = new(1)
            }
            : new Border { CornerRadius = new(9), Background = Ui.Brush(palette.Glass), BorderBrush = Ui.Brush(palette.GlassBorder), BorderThickness = new(1) };
        player.Child = new Border { Width = 34, Height = 3, CornerRadius = new(2), Background = Ui.Brush(palette.Accent), VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
        Grid.SetRow(player, 1); body.Children.Add(player);
        preview.Children.Add(body);
        if (Themes.IsMinimal(id)) preview = MinimalPreview(palette);

        var name = Ui.Text(Themes.Name(id), 14, true);
        var check = new Border { Name = "ThemeCheck", Width = 22, Height = 22, CornerRadius = new(11), Background = Ui.IsClay ? null : Ui.Brush(Ui.P.Accent), Child = Ui.Icon("check", 14), Visibility = Visibility.Collapsed, HorizontalAlignment = HorizontalAlignment.Right, Tag = ClayVisuals.KeepGeometryTag };
        Ui.Tint((FrameworkElement)check.Child, Ui.Brush(Ui.IsClay ? Ui.P.Accent : Ui.P.OnAccent));
        var heading = new Grid(); heading.Children.Add(name); heading.Children.Add(check);
        var text = new StackPanel { Spacing = 4 }; text.Children.Add(heading);
        var philosophy = Ui.Row(Ui.Muted(Themes.Philosophy(id), 12));
        FrameworkElement? colorTagElement = null;
        if (Themes.IsColor(id))
        {
            var choice = ThemeColors.For(model.Settings.ThemeColors, id);
            bool spanish = I18n.CurrentLocale.StartsWith("es", StringComparison.OrdinalIgnoreCase);
            string colorName = choice.Preset is { } presetId && Palette.Presets.FirstOrDefault(p => p.Id == presetId) is { } preset
                ? preset.Name.GetValueOrDefault(spanish ? "es" : "en") ?? preset.Id
                : I18n.T("settings.personalization.color.custom");
            var colorTag = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, Margin = new(0, 2, 0, 0) };
            colorTag.Children.Add(new Border { Width = 8, Height = 8, CornerRadius = new(4), Background = Ui.Brush(palette.Accent), VerticalAlignment = VerticalAlignment.Center, Tag = ClayVisuals.KeepGeometryTag });
            colorTag.Children.Add(Ui.Muted(colorName, 11));
            colorTagElement = colorTag;
        }
        if (Themes.Modes(id).Count == 1) philosophy.Children.Add(new Border
        {
            CornerRadius = new(10), Padding = new(8, 2, 8, 2),
            Background = Ui.Brush(Ui.IsClay ? Ui.P.Raised : ThemePalette.WithAlpha(Ui.P.Overlay, 0x12)),
            BorderBrush = Ui.IsClay ? Ui.Brush(Ui.P.GlassBorder) : null,
            BorderThickness = new(Ui.IsClay ? 1 : 0),
            Tag = ClayVisuals.KeepGeometryTag,
            Child = Ui.Muted("Solo oscuro", 11)
        });
        text.Children.Add(philosophy);
        if (colorTagElement != null) text.Children.Add(colorTagElement);
        var content = new StackPanel { Spacing = 12 }; content.Children.Add(preview); content.Children.Add(text);
        Button card = Ui.IsClay ? new ClayVisuals.ClayChoice() : new Button();
        card.Tag = id;
        card.Content = content;
        card.Padding = Ui.IsClay ? new(12) : new(10);
        card.CornerRadius = new(Ui.IsClay ? ClayVisuals.ContainerRadius : 14);
        card.HorizontalAlignment = HorizontalAlignment.Stretch;
        card.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        card.Background = Ui.Brush(Ui.P.Surface);
        card.BorderThickness = new(2);
        AutomationProperties.SetName(card, $"Tema {Themes.Name(id)}, {Themes.Philosophy(id)}");
        RoutedEventHandler clicked = (_, _) => choose();
        card.Click += clicked; Ui.OnRelease(card, () => card.Click -= clicked);
        if (!Ui.IsClay) return card;

        ClayVisuals.StyleButton(card, radius: ClayVisuals.ContainerRadius);
        return ClayVisuals.WrapCardWithShadow(card, isChrome: true, blurRadius: 18f, offsetY: 7f);
    }

    /// <summary>Lila Minimal miniature: flat rows split by hairlines and one 2 px ink bar, no filled tiles or shadows.</summary>
    private static Grid MinimalPreview(ThemePalette palette)
    {
        var preview = new Grid { Height = 92, CornerRadius = new(4), Background = Ui.Brush(palette.Bg), BorderBrush = Ui.Brush(palette.Line), BorderThickness = new(1), Padding = new(12, 8, 12, 8) };
        var rows = new StackPanel();
        double[] widths = [0.62, 0.48, 0.54];
        for (int i = 0; i < widths.Length; i++)
        {
            var row = new Grid { Height = 24 };
            if (i == 0) row.Children.Add(new Border { Width = 2, Height = 14, Background = Ui.Brush(palette.Text), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center });
            var line = new Border { Height = 2, Margin = new(i == 0 ? 10 : 0, 0, 0, 0), Background = Ui.Brush(i == 0 ? palette.Text : palette.TextMuted), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center };
            double fraction = widths[i];
            row.SizeChanged += (_, e) => line.Width = Math.Max(0, e.NewSize.Width * fraction);
            row.Children.Add(line);
            rows.Children.Add(row);
            if (i < widths.Length - 1) rows.Children.Add(new Border { Height = 1, Background = Ui.Brush(palette.Line) });
        }
        preview.Children.Add(rows);
        return preview;
    }

    private static void PaintThemeCard(Button card, bool selected)
    {
        if (Ui.IsClay)
        {
            ClayVisuals.StyleButton(card, selected: selected, radius: ClayVisuals.ContainerRadius);
            if (card is ClayVisuals.ClayChoice choice) choice.SetSelected(selected);
        }
        else card.BorderBrush = Ui.Brush(selected ? Ui.P.Accent : (Ui.IsMinimal ? Ui.P.GlassBorder : ThemePalette.WithAlpha(Ui.P.Overlay, 0x12)));
        var heading = card.Content is StackPanel { Children: [_, StackPanel { Children: [Grid title, ..] }] } ? title : null;
        var check = heading?.Children.OfType<Border>().FirstOrDefault();
        if (!Ui.IsClay && check == null)
            check = Ui.Find<StackPanel>(card)?.Children.OfType<StackPanel>().FirstOrDefault()?.Children.OfType<Grid>()
                .FirstOrDefault()?.Children.OfType<Border>().FirstOrDefault(border => border.Name == "ThemeCheck");
        if (Ui.IsClay && heading?.Children.FirstOrDefault() is TextBlock label)
        {
            label.Foreground = card.Foreground;
            label.FontWeight = selected ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal;
        }
        if (Ui.IsMinimal) MinimalPickerCard(card, selected, check);
        if (check != null) check.Visibility = selected ? Visibility.Visible : Visibility.Collapsed;
        AutomationProperties.SetItemStatus(card, selected ? "Seleccionado" : "");
        // Narrator does not reliably read ItemStatus on a button, so the name carries the state too.
        if (card.Tag is string id) AutomationProperties.SetName(card, $"Tema {Themes.Name(id)}, {Themes.Philosophy(id)}{(selected ? ", seleccionado" : "")}");
    }

    private static int MinimalPickerColumns(double width, double gap)
        => transparencySettings.TextScaleFactor > 1.3 || width < 320 + gap ? 1 : width < 640 + 3 * gap ? 2 : 4;

    private static void MinimalPickerCard(Button card, bool selected, Border? check)
    {
        MinimalVisuals.Chip(card, selected);
        card.CornerRadius = new(MinimalVisuals.PanelRadius);
        if (check == null) return;
        check.CornerRadius = new(MinimalVisuals.ControlRadius);
        check.Background = Ui.Brush(Ui.P.Text);
        if (check.Child is FrameworkElement icon) Ui.Tint(icon, Ui.Brush(Ui.P.OnText));
    }

    private static FrameworkElement ComingSoonCard()
    {
        var placeholder = new Border
        {
            Height = 92,
            CornerRadius = new(Ui.IsClay ? ClayVisuals.ArtRadius : 10),
            BorderBrush = Ui.Brush(Ui.IsClay ? Ui.P.GlassBorder : ThemePalette.WithAlpha(Ui.P.Overlay, 0x1A)),
            BorderThickness = new(1),
            Tag = Ui.IsClay ? ClayVisuals.KeepGeometryTag : null,
            Child = Ui.Icon("clock", 20)
        };
        ((FrameworkElement)placeholder.Child).HorizontalAlignment = HorizontalAlignment.Center; ((FrameworkElement)placeholder.Child).VerticalAlignment = VerticalAlignment.Center;
        var text = new StackPanel { Spacing = 4 }; text.Children.Add(Ui.Muted("Próximamente", 14)); text.Children.Add(Ui.Muted("Nuevo tema en preparación", 12));
        var content = new StackPanel { Spacing = 12 }; content.Children.Add(placeholder); content.Children.Add(text);
        var card = new Border
        {
            Padding = new(10),
            CornerRadius = new(Ui.IsClay ? ClayVisuals.ContainerRadius : 14),
            Background = Ui.Brush(Ui.IsClay ? Ui.P.Bg : Ui.P.Surface),
            BorderBrush = Ui.Brush(Ui.IsClay ? Ui.P.GlassBorder : ThemePalette.WithAlpha(Ui.P.Overlay, 0x0D)),
            BorderThickness = new(Ui.IsClay ? 1 : 2),
            Tag = Ui.IsClay ? ClayVisuals.KeepGeometryTag : null,
            Child = content
        };
        if (Ui.IsClay) AutomationProperties.SetAutomationId(card, "clay-coming-soon");
        AutomationProperties.SetItemStatus(card, "No disponible");
        AutomationProperties.SetName(card, "Próximamente, nuevo tema en preparación, no disponible");
        return card;
    }
}
