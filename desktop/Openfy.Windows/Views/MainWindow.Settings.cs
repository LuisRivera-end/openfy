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
        var back = Ui.IconButton("back", I18n.T("common.backTo", ("label", I18n.T("settings.title"))), () =>
        {
            pendingNavNudge = -20f;
            pendingNavNudgeTime = Environment.TickCount64;
            NavigateLocal("settings");
        }, size: 40);
        if (!Ui.IsMinimal)
        {
            back.Background = Ui.Brush(Ui.IsClay ? Ui.P.Surface : ThemePalette.WithAlpha(Ui.P.Overlay, 0x0B));
            back.BorderBrush = Ui.Brush(Ui.IsClay ? Ui.P.GlassBorder : ThemePalette.WithAlpha(Ui.P.Overlay, 0x14));
            back.BorderThickness = new(1);
            back.Foreground = Ui.Brush(Ui.P.Text);
            Ui.Tint((FrameworkElement)back.Content, back.Foreground);
            if (Ui.IsClay) ClayVisuals.StyleButton(back, radius: 20);
        }
        else
        {
            MinimalVisuals.Outline(back);
            back.Foreground = Ui.Brush(Ui.P.Text);
            Ui.Tint((FrameworkElement)back.Content, back.Foreground);
        }
        ToolTipService.SetToolTip(back, I18n.T("common.back"));

        var pageTitle = Ui.IsMinimal ? Ui.Text(title, MinimalVisuals.PageTitle, true) : Ui.Heading(title, 30);
        pageTitle.CharacterSpacing = -30;
        if (!Ui.IsMinimal) pageTitle.FontWeight = FontWeights.Bold;
        pageTitle.VerticalAlignment = VerticalAlignment.Center;
        AutomationProperties.SetHeadingLevel(pageTitle, AutomationHeadingLevel.Level1);

        var titleRow = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 12,
            VerticalAlignment = VerticalAlignment.Center,
        };
        titleRow.Children.Add(Ui.IsClay ? ClayVisuals.WrapControl(back) : back);
        titleRow.Children.Add(pageTitle);

        var header = new StackPanel { Spacing = 8, Margin = new(0, 0, 0, 18) };
        header.Children.Add(titleRow);
        if (!string.IsNullOrWhiteSpace(description))
        {
            var subtitle = Ui.Muted(description, 13);
            subtitle.LineHeight = 20;
            header.Children.Add(subtitle);
        }
        if (Ui.IsMinimal)
        {
            var divider = new Border { Background = Ui.Brush(Ui.P.Line), Margin = new(0, 4, 0, 0) };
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
        versionLabel.Margin = new(0, -14, 0, 16);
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
        var updateActions = Ui.Wrap(ClayVisuals.WrapControl(notesBtn), ClayVisuals.WrapControl(checkBtn));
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
            "sliders",
            I18n.T("settings.equalizer.title"),
            I18n.T("settings.equalizer.description"),
            eqSummary,
            eqAccent,
            () => OpenSection("equalizer"));

        var (transitionsRow, updateTransitionsSummary) = SettingsCategoryRow(
            "waveform",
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
            SettingsCategoryRow("palette", I18n.T("settings.personalization.title"), I18n.T("settings.hub.personalizationDesc"), PersonalizationHubSummary(), false, () => OpenSection("personalization")).Row,
            SettingsCategoryRow("music", I18n.T("settings.library.title"), I18n.T("settings.hub.desktopLibraryDesc"), librarySummary, pending > 0, () => OpenSection("library")).Row,
            SettingsCategoryRow("fileMusic", I18n.T("spotifyImport.title"), I18n.T("spotifyImport.entry.desc"), null, false, () => OpenSection("spotify-import")).Row,
            SettingsCategoryRow("monitorPlay", I18n.T("settings.playbackAndAppearance.title"), I18n.T("settings.hub.desktopPlaybackDesc"), null, false, () => OpenSection("playback")).Row,
            eqRow,
            transitionsRow,
            SettingsCategoryRow("keyboard", I18n.T("shortcuts.title"), I18n.T("settings.hub.shortcutsDesc"), null, false, () => OpenSection("shortcuts")).Row,
            SettingsCategoryRow("refresh", I18n.T("desktop.settings.androidSection"), I18n.T("settings.hub.androidDesc"), null, false, () => OpenSection("android")).Row,
            SettingsCategoryRow("hardDrive", I18n.T("settings.hub.systemTitle"), I18n.T("settings.hub.systemDesc"), null, false, () => OpenSection("system")).Row,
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
                Margin = new(0, 0, 0, 16),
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
                Margin = new(0, 0, 0, 16),
                CornerRadius = new(MinimalVisuals.PanelRadius),
                BorderBrush = Ui.Brush(Ui.P.Line),
            };
            MinimalVisuals.Hairline(shell, px => shell.BorderThickness = new(px));
            catalog.Children.Add(shell);
        }
        else
        {
            var shell = new Border
            {
                Child = menuStack,
                Padding = new(8, 6, 8, 6),
                Margin = new(0, 0, 0, 16),
                CornerRadius = new(16),
                Background = Ui.IsGlass ? Ui.Glass(Ui.P.GlassSolid, .8) : Ui.Brush(Ui.P.Surface),
                BorderBrush = Ui.Brush(Ui.IsGlass ? Ui.P.GlassBorder : Ui.P.Line),
                BorderThickness = new(1),
            };
            catalog.Children.Add(shell);
        }

        var report = SettingsSection();
        var mailIcon = Ui.Icon("mail", 20);
        Ui.Tint(mailIcon, Ui.Brush(Ui.P.Accent));
        mailIcon.VerticalAlignment = VerticalAlignment.Center;

        var bugCopy = new StackPanel { Spacing = 3, VerticalAlignment = VerticalAlignment.Center };
        bugCopy.Children.Add(Ui.Text(I18n.T("settings.bugReport.title"), 14, true));
        var bugDesc = Ui.Muted(I18n.T("settings.bugReport.description"), 12);
        bugDesc.LineHeight = 19;
        bugCopy.Children.Add(bugDesc);
        var email = Ui.Muted(BugReport.Address, 12);
        email.IsTextSelectionEnabled = true;
        bugCopy.Children.Add(email);
        Grid.SetColumn(bugCopy, 1);

        var openMail = Ui.AsyncButton(I18n.T("settings.bugReport.open"), model, async () =>
        {
            var draft = BugReport.Mailto(version, I18n.T("settings.bugReport.title"), I18n.T("settings.bugReport.questions"));
            if (!await global::Windows.System.Launcher.LaunchUriAsync(draft))
                throw new InvalidOperationException(I18n.T("settings.bugReport.openFailed"));
        });
        var openMailIcon = Ui.Icon("mail", 16);
        Ui.Tint(openMailIcon, openMail.Foreground);
        var openMailCopy = Ui.Row(openMailIcon, Ui.Text(I18n.T("settings.bugReport.open"), 13, true));
        openMailCopy.Spacing = 8;
        if (openMailCopy.Children[1] is TextBlock mailBtnLabel) mailBtnLabel.Foreground = openMail.Foreground;
        openMail.Content = openMailCopy;
        FrameworkElement mailAction = Ui.IsClay ? ClayVisuals.WrapControl(openMail) : openMail;
        mailAction.VerticalAlignment = VerticalAlignment.Center;
        mailAction.HorizontalAlignment = HorizontalAlignment.Right;
        Grid.SetColumn(mailAction, 2);

        var bugGrid = new Grid { ColumnSpacing = 14, RowSpacing = 12, Padding = new(0, 2, 0, 2) };
        bugGrid.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        bugGrid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        bugGrid.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        bugGrid.RowDefinitions.Add(new() { Height = GridLength.Auto });
        bugGrid.RowDefinitions.Add(new() { Height = GridLength.Auto });
        bugGrid.Children.Add(mailIcon);
        bugGrid.Children.Add(bugCopy);
        bugGrid.Children.Add(mailAction);
        SizeChangedEventHandler bugResize = (_, args) =>
        {
            bool narrow = args.NewSize.Width < 520;
            Grid.SetColumn(mailAction, narrow ? 1 : 2);
            Grid.SetRow(mailAction, narrow ? 1 : 0);
            Grid.SetColumnSpan(bugCopy, narrow ? 2 : 1);
            mailAction.HorizontalAlignment = narrow ? HorizontalAlignment.Left : HorizontalAlignment.Right;
        };
        bugGrid.SizeChanged += bugResize;
        Ui.OnRelease(bugGrid, () => bugGrid.SizeChanged -= bugResize);
        report.Children.Add(bugGrid);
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

    private static FrameworkElement SectionDivider()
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
            Background = Ui.Brush(Ui.IsClay ? Ui.P.Line : ThemePalette.WithAlpha(Ui.P.Overlay, 0x0D)),
        };
    }

    private static void AddSettingRow(StackPanel section, FrameworkElement row)
    {
        if (section.Children.Count > 0 && section.Children[^1] is not TextBlock { Tag: "section-heading" })
            section.Children.Add(SectionDivider());
        section.Children.Add(row);
    }

    private (Button Row, Action<string?, bool> UpdateSummary) SettingsCategoryRow(
        string iconName,
        string title,
        string subtitle,
        string? summary,
        bool summaryAccent,
        Action onClick)
    {
        var leadingIcon = Ui.Icon(iconName, 20);
        Ui.Tint(leadingIcon, Ui.Brush(Ui.P.Accent));
        leadingIcon.VerticalAlignment = VerticalAlignment.Center;

        var copy = new StackPanel { Spacing = 3, VerticalAlignment = VerticalAlignment.Center };
        copy.Children.Add(Ui.Text(title, 14, true));
        var subtitleBlock = Ui.Muted(subtitle, 12);
        subtitleBlock.MaxLines = 2;
        subtitleBlock.TextTrimming = TextTrimming.CharacterEllipsis;
        copy.Children.Add(subtitleBlock);
        Grid.SetColumn(copy, 1);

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
        Grid.SetColumn(trailing, 2);

        var grid = new Grid { ColumnSpacing = 14 };
        grid.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        grid.Children.Add(leadingIcon);
        grid.Children.Add(copy);
        grid.Children.Add(trailing);

        var row = new Button
        {
            Content = grid,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            MinHeight = 60,
            Padding = Ui.IsMinimal ? new Thickness(14, 14, 14, 14) : new Thickness(14, 12, 14, 12),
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
            summaryBlock.FontWeight = nextAccent ? FontWeights.SemiBold : FontWeights.Normal;
            summaryBlock.Foreground = Ui.Brush(nextAccent ? Ui.P.Accent : Ui.P.TextMuted);
            AutomationProperties.SetName(row, visible ? $"{title}, {nextSummary}. {subtitle}" : $"{title}. {subtitle}");
        }
        UpdateSummary(summary, summaryAccent);

        RoutedEventHandler clicked = (_, _) => onClick();
        row.Click += clicked;
        Ui.OnRelease(row, () => row.Click -= clicked);
        return (row, UpdateSummary);
    }

    private (FrameworkElement Row, Action<T> UpdateSelected) SettingsChoiceRow<T>(
        string title,
        string? description,
        IReadOnlyList<(T Value, string Label, string Key)> options,
        T initialValue,
        Action<T> onSelect,
        string? automationPrefix = null)
    {
        var block = new StackPanel { Spacing = 10, Padding = new(0, 14, 0, 14) };
        var copy = new StackPanel { Spacing = 4 };
        copy.Children.Add(Ui.Text(title, 14, true));
        if (!string.IsNullOrWhiteSpace(description))
        {
            var detail = Ui.Muted(description, 12);
            detail.LineHeight = 20;
            detail.MaxWidth = 520;
            detail.HorizontalAlignment = HorizontalAlignment.Left;
            copy.Children.Add(detail);
        }
        block.Children.Add(copy);

        var wrap = Ui.Wrap();
        FrameworkElement chipsHost = Ui.IsClay
            ? new ClayVisuals.ClayChoiceGroup { Children = { wrap } }
            : wrap;
        AutomationProperties.SetName(chipsHost, title);
        if (!string.IsNullOrWhiteSpace(description))
            AutomationProperties.SetHelpText(chipsHost, description);
        if (!string.IsNullOrWhiteSpace(automationPrefix))
            AutomationProperties.SetAutomationId(chipsHost, automationPrefix);

        var entries = new List<(T Value, string Label, Button Button, FrameworkElement CheckIcon, TextBlock LabelBlock)>(options.Count);

        void PaintChips(T active)
        {
            foreach (var entry in entries)
            {
                bool selected = EqualityComparer<T>.Default.Equals(entry.Value, active);
                entry.CheckIcon.Visibility = selected ? Visibility.Visible : Visibility.Collapsed;
                if (Ui.IsClay)
                {
                    ClayVisuals.StyleChoice(entry.Button, selected);
                    entry.LabelBlock.Foreground = entry.Button.Foreground;
                    Ui.Tint(entry.CheckIcon, entry.Button.Foreground);
                }
                else if (Ui.IsMinimal)
                {
                    MinimalVisuals.Chip(entry.Button, selected);
                    entry.LabelBlock.Foreground = entry.Button.Foreground;
                    Ui.Tint(entry.CheckIcon, entry.Button.Foreground);
                }
                else
                {
                    var bg = selected ? Ui.P.ChipSelected : Ui.P.Raised;
                    var fg = selected ? Ui.P.OnChipSelected : Ui.P.Text;
                    var border = selected ? Ui.P.ChipSelected : Ui.P.Line;
                    var hoverBg = selected ? Ui.P.ChipSelected : Ui.P.RaisedAlt;
                    entry.Button.Background = Ui.Brush(bg);
                    entry.Button.Foreground = Ui.Brush(fg);
                    entry.Button.BorderBrush = Ui.Brush(border);
                    entry.LabelBlock.Foreground = Ui.Brush(fg);
                    entry.LabelBlock.FontWeight = selected ? FontWeights.SemiBold : FontWeights.Normal;
                    Ui.Tint(entry.CheckIcon, Ui.Brush(fg));
                    StateBrushes.Register(entry.Button,
                        "ButtonBackgroundPointerOver", "ButtonBackgroundPressed",
                        "ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed",
                        "ButtonForegroundPointerOver", "ButtonForegroundPressed")
                        .Set(ArtistThemes.Color(hoverBg), "ButtonBackgroundPointerOver", "ButtonBackgroundPressed")
                        .Set(ArtistThemes.Color(border), "ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed")
                        .Set(ArtistThemes.Color(fg), "ButtonForegroundPointerOver", "ButtonForegroundPressed");
                }
                AutomationProperties.SetItemStatus(entry.Button, selected ? I18n.T("settings.personalization.selectedState") : "");
                AutomationProperties.SetName(entry.Button, selected
                    ? $"{title}: {entry.Label}, {I18n.T("settings.personalization.selectedState")}"
                    : $"{title}: {entry.Label}");
            }
        }

        foreach (var (value, label, key) in options)
        {
            var checkIcon = Ui.Icon("check", 14);
            var labelBlock = Ui.Text(label, 13);
            var content = Ui.Row(checkIcon, labelBlock);
            content.Spacing = 6;

            T captured = value;
            var chip = Ui.Button(label, () =>
            {
                PaintChips(captured);
                onSelect(captured);
            }, $"{title}: {label}", choice: true);
            chip.Content = content;
            chip.MinHeight = 36;
            chip.Height = 36;
            chip.Padding = new(14, 0, 14, 0);
            if (!Ui.IsMinimal) chip.CornerRadius = new(Ui.IsClay ? ClayVisuals.PillRadius : 18);
            if (!string.IsNullOrWhiteSpace(automationPrefix))
                AutomationProperties.SetAutomationId(chip, $"{automationPrefix}-{key}");

            entries.Add((captured, label, chip, checkIcon, labelBlock));
            wrap.Children.Add(chip);
        }

        PaintChips(initialValue);
        block.Children.Add(chipsHost);
        return (block, PaintChips);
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
        AddSettingRow(library, SettingRow(I18n.T("settings.library.pcConnection"), I18n.T("settings.library.pcConnectedDesc"), Ui.AsyncButton(I18n.T("common.refresh"), model, model.RefreshAsync)));
        AddSettingRow(library, SettingRow(I18n.T("settings.library.addMusic"), I18n.T("settings.library.addMusicDesc"), Ui.AsyncButton(I18n.T("common.import"), model, ShowImportAsync)));
        AddSettingRow(library, SettingRow(I18n.T("desktop.settings.webSession"), I18n.T("desktop.settings.webSessionDesc"), Ui.AsyncButton(I18n.T("settings.windowsApp.importSession"), model, ImportWebSessionAsync)));
        AddSettingRow(library, SettingRow(I18n.T("desktop.settings.exportSession"), I18n.T("desktop.settings.exportSessionDesc"), Ui.AsyncButton(I18n.T("desktop.settings.exportSession"), model, async () =>
        {
            var picker = new FileSavePicker { SuggestedFileName = "openfy-sesion" }; picker.FileTypeChoices.Add("JSON", new[] { ".json" }); WinRT.Interop.InitializeWithWindow.Initialize(picker, WindowsIntegration.Handle(this));
            var file = await picker.PickSaveFileAsync(); if (file == null) return;
            await model.ExportSessionAsync(file.Path);
        })));
        var conversions = SettingsSection(I18n.T("settings.conversions.title"));
        int pending = model.Library.Tracks.Count(track => track.Conversion != "ready");
        AddSettingRow(conversions, SettingRow(I18n.T("desktop.settings.iphoneVersions"), pending == 0 ? I18n.T("desktop.settings.iphoneReady") : I18n.T("desktop.settings.iphonePending", ("count", pending)), Ui.AsyncButton(I18n.T("settings.conversions.resumeRetry"), model, async () => { await model.Api.SendAsync<System.Text.Json.JsonElement>("api/conversions", HttpMethod.Post); })));
    }

    internal SceneStudioHost? SceneEditor { get; private set; }

    private void BuildPlaybackSettings()
    {
        var appearance = SettingsSection();

        var (queueRow, _) = SettingsChoiceRow(
            I18n.T("settings.playbackAndAppearance.queuePosition"),
            I18n.T("settings.playbackAndAppearance.queuePositionDesc"),
            [
                (QueueInsertion.End, I18n.T("settings.playbackAndAppearance.queuePositionEnd"), "end"),
                (QueueInsertion.Next, I18n.T("settings.playbackAndAppearance.queuePositionNext"), "next"),
            ],
            model.Settings.QueuePosition,
            chosen =>
            {
                model.Settings.QueuePosition = chosen;
                model.NotifySettingsChanged();
                _ = model.RunAsync(model.PersistAsync);
            },
            automationPrefix: "queue-position");
        AddSettingRow(appearance, queueRow);

        var effects = new ToggleSwitch { IsOn = model.Settings.Effects, OffContent = "", OnContent = "", MinWidth = 48 };
        AutomationProperties.SetName(effects, I18n.T("settings.playbackAndAppearance.ambientMotionAria"));
        effects.Toggled += (_, _) => { model.Settings.Effects = effects.IsOn; model.NotifySettingsChanged(); _ = model.RunAsync(model.PersistAsync); };
        AddSettingRow(appearance, SettingRow(I18n.T("settings.playbackAndAppearance.ambientMotion"), I18n.T("desktop.settings.ambientMotionDesc"), effects));

        var motionArt = new ToggleSwitch { IsOn = model.Settings.MotionArt, OffContent = "", OnContent = "", MinWidth = 48 };
        AutomationProperties.SetName(motionArt, I18n.T("settings.playbackAndAppearance.motionArtAria"));
        motionArt.Toggled += (_, _) => { model.Settings.MotionArt = motionArt.IsOn; model.NotifySettingsChanged(); _ = model.RunAsync(model.PersistAsync); };
        AddSettingRow(appearance, SettingRow(I18n.T("settings.playbackAndAppearance.motionArt"), I18n.T("desktop.settings.motionArtDesc"), motionArt));

        var (bpRow, updateStyle) = SettingsChoiceRow(
            I18n.T("settings.playbackAndAppearance.bigPictureStyle"),
            I18n.T("settings.playbackAndAppearance.bigPictureStyleDesc"),
            [
                (Kinetic.Styles[0], I18n.T("settings.playbackAndAppearance.bigPictureStyleClassic"), "classic"),
                (Kinetic.Styles[1], I18n.T("settings.playbackAndAppearance.bigPictureStyleScenes"), "scenes"),
            ],
            model.Settings.BigPictureStyle,
            chosen =>
            {
                model.Settings.BigPictureStyle = chosen;
                model.NotifySettingsChanged();
                _ = model.RunAsync(model.PersistAsync);
            },
            automationPrefix: "big-picture-style");
        AddSettingRow(appearance, bpRow);
        var studioSlot = new Grid { Margin = new Thickness(0, 6, 0, 16) };
        appearance.Children.Add(studioSlot);
        SceneStudioHost? studio = null;
        void ReleaseStudio()
        {
            if (SceneEditor == studio) SceneEditor = null;
            studio?.Dispose();
            studio = null;
            studioSlot.Children.Clear();
        }
        void RefreshStudio()
        {
            updateStyle(model.Settings.BigPictureStyle);
            bool enabled = model.Settings.BigPictureStyle == "scenes";
            studioSlot.Visibility = enabled ? Visibility.Visible : Visibility.Collapsed;
            if (!enabled) { ReleaseStudio(); return; }
            if (studio != null) return;
            var host = SceneEditor = studio = new SceneStudioHost(model, settings: true);
            host.SetExpanded(model.FullPlayerVisible);
            host.Failed += () => {
                if (host != studio) return;
                ReleaseStudio();
                studioSlot.Children.Add(Ui.Button(I18n.T("common.retry"), RefreshStudio));
            };
            studioSlot.Children.Add(host.Root);
        }
        void OnPlayerChanged(bool expanded) => studio?.SetExpanded(expanded);
        model.SettingsChanged += RefreshStudio;
        model.FullPlayerChanged += OnPlayerChanged;
        Ui.OnRelease(studioSlot, () => {
            model.SettingsChanged -= RefreshStudio;
            model.FullPlayerChanged -= OnPlayerChanged;
            ReleaseStudio();
        });
        RefreshStudio();

        var (mixRow, _) = SettingsChoiceRow(
            I18n.T("settings.playbackAndAppearance.mixLayout"),
            I18n.T("settings.playbackAndAppearance.mixLayoutDesc"),
            [
                (MixScene.Arrangement.Pair, I18n.T("settings.playbackAndAppearance.mixLayoutPair"), "pair"),
                (MixScene.Arrangement.Diagonal, I18n.T("settings.playbackAndAppearance.mixLayoutDiagonal"), "diagonal"),
                (MixScene.Arrangement.Stacked, I18n.T("settings.playbackAndAppearance.mixLayoutStacked"), "stacked"),
            ],
            MixScene.ParseArrangement(model.Settings.MixLayout),
            chosen =>
            {
                model.Settings.MixLayout = MixScene.ArrangementKey(chosen);
                model.NotifySettingsChanged();
                _ = model.RunAsync(model.PersistAsync);
            },
            automationPrefix: "mix-layout");
        AddSettingRow(appearance, mixRow);

        var motionUi = new ToggleSwitch { IsOn = model.Settings.MotionUi, OffContent = "", OnContent = "", MinWidth = 48 };
        AutomationProperties.SetName(motionUi, I18n.T("settings.playbackAndAppearance.uiMotionAria"));
        motionUi.Toggled += (_, _) => { model.Settings.MotionUi = motionUi.IsOn; model.NotifySettingsChanged(); _ = model.RunAsync(model.PersistAsync); };
        AddSettingRow(appearance, SettingRow(I18n.T("settings.playbackAndAppearance.uiMotion"), I18n.T("settings.playbackAndAppearance.uiMotionDesc"), motionUi));

        var (transparencyRow, _) = SettingsChoiceRow(
            I18n.T("settings.playbackAndAppearance.transparency"),
            I18n.T("settings.playbackAndAppearance.transparencyDesc"),
            [
                ("default", I18n.T("settings.playbackAndAppearance.transparencyDefault"), "default"),
                ("on", I18n.T("settings.playbackAndAppearance.transparencyOn"), "on"),
                ("off", I18n.T("settings.playbackAndAppearance.transparencyOff"), "off"),
            ],
            model.Settings.Transparency,
            chosen =>
            {
                model.Settings.Transparency = chosen;
                UpdatePlaybackTransparency();
                model.NotifySettingsChanged();
                _ = model.RunAsync(model.PersistAsync);
            },
            automationPrefix: "transparency-choice");
        AddSettingRow(appearance, transparencyRow);

        var limit = new ToggleSwitch { IsOn = model.Settings.Force24, OffContent = "", OnContent = "", MinWidth = 48 };
        AutomationProperties.SetName(limit, I18n.T("desktop.settings.limit24FpsAria"));
        limit.Toggled += (_, _) => { model.Settings.Force24 = limit.IsOn; model.NotifySettingsChanged(); _ = model.RunAsync(model.PersistAsync); };
        AddSettingRow(appearance, SettingRow(I18n.T("desktop.settings.limit24Fps"), I18n.T("desktop.settings.limit24FpsDesc"), limit));

        var compactLyrics = new ToggleSwitch { IsOn = model.Settings.CompactLyrics, OffContent = "", OnContent = "", MinWidth = 48 };
        AutomationProperties.SetName(compactLyrics, I18n.T("desktop.settings.compactLyrics"));
        compactLyrics.Toggled += (_, _) => { model.Settings.CompactLyrics = compactLyrics.IsOn; model.NotifySettingsChanged(); _ = model.RunAsync(async () => { if (model.WantsLyrics && model.Lyrics == null) await model.LoadLyricsAsync(); else model.RefreshLyricsViews(); await model.PersistAsync(); }); };
        AddSettingRow(appearance, SettingRow(I18n.T("desktop.settings.compactLyrics"), I18n.T("desktop.settings.compactLyricsDesc"), compactLyrics));

        var windowsCard = SettingsSection();
        AddSettingRow(windowsCard, SettingRow(I18n.T("desktop.settings.miniPlayer"), I18n.T("desktop.settings.miniPlayerDesc"), Ui.Button(I18n.T("desktop.settings.openMini"), () => openPlayer("mini"))));
        AddSettingRow(windowsCard, SettingRow(I18n.T("desktop.settings.widget"), I18n.T("desktop.settings.widgetDesc"), Ui.Button(I18n.T("desktop.settings.openWidget"), () => openPlayer("widget"))));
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
            if (i > 0) host.Children.Add(SectionDivider());
            host.Children.Add(BuildDeviceCard(devices[i], reload));
        }
        Appearance.Apply(host);
    }

    private FrameworkElement BuildDeviceCard(SyncDeviceInfo device, Func<Task> reload)
    {
        string deviceName = string.IsNullOrWhiteSpace(device.Name) ? "Android" : device.Name;
        var card = new StackPanel { Spacing = 0, Padding = new(0, 10, 0, 10) };

        var headerGrid = new Grid { ColumnSpacing = 14, Padding = new(0, 4, 0, 10) };
        headerGrid.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        headerGrid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        headerGrid.ColumnDefinitions.Add(new() { Width = GridLength.Auto });

        var phoneIcon = Ui.Icon("smartphone", 20);
        Ui.Tint(phoneIcon, Ui.Brush(Ui.P.Accent));
        phoneIcon.VerticalAlignment = VerticalAlignment.Center;
        headerGrid.Children.Add(phoneIcon);

        var identity = new StackPanel { Spacing = 3, VerticalAlignment = VerticalAlignment.Center };
        var nameBlock = Ui.Text(deviceName, 15, true);
        AutomationProperties.SetHeadingLevel(nameBlock, AutomationHeadingLevel.Level2);
        identity.Children.Add(nameBlock);
        string seenText = device.LastSeen > 0
            ? I18n.T("lanSync.lastSeen", ("time", FormatSyncTimestamp(device.LastSeen)))
            : I18n.T("lanSync.neverSeen");
        identity.Children.Add(Ui.Muted(seenText, 12));
        Grid.SetColumn(identity, 1);
        headerGrid.Children.Add(identity);

        var revokeBtn = Ui.Button(I18n.T("lanSync.revoke"), () => { }, $"{I18n.T("lanSync.revoke")}: {deviceName}");
        revokeBtn.MinHeight = 40;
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
        Grid.SetColumn(revokeSlot, 2);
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
        AddSettingRow(card, SettingRow(I18n.T("lanSync.syncLibrary"), I18n.T("lanSync.syncLibraryDesc"), libraryToggle));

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
        AddSettingRow(card, SettingRow(I18n.T("lanSync.syncTelemetry"), I18n.T("lanSync.syncTelemetryDesc"), telemetryToggle));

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

            Button BuildChoiceOption(string iconName, string titleText, string descText, bool joint)
            {
                var optionIcon = Ui.Icon(iconName, 20);
                Ui.Tint(optionIcon, Ui.Brush(Ui.P.Accent));
                optionIcon.VerticalAlignment = VerticalAlignment.Top;
                optionIcon.Margin = new(0, 2, 0, 0);

                var optionCopy = new StackPanel { Spacing = 4, HorizontalAlignment = HorizontalAlignment.Stretch };
                optionCopy.Children.Add(Ui.Text(titleText, 14, true));
                var desc = Ui.Muted(descText, 12);
                desc.LineHeight = 19;
                optionCopy.Children.Add(desc);
                Grid.SetColumn(optionCopy, 1);

                var optionContent = new Grid { ColumnSpacing = 12 };
                optionContent.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
                optionContent.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
                optionContent.Children.Add(optionIcon);
                optionContent.Children.Add(optionCopy);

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

            jointButton = BuildChoiceOption("clock", I18n.T("lanSync.choiceJoint"), I18n.T("lanSync.choiceJointDesc"), true);
            separateButton = BuildChoiceOption("smartphone", I18n.T("lanSync.choiceSeparate"), I18n.T("lanSync.choiceSeparateDesc"), false);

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
        var integration = SettingsSection();
        var discordToggle = new ToggleSwitch { IsOn = model.Settings.DiscordPresenceEnabled, OffContent = "", OnContent = "", MinWidth = 48 };
        AutomationProperties.SetName(discordToggle, I18n.T("desktop.settings.discord"));
        discordToggle.Toggled += (_, _) => _ = model.RunAsync(() => model.SetDiscordPresenceAsync(discordToggle.IsOn));
        AddSettingRow(integration, SettingRow(I18n.T("desktop.settings.discord"), I18n.T("desktop.settings.discordDesc"), discordToggle));
        var discordStatus = Ui.Muted(model.DiscordStatus, 12);
        discordStatus.Margin = new(0, -6, 0, 10);
        integration.Children.Add(discordStatus);
        System.ComponentModel.PropertyChangedEventHandler discordChanged = (_, args) => { if (args.PropertyName == nameof(model.DiscordStatus)) discordStatus.Text = model.DiscordStatus; };
        model.PropertyChanged += discordChanged;
        Ui.OnRelease(discordStatus, () => model.PropertyChanged -= discordChanged);
        LaunchAtLoginSetting(integration);

        var diagnostics = SettingsSection();
        AddSettingRow(diagnostics, SettingRow(I18n.T("desktop.settings.libraryConnection"), I18n.T("desktop.settings.libraryConnectionDesc"), Ui.AsyncButton(I18n.T("desktop.settings.reconnect"), model, model.RetryBackendAsync)));
        AddSettingRow(diagnostics, SettingRow(I18n.T("desktop.settings.diagnostics"), I18n.T("desktop.settings.diagnosticsDesc"), Ui.AsyncButton(I18n.T("settings.diagnostics.export"), model, ExportNativeDiagnosticsAsync)));
        var trayHint = Ui.Muted(I18n.T("desktop.settings.trayHint"), 12);
        trayHint.Margin = new(0, 10, 0, 4);
        diagnostics.Children.Add(trayHint);
        foreach (string diagnostic in model.RenderDiagnostics()) diagnostics.Children.Add(Ui.Muted(diagnostic, 11));
    }

    private void LaunchAtLoginSetting(StackPanel section)
    {
        string launchLabel = I18n.T("desktop.settings.launchAtLogin");
        var toggle = new ToggleSwitch { OffContent = "", OnContent = "", MinWidth = 48 };
        AutomationProperties.SetName(toggle, launchLabel);
        AutomationProperties.SetAutomationId(toggle, "launch-at-login");
        var status = Ui.Muted("", 12);
        status.Margin = new(0, -6, 0, 6);
        AddSettingRow(section, SettingRow(launchLabel, I18n.T("desktop.settings.launchAtLoginDesc"), toggle));
        section.Children.Add(status);
        if (!StartupEntry.Available) { toggle.IsEnabled = false; status.Text = I18n.T("desktop.settings.launchAtLoginInstalledOnly"); return; }
        var entry = StartupEntry.Create();
        bool updating = false;
        void Show()
        {
            updating = true;
            try {
                var state = entry.State;
                toggle.IsOn = state == LaunchAtLoginState.On;
                status.Text = state == LaunchAtLoginState.DisabledBySystem ? I18n.T("desktop.settings.launchAtLoginDisabledBySystem") : "";
                status.Visibility = status.Text.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
            }
            catch (Exception error) { SessionLog.Write("startup.entry", "failed", error: error); toggle.IsEnabled = false; status.Text = I18n.T("desktop.settings.launchAtLoginError"); status.Visibility = Visibility.Visible; }
            finally { updating = false; }
        }
        RoutedEventHandler toggled = (_, _) => {
            if (updating) return;
            try { entry.Set(toggle.IsOn); SessionLog.Write("startup.entry", toggle.IsOn ? "enabled" : "disabled"); }
            catch (Exception error) { SessionLog.Write("startup.entry", "failed", error: error); }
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
        var panel = new StackPanel { Spacing = 0 };
        if (!string.IsNullOrEmpty(title))
        {
            var heading = Ui.Heading(title, 17);
            heading.Tag = "section-heading";
            heading.Margin = new(0, 0, 0, 12);
            panel.Children.Add(heading);
        }
        if (Ui.IsClay)
        {
            var shell = new Border
            {
                Child = panel,
                Padding = new(20, 16, 20, 16),
                Margin = new(0, 0, 0, 16),
                CornerRadius = new(ClayVisuals.ContainerRadius),
                Background = ClayVisuals.MoldedFill(Ui.P.Surface),
            };
            catalog.Children.Add(ClayVisuals.WrapCardWithShadow(shell, isChrome: true, blurRadius: 24, offsetY: 10));
        }
        else if (Ui.IsMinimal)
        {
            var wrapper = new StackPanel { Spacing = 0, Margin = new(0, 0, 0, 16) };
            panel.Padding = new(0, 6, 0, 14);
            var divider = new Border { Background = Ui.Brush(Ui.P.Line) };
            MinimalVisuals.Hairline(divider, px => divider.Height = px);
            wrapper.Children.Add(panel);
            wrapper.Children.Add(divider);
            catalog.Children.Add(wrapper);
        }
        else
        {
            var shell = new Border
            {
                Child = panel,
                Padding = new(20, 16, 20, 16),
                Margin = new(0, 0, 0, 16),
                CornerRadius = new(16),
                Background = Ui.IsGlass ? Ui.Glass(Ui.P.GlassSolid, .82) : Ui.Brush(Ui.P.Surface),
                BorderBrush = Ui.Brush(Ui.IsGlass ? Ui.P.GlassBorder : Ui.P.Line),
                BorderThickness = new(1),
            };
            catalog.Children.Add(shell);
        }
        return panel;
    }

    private static FrameworkElement SettingRow(string title, string description, FrameworkElement action)
    {
        var row = new Grid { Padding = new(0, 14, 0, 14), ColumnSpacing = 24, RowSpacing = 12 };
        row.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) }); row.ColumnDefinitions.Add(new() { Width = GridLength.Auto }); row.RowDefinitions.Add(new() { Height = GridLength.Auto }); row.RowDefinitions.Add(new() { Height = GridLength.Auto });
        var text = new StackPanel { Spacing = 4, VerticalAlignment = VerticalAlignment.Center }; text.Children.Add(Ui.Text(title, 14, true));
        if (!string.IsNullOrWhiteSpace(description))
        {
            var detail = Ui.Muted(description, 12);
            detail.LineHeight = 20;
            detail.MaxWidth = 480;
            detail.HorizontalAlignment = HorizontalAlignment.Left;
            text.Children.Add(detail);
        }
        row.Children.Add(text);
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
