using System.Globalization;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Openfy.Windows.Services;
using Windows.Storage.Pickers;
using Openfy.Core;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    private static string TransparencyLabel => I18n.T("settings.playbackAndAppearance.transparency");
    private static readonly string[] TransparencyModes = ["default", "on", "off"];

    private void BuildSettingsCatalog()
    {
        personalizationSection = null;
        equalizerSection = null;
        equalizerHeading = null;
        transitionsSection = null;
        switch (model.SettingsSection)
        {
            case "personalization":
                catalog.Children.Add(SettingsSubpageHeader(I18n.T("settings.personalization.title")));
                PersonalizationSettings();
                break;
            case "library":
                catalog.Children.Add(SettingsSubpageHeader(I18n.T("settings.library.title")));
                BuildLibrarySettings();
                break;
            case "playback":
                catalog.Children.Add(SettingsSubpageHeader(I18n.T("settings.playbackAndAppearance.title")));
                BuildPlaybackSettings();
                break;
            case "equalizer":
                catalog.Children.Add(SettingsSubpageHeader(I18n.T("settings.equalizer.title")));
                EqualizerSettings();
                break;
            case "transitions":
                catalog.Children.Add(SettingsSubpageHeader(
                    I18n.T("settings.hub.transitionsTitle"),
                    I18n.T("settings.hub.transitionsDesc")));
                TransitionsSettings();
                break;
            case "shortcuts":
                catalog.Children.Add(SettingsSubpageHeader(I18n.T("shortcuts.title")));
                ShortcutSettings();
                break;
            case "android":
                catalog.Children.Add(SettingsSubpageHeader(
                    I18n.T("desktop.settings.androidSection"),
                    I18n.T("lanSync.sectionDesc")));
                BuildAndroidSettings();
                break;
            case "system":
                catalog.Children.Add(SettingsSubpageHeader(I18n.T("settings.hub.systemTitle")));
                BuildSystemSettings();
                break;
            case "spotify-import":
                catalog.Children.Add(SettingsSubpageHeader(I18n.T("spotifyImport.title")));
                BuildSpotifyImportSettings();
                break;
            default:
                BuildSettingsHub();
                break;
        }
    }

    private FrameworkElement SettingsSubpageHeader(string title, string? description = null)
    {
        var backCopy = Ui.Row(Ui.Icon("back", 16), Ui.Text(I18n.T("settings.title"), 13, true));
        backCopy.Spacing = 6;
        var back = Ui.Button(I18n.T("settings.title"), () =>
        {
            pendingNavNudge = -20f;
            pendingNavNudgeTime = Environment.TickCount64;
            NavigateLocal("settings");
        }, I18n.T("common.backTo", ("label", I18n.T("settings.title"))));
        back.Content = backCopy;
        back.MinHeight = 36;
        back.Height = 36;
        back.Padding = new(12, 0, 14, 0);
        back.HorizontalAlignment = HorizontalAlignment.Left;
        Ui.Tint(backCopy, back.Foreground);
        if (backCopy.Children[1] is TextBlock backLabel) backLabel.Foreground = back.Foreground;
        ToolTipService.SetToolTip(back, I18n.T("common.back"));

        var pageTitle = Ui.IsMinimal ? Ui.Text(title, MinimalVisuals.PageTitle, true) : Ui.Heading(title, 40);
        pageTitle.CharacterSpacing = -35;
        if (!Ui.IsMinimal) pageTitle.FontWeight = Microsoft.UI.Text.FontWeights.Bold;
        AutomationProperties.SetHeadingLevel(pageTitle, AutomationHeadingLevel.Level1);

        var header = new StackPanel { Spacing = 14, Margin = new(0, 0, 0, 20) };
        header.Children.Add(ClayVisuals.WrapControl(back));
        header.Children.Add(pageTitle);
        if (!string.IsNullOrWhiteSpace(description))
        {
            var subtitle = Ui.Muted(description, 13);
            subtitle.LineHeight = 20;
            subtitle.Margin = new(0, -6, 0, 0);
            header.Children.Add(subtitle);
        }
        if (Ui.IsMinimal)
        {
            var divider = new Border { Background = Ui.Brush(Ui.P.Line), Margin = new(0, 2, 0, 0) };
            MinimalVisuals.Hairline(divider, px => divider.Height = px);
            header.Children.Add(divider);
        }
        return header;
    }

    private void BuildSettingsHub()
    {
        catalog.Children.Add(CatalogPageHeading(I18n.T("settings.greeting"), I18n.T("settings.title")));
        var version = ReleaseInfo.Current;
        var versionLabel = Ui.Muted($"Openfy v{version.Version} · #{version.Build}", 13);
        versionLabel.Margin = new(0, -14, 0, 12);
        catalog.Children.Add(versionLabel);

        var updatesSection = SettingsSection(I18n.T("settings.updates.title"));
        var updateStatus = Ui.Muted(model.Updates?.Status ?? $"Openfy v{version.Version} · #{version.Build}", 13);
        updateStatus.Margin = new(0, 0, 0, 12);
        if (model.Updates is { } activeUpdates)
        {
            Action updatesChanged = () => DispatcherQueue.TryEnqueue(() => { if (!released) updateStatus.Text = activeUpdates.Status; });
            activeUpdates.Changed += updatesChanged;
            Ui.OnRelease(updateStatus, () => activeUpdates.Changed -= updatesChanged);
        }
        var notesBtn = Ui.AsyncButton(I18n.T("settings.updates.releaseNotes"), model, ShowReleaseNotesHistoryAsync);
        var checkBtn = Ui.AsyncButton(I18n.T("settings.updates.check"), model, async () =>
        {
            if (model.Updates is { } updates) { await updates.CheckAsync(); updateStatus.Text = updates.Status; }
            else updateStatus.Text = I18n.T("settings.updates.title");
        });
        var updateActions = Ui.Row(ClayVisuals.WrapControl(notesBtn), ClayVisuals.WrapControl(checkBtn));
        updateActions.Spacing = 10;
        updateActions.Margin = new(0, 0, 0, 16);
        updatesSection.Children.Add(updateStatus);
        updatesSection.Children.Add(updateActions);

        void OpenSection(string section)
        {
            pendingNavNudge = 20f;
            pendingNavNudgeTime = Environment.TickCount64;
            NavigateLocal("settings", section);
        }

        int pending = model.Library.Tracks.Count(track => track.Conversion != "ready");
        string? librarySummary = pending > 0 ? I18n.Tp("settings.hub.pendingCount", pending, ("count", pending)) : null;
        var (eqSummary, eqAccent) = EqualizerHubSummary();
        var (transitionsSummary, transitionsAccent) = TransitionsHubSummary();

        var (eqRow, updateEqSummary) = SettingsCategoryRow(
            I18n.T("settings.equalizer.title"),
            I18n.T("settings.equalizer.description"),
            eqSummary,
            eqAccent,
            () => OpenSection("equalizer"));

        var (transitionsRow, updateTransitionsSummary) = SettingsCategoryRow(
            I18n.T("settings.hub.transitionsTitle"),
            I18n.T("settings.hub.transitionsDesc"),
            transitionsSummary,
            transitionsAccent,
            () => OpenSection("transitions"));

        Action effectsChanged = () =>
        {
            var (nextEqSummary, nextEqAccent) = EqualizerHubSummary();
            updateEqSummary(nextEqSummary, nextEqAccent);
            var (nextTrSummary, nextTrAccent) = TransitionsHubSummary();
            updateTransitionsSummary(nextTrSummary, nextTrAccent);
        };
        model.AudioEffectsChanged += effectsChanged;
        Ui.OnRelease(eqRow, () => model.AudioEffectsChanged -= effectsChanged);

        var rows = new FrameworkElement[]
        {
            SettingsCategoryRow(I18n.T("settings.personalization.title"), I18n.T("settings.hub.personalizationDesc"), PersonalizationHubSummary(), false, () => OpenSection("personalization")).Row,
            SettingsCategoryRow(I18n.T("settings.library.title"), I18n.T("settings.hub.desktopLibraryDesc"), librarySummary, pending > 0, () => OpenSection("library")).Row,
            SettingsCategoryRow(I18n.T("spotifyImport.title"), I18n.T("spotifyImport.entry.desc"), null, false, () => OpenSection("spotify-import")).Row,
            SettingsCategoryRow(I18n.T("settings.playbackAndAppearance.title"), I18n.T("settings.hub.desktopPlaybackDesc"), null, false, () => OpenSection("playback")).Row,
            eqRow,
            transitionsRow,
            SettingsCategoryRow(I18n.T("shortcuts.title"), I18n.T("settings.hub.shortcutsDesc"), null, false, () => OpenSection("shortcuts")).Row,
            SettingsCategoryRow(I18n.T("desktop.settings.androidSection"), I18n.T("settings.hub.androidDesc"), null, false, () => OpenSection("android")).Row,
            SettingsCategoryRow(I18n.T("settings.hub.systemTitle"), I18n.T("settings.hub.systemDesc"), null, false, () => OpenSection("system")).Row,
        };

        var menuStack = new StackPanel { Spacing = 0 };
        for (int i = 0; i < rows.Length; i++)
        {
            if (i > 0) menuStack.Children.Add(HubDivider());
            menuStack.Children.Add(rows[i]);
        }

        if (Ui.IsClay)
        {
            var shell = new Border
            {
                Child = menuStack,
                Padding = new(8, 6, 8, 6),
                Margin = new(0, 0, 0, 14),
                CornerRadius = new(ClayVisuals.ContainerRadius),
                Background = ClayVisuals.MoldedFill(Ui.P.Surface),
            };
            catalog.Children.Add(ClayVisuals.WrapCardWithShadow(shell, isChrome: true, blurRadius: 24, offsetY: 10));
        }
        else if (Ui.IsMinimal)
        {
            var shell = new Border
            {
                Child = menuStack,
                Margin = new(0, 4, 0, 20),
                CornerRadius = new(0),
                BorderBrush = Ui.Brush(Ui.P.Line),
            };
            MinimalVisuals.Hairline(shell, px => shell.BorderThickness = new(0, px, 0, px));
            catalog.Children.Add(shell);
        }
        else
        {
            var shell = new Border
            {
                Child = menuStack,
                Padding = new(8, 6, 8, 6),
                Margin = new(0, 4, 0, 20),
                CornerRadius = new(16),
                Background = Ui.IsGlass ? Ui.Glass(Ui.P.GlassSolid, .8) : Ui.Brush(Ui.P.Surface),
                BorderBrush = Ui.Brush(Ui.IsGlass ? Ui.P.GlassBorder : ThemePalette.WithAlpha(Ui.P.Overlay, 0x14)),
                BorderThickness = new(1),
            };
            catalog.Children.Add(shell);
        }

        var report = SettingsSection();
        var email = Ui.Muted(BugReport.Address, 13);
        email.IsTextSelectionEnabled = true;
        var openMail = Ui.AsyncButton(I18n.T("settings.bugReport.open"), model, async () =>
        {
            var draft = BugReport.Mailto(version, I18n.T("settings.bugReport.title"), I18n.T("settings.bugReport.questions"));
            if (!await global::Windows.System.Launcher.LaunchUriAsync(draft))
                throw new InvalidOperationException(I18n.T("settings.bugReport.openFailed"));
        });
        report.Children.Add(SettingRow(I18n.T("settings.bugReport.title"), I18n.T("settings.bugReport.description"), openMail));
        report.Children.Add(email);
    }

    private static FrameworkElement HubDivider()
    {
        if (Ui.IsMinimal)
        {
            var line = new Border { Background = Ui.Brush(Ui.P.Line) };
            MinimalVisuals.Hairline(line, px => line.Height = px);
            return line;
        }
        return new Border
        {
            Height = 1,
            Margin = Ui.IsClay ? new Thickness(12, 2, 12, 2) : new Thickness(14, 2, 14, 2),
            Background = Ui.Brush(Ui.IsClay ? Ui.P.Line : ThemePalette.WithAlpha(Ui.P.Overlay, 0x0F)),
        };
    }

    private (Button Row, Action<string?, bool> UpdateSummary) SettingsCategoryRow(
        string title,
        string subtitle,
        string? summary,
        bool summaryAccent,
        Action onClick)
    {
        var copy = new StackPanel { Spacing = 3, VerticalAlignment = VerticalAlignment.Center };
        copy.Children.Add(Ui.Text(title, 14, true));
        var subtitleBlock = Ui.Muted(subtitle, 12);
        subtitleBlock.MaxLines = 2;
        subtitleBlock.TextTrimming = TextTrimming.CharacterEllipsis;
        copy.Children.Add(subtitleBlock);

        var summaryBlock = Ui.Text(summary ?? "", 12, summaryAccent);
        summaryBlock.TextTrimming = TextTrimming.CharacterEllipsis;
        summaryBlock.MaxLines = 1;
        summaryBlock.MaxWidth = 210;
        summaryBlock.VerticalAlignment = VerticalAlignment.Center;

        var chevron = Ui.Icon("forward", 18);
        Ui.Tint(chevron, Ui.Brush(Ui.P.TextMuted));

        var trailing = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        trailing.Children.Add(summaryBlock);
        trailing.Children.Add(chevron);
        Grid.SetColumn(trailing, 1);

        var grid = new Grid { ColumnSpacing = 16 };
        grid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        grid.Children.Add(copy);
        grid.Children.Add(trailing);

        var row = new Button
        {
            Content = grid,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            MinHeight = 62,
            Padding = Ui.IsMinimal ? new Thickness(4, 14, 4, 14) : new Thickness(14, 12, 14, 12),
            BorderThickness = new Thickness(0),
            Background = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x00)),
            Foreground = Ui.Brush(Ui.P.Text),
        };

        if (Ui.IsClay)
        {
            ClayVisuals.StyleButton(row, flat: true, radius: ClayVisuals.ArtRadius);
            row.Resources["ButtonBackgroundPointerOver"] = ClayVisuals.MoldedFill(Ui.P.Raised);
            row.Resources["ButtonBackgroundPressed"] = ClayVisuals.WellFill(pressed: true);
            MotionUi.AttachTactile(row, TactileKind.Button);
        }
        else if (Ui.IsMinimal)
        {
            MinimalVisuals.Flat(row);
            row.CornerRadius = new(0);
            MinimalVisuals.ButtonStates(row, Ui.Brush(Ui.P.Raised), Ui.Brush(Ui.P.Raised));
            MinimalVisuals.Focus(row, inward: true);
        }
        else
        {
            row.CornerRadius = new(12);
            StateBrushes.Register(row,
                "ButtonBackgroundPointerOver", "ButtonBackgroundPressed",
                "ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed",
                "ButtonForegroundPointerOver", "ButtonForegroundPressed")
                .Set(ArtistThemes.Color(ThemePalette.WithAlpha(Ui.P.Overlay, 0x0A)), "ButtonBackgroundPointerOver")
                .Set(ArtistThemes.Color(ThemePalette.WithAlpha(Ui.P.Overlay, 0x12)), "ButtonBackgroundPressed")
                .Set(global::Windows.UI.Color.FromArgb(0, 0, 0, 0), "ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed")
                .Set(ArtistThemes.Color(Ui.P.Text), "ButtonForegroundPointerOver", "ButtonForegroundPressed");
            MotionUi.AttachTactile(row, TactileKind.Button);
        }

        void UpdateSummary(string? nextSummary, bool nextAccent)
        {
            bool visible = !string.IsNullOrEmpty(nextSummary);
            summaryBlock.Text = nextSummary ?? "";
            summaryBlock.Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
            summaryBlock.FontWeight = nextAccent ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal;
            summaryBlock.Foreground = Ui.Brush(nextAccent ? Ui.P.Accent : Ui.P.TextMuted);
            AutomationProperties.SetName(row, visible ? $"{title}, {nextSummary}. {subtitle}" : $"{title}. {subtitle}");
        }
        UpdateSummary(summary, summaryAccent);

        RoutedEventHandler clicked = (_, _) => onClick();
        row.Click += clicked;
        Ui.OnRelease(row, () => row.Click -= clicked);
        return (row, UpdateSummary);
    }

    private string PersonalizationHubSummary()
    {
        string themeId = Themes.IsKnown(model.Settings.Theme) ? model.Settings.Theme : Themes.ClassicId;
        string themeKey = $"settings.personalization.themes.{themeId}.name";
        string themeName = I18n.T(themeKey);
        if (themeName == themeKey) themeName = Themes.Name(themeId);
        string resolvedMode = Themes.Modes(themeId).Count == 1 ? Themes.Modes(themeId)[0] : model.Settings.ThemeMode;
        string modeKey = resolvedMode switch
        {
            "light" => "settings.personalization.modes.light",
            "dark" => "settings.personalization.modes.dark",
            _ => "settings.personalization.modes.system",
        };
        return $"{themeName} · {I18n.T(modeKey)}";
    }

    private (string Summary, bool Accent) EqualizerHubSummary()
    {
        if (!model.EqualizerEnabled)
            return (I18n.T("settings.equalizer.off"), false);
        var preset = model.EqualizerPresets.FirstOrDefault(p => p.Id == model.AudioEffects.Equalizer.PresetId);
        string eqLabel = preset != null ? PresetDisplayName(preset) : I18n.T("settings.equalizer.manual");
        return (eqLabel, true);
    }

    private (string Summary, bool Accent) TransitionsHubSummary()
    {
        string mode = MixAnalysis.SanitizeTransitionMode(model.TransitionMode);
        if (mode == "off")
            return (I18n.T("settings.equalizer.transitions.off"), false);
        string modeLabel = mode == "automix"
            ? I18n.T("settings.equalizer.transitions.automix")
            : I18n.T("settings.equalizer.transitions.crossfade");
        string detail = model.SmartDuration
            ? I18n.T("settings.equalizer.transitions.autoShort")
            : FormatCrossfadeDuration(model.CrossfadeSeconds);
        return ($"{modeLabel} · {detail}", true);
    }

    private void BuildLibrarySettings()
    {
        var library = SettingsSection();
        library.Children.Add(SettingRow(I18n.T("settings.library.pcConnection"), I18n.T("settings.library.pcConnectedDesc"), Ui.AsyncButton(I18n.T("common.refresh"), model, model.RefreshAsync)));
        library.Children.Add(SettingRow(I18n.T("settings.library.addMusic"), I18n.T("settings.library.addMusicDesc"), Ui.AsyncButton(I18n.T("common.import"), model, ShowImportAsync)));
        library.Children.Add(SettingRow(I18n.T("desktop.settings.webSession"), I18n.T("desktop.settings.webSessionDesc"), Ui.AsyncButton(I18n.T("settings.windowsApp.importSession"), model, ImportWebSessionAsync)));
        library.Children.Add(SettingRow(I18n.T("desktop.settings.exportSession"), I18n.T("desktop.settings.exportSessionDesc"), Ui.AsyncButton(I18n.T("desktop.settings.exportSession"), model, async () =>
        {
            var picker = new FileSavePicker { SuggestedFileName = "openfy-sesion" }; picker.FileTypeChoices.Add("JSON", new[] { ".json" }); WinRT.Interop.InitializeWithWindow.Initialize(picker, WindowsIntegration.Handle(this));
            var file = await picker.PickSaveFileAsync(); if (file == null) return;
            await model.ExportSessionAsync(file.Path);
        })));
        var conversions = SettingsSection(I18n.T("settings.conversions.title"));
        int pending = model.Library.Tracks.Count(track => track.Conversion != "ready");
        conversions.Children.Add(SettingRow(I18n.T("desktop.settings.iphoneVersions"), pending == 0 ? I18n.T("desktop.settings.iphoneReady") : I18n.T("desktop.settings.iphonePending", ("count", pending)), Ui.AsyncButton(I18n.T("settings.conversions.resumeRetry"), model, async () => { await model.Api.SendAsync<System.Text.Json.JsonElement>("api/conversions", HttpMethod.Post); })));
    }

    private void BuildPlaybackSettings()
    {
        var appearance = SettingsSection();
        var queuePosition = new ComboBox
        {
            ItemsSource = new[] { I18n.T("settings.playbackAndAppearance.queuePositionEnd"), I18n.T("settings.playbackAndAppearance.queuePositionNext") },
            SelectedIndex = model.Settings.QueuePosition == QueueInsertion.Next ? 1 : 0
        };
        if (Ui.IsClay) { queuePosition.CornerRadius = new(14); ClayVisuals.StyleFocus(queuePosition); }
        AutomationProperties.SetName(queuePosition, I18n.T("settings.playbackAndAppearance.queuePosition"));
        SelectionChangedEventHandler queuePositionChanged = (_, _) =>
        {
            if (queuePosition.SelectedIndex < 0) return;
            model.Settings.QueuePosition = queuePosition.SelectedIndex == 1 ? QueueInsertion.Next : QueueInsertion.End;
            model.NotifySettingsChanged();
            _ = model.RunAsync(model.PersistAsync);
        };
        queuePosition.SelectionChanged += queuePositionChanged;
        Ui.OnRelease(queuePosition, () => queuePosition.SelectionChanged -= queuePositionChanged);
        appearance.Children.Add(SettingRow(I18n.T("settings.playbackAndAppearance.queuePosition"), I18n.T("settings.playbackAndAppearance.queuePositionDesc"), queuePosition));
        var effects = new ToggleSwitch { IsOn = model.Settings.Effects, OffContent = "", OnContent = "", MinWidth = 48 }; AutomationProperties.SetName(effects, I18n.T("settings.playbackAndAppearance.ambientMotionAria"));
        effects.Toggled += (_, _) => { model.Settings.Effects = effects.IsOn; model.NotifySettingsChanged(); _ = model.RunAsync(model.PersistAsync); };
        appearance.Children.Add(SettingRow(I18n.T("settings.playbackAndAppearance.ambientMotion"), I18n.T("desktop.settings.ambientMotionDesc"), effects));
        var motionArt = new ToggleSwitch { IsOn = model.Settings.MotionArt, OffContent = "", OnContent = "", MinWidth = 48 }; AutomationProperties.SetName(motionArt, I18n.T("settings.playbackAndAppearance.motionArtAria"));
        motionArt.Toggled += (_, _) => { model.Settings.MotionArt = motionArt.IsOn; model.NotifySettingsChanged(); _ = model.RunAsync(model.PersistAsync); };
        appearance.Children.Add(SettingRow(I18n.T("settings.playbackAndAppearance.motionArt"), I18n.T("desktop.settings.motionArtDesc"), motionArt));
        var bigPictureStyle = new ComboBox
        {
            ItemsSource = new[] { I18n.T("settings.playbackAndAppearance.bigPictureStyleClassic"), I18n.T("settings.playbackAndAppearance.bigPictureStyleScenes") },
            SelectedIndex = Array.IndexOf(Kinetic.Styles, model.Settings.BigPictureStyle)
        };
        if (Ui.IsClay) { bigPictureStyle.CornerRadius = new(14); ClayVisuals.StyleFocus(bigPictureStyle); }
        AutomationProperties.SetName(bigPictureStyle, I18n.T("settings.playbackAndAppearance.bigPictureStyle"));
        SelectionChangedEventHandler bigPictureStyleChanged = (_, _) =>
        {
            if (bigPictureStyle.SelectedIndex < 0) return;
            model.Settings.BigPictureStyle = Kinetic.Styles[bigPictureStyle.SelectedIndex];
            model.NotifySettingsChanged();
            _ = model.RunAsync(model.PersistAsync);
        };
        bigPictureStyle.SelectionChanged += bigPictureStyleChanged;
        Ui.OnRelease(bigPictureStyle, () => bigPictureStyle.SelectionChanged -= bigPictureStyleChanged);
        appearance.Children.Add(SettingRow(I18n.T("settings.playbackAndAppearance.bigPictureStyle"), I18n.T("settings.playbackAndAppearance.bigPictureStyleDesc"), bigPictureStyle));
        MixScene.Arrangement[] layouts = [MixScene.Arrangement.Pair, MixScene.Arrangement.Diagonal, MixScene.Arrangement.Stacked];
        var mixLayout = new ComboBox
        {
            ItemsSource = new[] { I18n.T("settings.playbackAndAppearance.mixLayoutPair"), I18n.T("settings.playbackAndAppearance.mixLayoutDiagonal"), I18n.T("settings.playbackAndAppearance.mixLayoutStacked") },
            SelectedIndex = Array.IndexOf(layouts, MixScene.ParseArrangement(model.Settings.MixLayout))
        };
        if (Ui.IsClay) { mixLayout.CornerRadius = new(14); ClayVisuals.StyleFocus(mixLayout); }
        AutomationProperties.SetName(mixLayout, I18n.T("settings.playbackAndAppearance.mixLayout"));
        AutomationProperties.SetHelpText(mixLayout, I18n.T("settings.playbackAndAppearance.mixLayoutDesc"));
        SelectionChangedEventHandler mixLayoutChanged = (_, _) =>
        {
            if (mixLayout.SelectedIndex < 0) return;
            model.Settings.MixLayout = MixScene.ArrangementKey(layouts[mixLayout.SelectedIndex]);
            model.NotifySettingsChanged();
            _ = model.RunAsync(model.PersistAsync);
        };
        mixLayout.SelectionChanged += mixLayoutChanged;
        Ui.OnRelease(mixLayout, () => mixLayout.SelectionChanged -= mixLayoutChanged);
        appearance.Children.Add(SettingRow(I18n.T("settings.playbackAndAppearance.mixLayout"), I18n.T("settings.playbackAndAppearance.mixLayoutDesc"), mixLayout));
        var motionUi = new ToggleSwitch { IsOn = model.Settings.MotionUi, OffContent = "", OnContent = "", MinWidth = 48 }; AutomationProperties.SetName(motionUi, I18n.T("settings.playbackAndAppearance.uiMotionAria"));
        motionUi.Toggled += (_, _) => { model.Settings.MotionUi = motionUi.IsOn; model.NotifySettingsChanged(); _ = model.RunAsync(model.PersistAsync); };
        appearance.Children.Add(SettingRow(I18n.T("settings.playbackAndAppearance.uiMotion"), I18n.T("settings.playbackAndAppearance.uiMotionDesc"), motionUi));
        var transparency = new ComboBox
        {
            ItemsSource = new[] { I18n.T("settings.playbackAndAppearance.transparencyDefault"), I18n.T("settings.playbackAndAppearance.transparencyOn"), I18n.T("settings.playbackAndAppearance.transparencyOff") },
            SelectedIndex = Array.IndexOf(TransparencyModes, model.Settings.Transparency)
        };
        if (Ui.IsClay) ClayVisuals.StyleInput(transparency);
        AutomationProperties.SetName(transparency, I18n.T("settings.playbackAndAppearance.transparency"));
        SelectionChangedEventHandler transparencyChanged = (_, _) =>
        {
            if (transparency.SelectedIndex < 0) return;
            model.Settings.Transparency = TransparencyModes[transparency.SelectedIndex];
            UpdatePlaybackTransparency();
            model.NotifySettingsChanged();
            _ = model.RunAsync(model.PersistAsync);
        };
        transparency.SelectionChanged += transparencyChanged;
        Ui.OnRelease(transparency, () => transparency.SelectionChanged -= transparencyChanged);
        appearance.Children.Add(SettingRow(I18n.T("settings.playbackAndAppearance.transparency"), I18n.T("settings.playbackAndAppearance.transparencyDesc"), transparency));
        var limit = new ToggleSwitch { IsOn = model.Settings.Force24, OffContent = "", OnContent = "", MinWidth = 48 }; AutomationProperties.SetName(limit, I18n.T("desktop.settings.limit24FpsAria"));
        limit.Toggled += (_, _) => { model.Settings.Force24 = limit.IsOn; model.NotifySettingsChanged(); _ = model.RunAsync(model.PersistAsync); };
        appearance.Children.Add(SettingRow(I18n.T("desktop.settings.limit24Fps"), I18n.T("desktop.settings.limit24FpsDesc"), limit));
        var compactLyrics = new ToggleSwitch { IsOn = model.Settings.CompactLyrics, OffContent = "", OnContent = "", MinWidth = 48 }; AutomationProperties.SetName(compactLyrics, I18n.T("desktop.settings.compactLyrics"));
        compactLyrics.Toggled += (_, _) => { model.Settings.CompactLyrics = compactLyrics.IsOn; model.NotifySettingsChanged(); _ = model.RunAsync(async () => { if (model.WantsLyrics && model.Lyrics == null) await model.LoadLyricsAsync(); else model.RefreshLyricsViews(); await model.PersistAsync(); }); };
        appearance.Children.Add(SettingRow(I18n.T("desktop.settings.compactLyrics"), I18n.T("desktop.settings.compactLyricsDesc"), compactLyrics));
        appearance.Children.Add(SettingRow(I18n.T("desktop.settings.miniPlayer"), I18n.T("desktop.settings.miniPlayerDesc"), Ui.Button(I18n.T("desktop.settings.openMini"), () => openPlayer("mini"))));
        appearance.Children.Add(SettingRow(I18n.T("desktop.settings.widget"), I18n.T("desktop.settings.widgetDesc"), Ui.Button(I18n.T("desktop.settings.openWidget"), () => openPlayer("widget"))));
    }

    private bool androidChoiceOpen;

    private void BuildAndroidSettings()
    {
        var pageLifetime = new CancellationTokenSource();
        var linkSection = SettingsSection();
        var linkError = new TextBlock
        {
            TextWrapping = TextWrapping.Wrap,
            FontSize = 12,
            Foreground = Ui.Brush(Ui.P.Danger),
            Visibility = Visibility.Collapsed,
            Margin = new(0, 8, 0, 0),
        };
        AutomationProperties.SetLiveSetting(linkError, AutomationLiveSetting.Polite);

        var devicesSection = SettingsSection(I18n.T("lanSync.devicesTitle"));
        var devicesHost = new StackPanel { Spacing = 0 };
        devicesHost.Children.Add(Ui.Muted(I18n.T("lanSync.noDevices"), 13));
        devicesSection.Children.Add(devicesHost);

        Ui.OnRelease(devicesHost, () =>
        {
            try { pageLifetime.Cancel(); } catch (ObjectDisposedException) { }
            pageLifetime.Dispose();
        });

        async Task LoadDevicesAsync(bool promptUnconfirmed)
        {
            if (pageLifetime.IsCancellationRequested) return;
            try
            {
                var devices = await model.ListSyncDevicesAsync();
                if (pageLifetime.IsCancellationRequested || released) return;
                RenderLinkedDevices(devicesHost, devices, () => LoadDevicesAsync(false));
                if (promptUnconfirmed)
                {
                    var pending = devices.FirstOrDefault(d => d.TelemetryConfirmedAt == 0);
                    if (pending != null)
                        await PromptTelemetryChoiceAsync(pending, () => LoadDevicesAsync(false));
                }
            }
            catch (Exception error)
            {
                if (!pageLifetime.IsCancellationRequested)
                    SessionLog.Write("lanSync.devices", "failed", error: error);
            }
        }

        var linkButton = Ui.PrimaryButton(I18n.T("desktop.settings.generateCode"), () => { });
        RoutedEventHandler linkClick = async (_, _) =>
        {
            linkButton.IsEnabled = false;
            linkError.Visibility = Visibility.Collapsed;
            try
            {
                await OpenPairingDialogAsync(pageLifetime.Token, () => LoadDevicesAsync(false));
            }
            catch (Exception error)
            {
                linkError.Text = FormatSyncError(error);
                linkError.Visibility = Visibility.Visible;
            }
            finally
            {
                linkButton.IsEnabled = true;
            }
        };
        linkButton.Click += linkClick;
        Ui.OnRelease(linkButton, () => linkButton.Click -= linkClick);

        linkSection.Children.Add(SettingRow(I18n.T("lanSync.linkPhone"), I18n.T("lanSync.sectionDesc"), linkButton));
        linkSection.Children.Add(linkError);

        _ = LoadDevicesAsync(promptUnconfirmed: true);
    }

    private static string FormatSyncError(Exception error)
    {
        if (error.Message.Contains("errors.syncLanUnavailable", StringComparison.Ordinal))
            return I18n.T("errors.syncLanUnavailable");
        return string.IsNullOrWhiteSpace(error.Message) ? I18n.T("errors.syncLanUnavailable") : error.Message;
    }

    private static string FormatSyncTimestamp(long unixMs)
    {
        var local = DateTimeOffset.FromUnixTimeMilliseconds(unixMs).ToLocalTime();
        return local.Date == DateTimeOffset.Now.Date
            ? local.ToString("t", CultureInfo.CurrentCulture)
            : local.ToString("g", CultureInfo.CurrentCulture);
    }

    private void RenderLinkedDevices(StackPanel host, SyncDeviceInfo[] devices, Func<Task> reload)
    {
        foreach (var child in host.Children) Ui.ReleaseTree(child);
        host.Children.Clear();

        if (devices.Length == 0)
        {
            var empty = Ui.Muted(I18n.T("lanSync.noDevices"), 13);
            empty.Padding = new(0, 8, 0, 8);
            host.Children.Add(empty);
            return;
        }

        for (int i = 0; i < devices.Length; i++)
        {
            if (i > 0) host.Children.Add(HubDivider());
            host.Children.Add(BuildDeviceCard(devices[i], reload));
        }
        Appearance.Apply(host);
    }

    private FrameworkElement BuildDeviceCard(SyncDeviceInfo device, Func<Task> reload)
    {
        string deviceName = string.IsNullOrWhiteSpace(device.Name) ? "Android" : device.Name;
        var card = new StackPanel { Spacing = 0, Padding = new(0, 12, 0, 12) };

        var headerGrid = new Grid { ColumnSpacing = 16, Padding = new(0, 4, 0, 10) };
        headerGrid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        headerGrid.ColumnDefinitions.Add(new() { Width = GridLength.Auto });

        var identity = new StackPanel { Spacing = 3, VerticalAlignment = VerticalAlignment.Center };
        var nameBlock = Ui.Text(deviceName, 15, true);
        AutomationProperties.SetHeadingLevel(nameBlock, AutomationHeadingLevel.Level2);
        identity.Children.Add(nameBlock);
        string seenText = device.LastSeen > 0
            ? I18n.T("lanSync.lastSeen", ("time", FormatSyncTimestamp(device.LastSeen)))
            : I18n.T("lanSync.neverSeen");
        identity.Children.Add(Ui.Muted(seenText, 12));
        headerGrid.Children.Add(identity);

        var revokeBtn = Ui.Button(I18n.T("lanSync.revoke"), () => { }, $"{I18n.T("lanSync.revoke")}: {deviceName}");
        revokeBtn.MinHeight = 44;
        RoutedEventHandler revokeClick = async (_, _) =>
        {
            revokeBtn.IsEnabled = false;
            try
            {
                await model.RevokeSyncDeviceAsync(device.Id);
                revokeBtn.Content = I18n.T("lanSync.revoked");
                await reload();
            }
            catch (Exception error)
            {
                SessionLog.Write("lanSync.revoke", "failed", error: error);
                revokeBtn.IsEnabled = true;
            }
        };
        revokeBtn.Click += revokeClick;
        Ui.OnRelease(revokeBtn, () => revokeBtn.Click -= revokeClick);

        FrameworkElement revokeSlot = Ui.IsClay ? ClayVisuals.WrapControl(revokeBtn) : revokeBtn;
        revokeSlot.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(revokeSlot, 1);
        headerGrid.Children.Add(revokeSlot);
        card.Children.Add(headerGrid);

        bool syncingPrefs = false;
        var libraryToggle = new ToggleSwitch
        {
            IsOn = device.SyncLibrary,
            OffContent = "",
            OnContent = "",
            MinWidth = 48,
        };
        AutomationProperties.SetName(libraryToggle, $"{I18n.T("lanSync.syncLibrary")}, {deviceName}");
        RoutedEventHandler libraryToggled = async (_, _) =>
        {
            if (syncingPrefs) return;
            bool nextValue = libraryToggle.IsOn;
            libraryToggle.IsEnabled = false;
            try
            {
                await model.UpdateSyncDeviceAsync(device.Id, syncLibrary: nextValue);
            }
            catch (Exception error)
            {
                SessionLog.Write("lanSync.updateLibrary", "failed", error: error);
                syncingPrefs = true;
                libraryToggle.IsOn = !nextValue;
                syncingPrefs = false;
            }
            finally
            {
                libraryToggle.IsEnabled = true;
            }
        };
        libraryToggle.Toggled += libraryToggled;
        Ui.OnRelease(libraryToggle, () => libraryToggle.Toggled -= libraryToggled);
        card.Children.Add(SettingRow(I18n.T("lanSync.syncLibrary"), I18n.T("lanSync.syncLibraryDesc"), libraryToggle));

        var telemetryToggle = new ToggleSwitch
        {
            IsOn = device.SyncTelemetry,
            OnContent = I18n.T("lanSync.syncTelemetryJoint"),
            OffContent = I18n.T("lanSync.syncTelemetrySeparate"),
            MinWidth = 48,
        };
        AutomationProperties.SetName(telemetryToggle, $"{I18n.T("lanSync.syncTelemetry")}, {deviceName}");
        RoutedEventHandler telemetryToggled = async (_, _) =>
        {
            if (syncingPrefs) return;
            bool nextValue = telemetryToggle.IsOn;
            telemetryToggle.IsEnabled = false;
            try
            {
                await model.UpdateSyncDeviceAsync(device.Id, syncTelemetry: nextValue);
            }
            catch (Exception error)
            {
                SessionLog.Write("lanSync.updateTelemetry", "failed", error: error);
                syncingPrefs = true;
                telemetryToggle.IsOn = !nextValue;
                syncingPrefs = false;
            }
            finally
            {
                telemetryToggle.IsEnabled = true;
            }
        };
        telemetryToggle.Toggled += telemetryToggled;
        Ui.OnRelease(telemetryToggle, () => telemetryToggle.Toggled -= telemetryToggled);
        card.Children.Add(SettingRow(I18n.T("lanSync.syncTelemetry"), I18n.T("lanSync.syncTelemetryDesc"), telemetryToggle));

        return card;
    }

    private async Task OpenPairingDialogAsync(CancellationToken pageToken, Func<Task> reloadDevices)
    {
        var knownDevices = await model.ListSyncDevicesAsync();
        var knownIds = knownDevices.Select(d => d.Id).ToHashSet(StringComparer.Ordinal);
        var pairing = await model.CreatePairingAsync();

        var hintText = Ui.Muted(I18n.T("lanSync.qrHint"), 13);
        hintText.LineHeight = 20;
        hintText.MaxWidth = 420;

        var qrFrame = new Border
        {
            HorizontalAlignment = HorizontalAlignment.Center,
            Background = new SolidColorBrush(global::Windows.UI.Color.FromArgb(255, 255, 255, 255)),
            BorderBrush = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x18)),
            BorderThickness = new(1),
            CornerRadius = new(Ui.IsMinimal ? 0 : 12),
            Padding = new(0),
        };

        var codeTitle = Ui.Muted(I18n.T("lanSync.codeLabel"), 12);
        codeTitle.HorizontalAlignment = HorizontalAlignment.Center;

        var codeBlock = new TextBlock
        {
            FontSize = 28,
            FontWeight = FontWeights.Bold,
            CharacterSpacing = 80,
            IsTextSelectionEnabled = true,
            HorizontalAlignment = HorizontalAlignment.Center,
            Foreground = Ui.Brush(Ui.P.Text),
        };

        var expiresBlock = Ui.Muted("", 12);
        expiresBlock.HorizontalAlignment = HorizontalAlignment.Center;

        var manualBlock = Ui.Muted("", 12);
        manualBlock.IsTextSelectionEnabled = true;
        manualBlock.HorizontalAlignment = HorizontalAlignment.Center;

        var dialogError = new TextBlock
        {
            TextWrapping = TextWrapping.Wrap,
            FontSize = 12,
            Foreground = Ui.Brush(Ui.P.Danger),
            Visibility = Visibility.Collapsed,
            HorizontalAlignment = HorizontalAlignment.Center,
        };
        AutomationProperties.SetLiveSetting(dialogError, AutomationLiveSetting.Polite);

        void ApplyPairing(PairingInfo info)
        {
            string formattedCode = LanSync.FormatCode(info.Code) ?? info.Code;
            qrFrame.Child = BuildQrVisual(info.Qr, $"{I18n.T("lanSync.qrTitle")}. {I18n.T("lanSync.codeLabel")}: {formattedCode}");
            codeBlock.Text = formattedCode;
            AutomationProperties.SetName(codeBlock, $"{I18n.T("lanSync.codeLabel")}: {formattedCode}");
            expiresBlock.Text = I18n.T("lanSync.expiresAt", ("time", FormatSyncTimestamp(info.ExpiresAt)));

            string firstIp = info.Lan.Ips.FirstOrDefault() ?? "127.0.0.1";
            string address = $"{firstIp}:{info.Lan.Port}";
            manualBlock.Text = I18n.T("lanSync.manualAddress", ("address", address));
            manualBlock.Visibility = info.Lan.Ips.Length > 0 && info.Lan.Port > 0 ? Visibility.Visible : Visibility.Collapsed;
            dialogError.Visibility = Visibility.Collapsed;
        }

        ApplyPairing(pairing);

        var regenerateButton = Ui.Button(I18n.T("lanSync.newCode"), () => { });
        regenerateButton.HorizontalAlignment = HorizontalAlignment.Center;
        RoutedEventHandler regenerateClick = async (_, _) =>
        {
            regenerateButton.IsEnabled = false;
            dialogError.Visibility = Visibility.Collapsed;
            try
            {
                var next = await model.CreatePairingAsync();
                ApplyPairing(next);
            }
            catch (Exception error)
            {
                dialogError.Text = FormatSyncError(error);
                dialogError.Visibility = Visibility.Visible;
            }
            finally
            {
                regenerateButton.IsEnabled = true;
            }
        };
        regenerateButton.Click += regenerateClick;
        Ui.OnRelease(regenerateButton, () => regenerateButton.Click -= regenerateClick);

        var body = new StackPanel { Spacing = 14 };
        body.Children.Add(hintText);
        body.Children.Add(qrFrame);
        body.Children.Add(new StackPanel { Spacing = 4, Children = { codeTitle, codeBlock } });
        body.Children.Add(new StackPanel { Spacing = 4, Children = { expiresBlock, manualBlock } });
        body.Children.Add(dialogError);
        body.Children.Add(Ui.IsClay ? ClayVisuals.WrapControl(regenerateButton) : regenerateButton);
        Appearance.Apply(body);

        var dialog = new ContentDialog
        {
            Title = I18n.T("lanSync.qrTitle"),
            Content = body,
            CloseButtonText = I18n.T("common.close"),
            XamlRoot = root.XamlRoot,
            RequestedTheme = ThemeStartup.ElementTheme,
        };
        ClayVisuals.StyleDialog(dialog);

        using var dialogCts = CancellationTokenSource.CreateLinkedTokenSource(pageToken);
        SyncDeviceInfo? newlyLinkedUnconfirmed = null;

        async Task PollDevicesAsync()
        {
            using var timer = new PeriodicTimer(TimeSpan.FromSeconds(2));
            try
            {
                while (await timer.WaitForNextTickAsync(dialogCts.Token))
                {
                    var current = await model.ListSyncDevicesAsync();
                    if (dialogCts.IsCancellationRequested) break;
                    var candidate = current.FirstOrDefault(d => !knownIds.Contains(d.Id) && d.TelemetryConfirmedAt == 0);
                    if (candidate != null)
                    {
                        newlyLinkedUnconfirmed = candidate;
                        try { dialog.Hide(); } catch { }
                        break;
                    }
                }
            }
            catch (OperationCanceledException) { }
            catch (Exception error)
            {
                SessionLog.Write("lanSync.poll", "failed", error: error);
            }
        }

        var pollTask = PollDevicesAsync();
        try
        {
            await dialog.ShowAsync();
        }
        finally
        {
            dialogCts.Cancel();
            try { await pollTask; } catch { }
            Ui.ReleaseTree(body, permanent: true);
        }

        await reloadDevices();
        if (newlyLinkedUnconfirmed != null && !pageToken.IsCancellationRequested)
            await PromptTelemetryChoiceAsync(newlyLinkedUnconfirmed, reloadDevices);
    }

    private static FrameworkElement BuildQrVisual(QrMatrix qr, string accessibleName)
    {
        const int quietZone = 4;
        int size = Math.Max(1, qr.Size);
        int totalUnits = size + quietZone * 2;
        var canvas = new Canvas { Width = totalUnits, Height = totalUnits };
        var darkBrush = new SolidColorBrush(global::Windows.UI.Color.FromArgb(255, 17, 17, 19));

        string modules = qr.Modules ?? "";
        for (int row = 0; row < size; row++)
        {
            int col = 0;
            while (col < size)
            {
                int idx = row * size + col;
                bool dark = idx < modules.Length && modules[idx] == '1';
                if (!dark) { col++; continue; }

                int runEnd = col + 1;
                while (runEnd < size)
                {
                    int nextIdx = row * size + runEnd;
                    if (nextIdx >= modules.Length || modules[nextIdx] != '1') break;
                    runEnd++;
                }

                var rect = new Rectangle
                {
                    Width = runEnd - col,
                    Height = 1,
                    Fill = darkBrush,
                };
                Canvas.SetLeft(rect, col + quietZone);
                Canvas.SetTop(rect, row + quietZone);
                canvas.Children.Add(rect);
                col = runEnd;
            }
        }

        var viewbox = new Viewbox
        {
            Width = 248,
            Height = 248,
            Stretch = Stretch.Uniform,
            Child = canvas,
        };
        AutomationProperties.SetName(viewbox, accessibleName);
        AutomationProperties.SetAccessibilityView(viewbox, AccessibilityView.Content);
        return viewbox;
    }

    private async Task PromptTelemetryChoiceAsync(SyncDeviceInfo device, Func<Task> reloadDevices)
    {
        if (androidChoiceOpen || released || root.XamlRoot == null) return;
        androidChoiceOpen = true;
        try
        {
            string deviceName = string.IsNullOrWhiteSpace(device.Name) ? "Android" : device.Name;
            var intro = Ui.Muted(I18n.T("lanSync.choiceBody", ("device", deviceName)), 13);
            intro.LineHeight = 20;
            intro.MaxWidth = 420;

            var choiceError = new TextBlock
            {
                TextWrapping = TextWrapping.Wrap,
                FontSize = 12,
                Foreground = Ui.Brush(Ui.P.Danger),
                Visibility = Visibility.Collapsed,
            };
            AutomationProperties.SetLiveSetting(choiceError, AutomationLiveSetting.Polite);

            ContentDialog? dialog = null;
            Button? jointButton = null;
            Button? separateButton = null;

            Button BuildChoiceOption(string titleText, string descText, bool joint)
            {
                var optionContent = new StackPanel { Spacing = 4, HorizontalAlignment = HorizontalAlignment.Stretch };
                optionContent.Children.Add(Ui.Text(titleText, 14, true));
                var desc = Ui.Muted(descText, 12);
                desc.LineHeight = 19;
                optionContent.Children.Add(desc);

                var btn = Ui.Button(titleText, () => { }, $"{titleText}. {descText}");
                btn.Content = optionContent;
                btn.HorizontalAlignment = HorizontalAlignment.Stretch;
                btn.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                btn.CornerRadius = new(Ui.IsMinimal ? MinimalVisuals.ControlRadius : 14);
                btn.Padding = new(16, 12, 16, 12);
                btn.MinHeight = 64;

                RoutedEventHandler clicked = async (_, _) =>
                {
                    if (jointButton != null) jointButton.IsEnabled = false;
                    if (separateButton != null) separateButton.IsEnabled = false;
                    choiceError.Visibility = Visibility.Collapsed;
                    try
                    {
                        await model.UpdateSyncDeviceAsync(device.Id, syncTelemetry: joint);
                        dialog?.Hide();
                        await reloadDevices();
                    }
                    catch (Exception error)
                    {
                        choiceError.Text = FormatSyncError(error);
                        choiceError.Visibility = Visibility.Visible;
                        if (jointButton != null) jointButton.IsEnabled = true;
                        if (separateButton != null) separateButton.IsEnabled = true;
                    }
                };
                btn.Click += clicked;
                Ui.OnRelease(btn, () => btn.Click -= clicked);
                return btn;
            }

            jointButton = BuildChoiceOption(I18n.T("lanSync.choiceJoint"), I18n.T("lanSync.choiceJointDesc"), true);
            separateButton = BuildChoiceOption(I18n.T("lanSync.choiceSeparate"), I18n.T("lanSync.choiceSeparateDesc"), false);

            var content = new StackPanel { Spacing = 12 };
            content.Children.Add(intro);
            content.Children.Add(Ui.IsClay ? ClayVisuals.WrapControl(jointButton) : jointButton);
            content.Children.Add(Ui.IsClay ? ClayVisuals.WrapControl(separateButton) : separateButton);
            content.Children.Add(choiceError);
            Appearance.Apply(content);

            dialog = new ContentDialog
            {
                Title = I18n.T("lanSync.choiceTitle"),
                Content = content,
                CloseButtonText = I18n.T("common.close"),
                XamlRoot = root.XamlRoot,
                RequestedTheme = ThemeStartup.ElementTheme,
            };
            ClayVisuals.StyleDialog(dialog);

            try
            {
                await dialog.ShowAsync();
            }
            finally
            {
                Ui.ReleaseTree(content, permanent: true);
            }
        }
        finally
        {
            androidChoiceOpen = false;
        }
    }

    private void BuildSystemSettings()
    {
        var diagnostics = SettingsSection();
        var discordToggle = new ToggleSwitch { IsOn = model.Settings.DiscordPresenceEnabled, OffContent = "", OnContent = "", MinWidth = 48 };
        AutomationProperties.SetName(discordToggle, I18n.T("desktop.settings.discord"));
        discordToggle.Toggled += (_, _) => _ = model.RunAsync(() => model.SetDiscordPresenceAsync(discordToggle.IsOn));
        diagnostics.Children.Add(SettingRow(I18n.T("desktop.settings.discord"), I18n.T("desktop.settings.discordDesc"), discordToggle));
        var discordStatus = Ui.Muted(model.DiscordStatus, 12);
        diagnostics.Children.Add(discordStatus);
        System.ComponentModel.PropertyChangedEventHandler discordChanged = (_, args) => { if (args.PropertyName == nameof(model.DiscordStatus)) discordStatus.Text = model.DiscordStatus; };
        model.PropertyChanged += discordChanged;
        Ui.OnRelease(discordStatus, () => model.PropertyChanged -= discordChanged);
        LaunchAtLoginSetting(diagnostics);
        diagnostics.Children.Add(SettingRow(I18n.T("desktop.settings.libraryConnection"), I18n.T("desktop.settings.libraryConnectionDesc"), Ui.AsyncButton(I18n.T("desktop.settings.reconnect"), model, model.RetryBackendAsync)));
        diagnostics.Children.Add(SettingRow(I18n.T("desktop.settings.diagnostics"), I18n.T("desktop.settings.diagnosticsDesc"), Ui.AsyncButton(I18n.T("settings.diagnostics.export"), model, ExportNativeDiagnosticsAsync)));
        var trayHint = Ui.Muted(I18n.T("desktop.settings.trayHint"), 12);
        trayHint.Margin = new(0, 10, 0, 4);
        diagnostics.Children.Add(trayHint);
        foreach (string diagnostic in model.RenderDiagnostics()) diagnostics.Children.Add(Ui.Muted(diagnostic, 11));
    }
    private void LaunchAtLoginSetting(StackPanel section)
    {
        string launchLabel = I18n.T("desktop.settings.launchAtLogin");
        var toggle = new ToggleSwitch { OffContent = "", OnContent = "", MinWidth = 48 };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(toggle, launchLabel);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(toggle, "launch-at-login");
        var status = Ui.Muted("", 12);
        section.Children.Add(SettingRow(launchLabel, I18n.T("desktop.settings.launchAtLoginDesc"), toggle));
        section.Children.Add(status);
        if (!Openfy.Windows.Services.StartupEntry.Available) { toggle.IsEnabled = false; status.Text = I18n.T("desktop.settings.launchAtLoginInstalledOnly"); return; }
        var entry = Openfy.Windows.Services.StartupEntry.Create();
        bool updating = false;
        void Show()
        {
            updating = true;
            try {
                var state = entry.State;
                toggle.IsOn = state == Openfy.Core.LaunchAtLoginState.On;
                status.Text = state == Openfy.Core.LaunchAtLoginState.DisabledBySystem ? I18n.T("desktop.settings.launchAtLoginDisabledBySystem") : "";
                status.Visibility = status.Text.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
            }
            catch (Exception error) { Openfy.Core.SessionLog.Write("startup.entry", "failed", error: error); toggle.IsEnabled = false; status.Text = I18n.T("desktop.settings.launchAtLoginError"); status.Visibility = Visibility.Visible; }
            finally { updating = false; }
        }
        RoutedEventHandler toggled = (_, _) => {
            if (updating) return;
            try { entry.Set(toggle.IsOn); Openfy.Core.SessionLog.Write("startup.entry", toggle.IsOn ? "enabled" : "disabled"); }
            catch (Exception error) { Openfy.Core.SessionLog.Write("startup.entry", "failed", error: error); }
            Show();
        };
        // Task Manager or Windows Settings may change it while Ajustes stays open: re-read on return.
        global::Windows.Foundation.TypedEventHandler<object, WindowActivatedEventArgs> activated = (_, args) => { if (args.WindowActivationState != WindowActivationState.Deactivated) Show(); };
        toggle.Toggled += toggled; Activated += activated;
        Ui.OnRelease(toggle, () => { toggle.Toggled -= toggled; Activated -= activated; });
        Show();
    }
    private StackPanel SettingsSection(string? title = null)
    {
        var panel = new StackPanel { Spacing = 0, Margin = new(0, 12, 0, 28) };
        if (!string.IsNullOrEmpty(title))
        {
            var heading = Ui.Heading(title, 19);
            heading.Margin = new(0, 0, 0, 12);
            panel.Children.Add(heading);
        }
        if (Ui.IsClay)
        {
            var shell = new Border
            {
                Child = panel, Padding = new(18, 4, 18, 0), Margin = new(0, 0, 0, 14),
                CornerRadius = new(ClayVisuals.ContainerRadius), Background = ClayVisuals.MoldedFill(Ui.P.Surface)
            };
            panel.Margin = new(0, 12, 0, 6);
            catalog.Children.Add(ClayVisuals.WrapCardWithShadow(shell, isChrome: true, blurRadius: 24, offsetY: 10));
        }
        else catalog.Children.Add(panel);
        return panel;
    }
    private static FrameworkElement SettingRow(string title, string description, FrameworkElement action)
    {
        var row = new Grid { Padding = new(0, 17, 0, 17), ColumnSpacing = 26, RowSpacing = 14, BorderBrush = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x0D)), BorderThickness = new(0, 0, 0, 1) };
        row.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) }); row.ColumnDefinitions.Add(new() { Width = GridLength.Auto }); row.RowDefinitions.Add(new() { Height = GridLength.Auto }); row.RowDefinitions.Add(new() { Height = GridLength.Auto });
        var text = new StackPanel { Spacing = 6, VerticalAlignment = VerticalAlignment.Center }; text.Children.Add(Ui.Text(title, 13, true)); var detail = Ui.Muted(description, 12); detail.LineHeight = 21; detail.MaxWidth = 450; detail.HorizontalAlignment = HorizontalAlignment.Left; text.Children.Add(detail); row.Children.Add(text);
        if (Ui.IsClay && action is Button button) action = ClayVisuals.WrapControl(button);
        action.VerticalAlignment = VerticalAlignment.Center; action.HorizontalAlignment = HorizontalAlignment.Right; Grid.SetColumn(action, 1); row.Children.Add(action);
        SizeChangedEventHandler resize = (_, args) => { bool narrow = args.NewSize.Width < 530; Grid.SetColumn(action, narrow ? 0 : 1); Grid.SetRow(action, narrow ? 1 : 0); Grid.SetColumnSpan(text, narrow ? 2 : 1); action.HorizontalAlignment = narrow ? HorizontalAlignment.Left : HorizontalAlignment.Right; }; row.SizeChanged += resize; Ui.OnRelease(row, () => row.SizeChanged -= resize); return row;
    }
    private async Task ImportWebSessionAsync()
    {
        var picker = new FileOpenPicker(); picker.FileTypeFilter.Add(".json"); WinRT.Interop.InitializeWithWindow.Initialize(picker, WindowsIntegration.Handle(this)); var file = await picker.PickSingleFileAsync(); if (file != null) await model.ImportSessionAsync(file.Path);
    }
    private async Task ExportNativeDiagnosticsAsync()
    {
        var picker = new FileSavePicker { SuggestedFileName = "openfy-diagnostico" }; picker.FileTypeChoices.Add("JSON", new[] { ".json" }); WinRT.Interop.InitializeWithWindow.Initialize(picker, WindowsIntegration.Handle(this)); var file = await picker.PickSaveFileAsync(); if (file != null) await model.ExportDiagnosticsAsync(file.Path);
    }
}
