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

    /// <summary>Ajustes → Personalización: theme cards, light/dark/system mode, logo, and font, applied immediately.</summary>
    private void PersonalizationSettings()
    {
        var themeModeLabels = new[] { I18n.T("settings.personalization.modes.light"), I18n.T("settings.personalization.modes.dark"), I18n.T("settings.personalization.modes.system") };
        var section = personalizationSection = SettingsSection(I18n.T("settings.personalization.title"));
        section.Children.Add(Ui.Muted(I18n.T("settings.personalization.subtitle"), 12));
        var cards = new Grid { ColumnSpacing = 14, RowSpacing = 14, Margin = new(0, 16, 0, 8) };
        var mode = new RadioButtons { MaxColumns = 3, ItemsSource = themeModeLabels, SelectedIndex = Array.IndexOf(ThemeModes, model.Settings.ThemeMode) };
        AutomationProperties.SetName(mode, I18n.T("settings.personalization.modeTitle"));
        var modeNote = Ui.Muted("", 12);
        var restart = new InfoBar { IsOpen = false, IsClosable = false, Severity = InfoBarSeverity.Informational, Title = "No se pudo aplicar el cambio", Margin = new(0, 12, 0, 0) };
        Button? restartButton = null;
        restartButton = Ui.Button("Reiniciar ahora", async () => {
            restartButton!.IsEnabled = false;
            if (await ((App)Application.Current).RestartAsync()) return;
            restartButton.IsEnabled = true; restart.Severity = InfoBarSeverity.Error;
            restart.Message = "No se pudo reiniciar. Cierra Openfy desde la bandeja y vuelve a abrirlo.";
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

        var items = Themes.Ids.Select(id => (FrameworkElement)ThemeCard(id, () => Choose(id))).Append(ComingSoonCard()).ToArray();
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
        section.Children.Add(SettingRow("Modo", "Claro, oscuro o el mismo que Windows. Disponible en los temas con aspecto claro y oscuro.", modeBlock));
        section.Children.Add(restart);
        Refresh();

        LogoSettingsSection(section);
        FontSettingsSection(section, restart);
    }

    private void LogoSettingsSection(StackPanel section)
    {
        var block = new StackPanel { Spacing = 12, Margin = new(0, 22, 0, 0), Padding = new(0, 20, 0, 0), BorderBrush = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x0D)), BorderThickness = new(0, 1, 0, 0) };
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

        var logoCards = new Grid { ColumnSpacing = 14, RowSpacing = 14 };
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
                var box = new Border { Height = 72, CornerRadius = new(10), Background = Ui.Brush(Ui.P.Raised), BorderBrush = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x10)), BorderThickness = new(1) };
                if (item.PngPath != null)
                {
                    var img = Ui.Image(44);
                    Branding.SetLogoImage(img, item.PngPath);
                    box.Child = new Border { Width = 44, Height = 44, CornerRadius = new(item.IsCustom ? 22 : 10), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Child = img };
                }
                else
                {
                    var icon = Ui.Icon("plus", 22);
                    ((FrameworkElement)icon).HorizontalAlignment = HorizontalAlignment.Center;
                    ((FrameworkElement)icon).VerticalAlignment = VerticalAlignment.Center;
                    box.Child = icon;
                }

                var check = new Border { Width = 22, Height = 22, CornerRadius = new(11), Background = Ui.Brush(Ui.P.Accent), Child = Ui.Icon("check", 14), Visibility = selected ? Visibility.Visible : Visibility.Collapsed, HorizontalAlignment = HorizontalAlignment.Right };
                Ui.Tint((FrameworkElement)check.Child, Ui.Brush(Ui.P.OnAccent));
                var heading = new Grid(); heading.Children.Add(Ui.Text(item.Title, 14, true)); heading.Children.Add(check);
                var text = new StackPanel { Spacing = 4 }; text.Children.Add(heading); text.Children.Add(Ui.Muted(item.Desc, 12));
                var content = new StackPanel { Spacing = 10 }; content.Children.Add(box); content.Children.Add(text);
                var card = new Button
                {
                    Content = content,
                    Padding = new(10),
                    CornerRadius = new(14),
                    HorizontalAlignment = HorizontalAlignment.Stretch,
                    HorizontalContentAlignment = HorizontalAlignment.Stretch,
                    Background = Ui.Brush(Ui.P.Surface),
                    BorderBrush = Ui.Brush(selected ? Ui.P.Accent : ThemePalette.WithAlpha(Ui.P.Overlay, 0x12)),
                    BorderThickness = new(2),
                };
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
                logoCards.Children.Add(card);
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
        var block = new StackPanel { Spacing = 12, Margin = new(0, 22, 0, 0), Padding = new(0, 20, 0, 0), BorderBrush = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x0D)), BorderThickness = new(0, 1, 0, 0) };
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
                    CornerRadius = new(12),
                    Background = Ui.Brush(Ui.P.Surface),
                    BorderBrush = Ui.Brush(selected ? Ui.P.Accent : ThemePalette.WithAlpha(Ui.P.Overlay, 0x12)),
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
                    nameRow.Children.Add(new Border { CornerRadius = new(10), Padding = new(8, 2, 8, 2), Background = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x12)), Child = Ui.Muted(I18n.T("settings.personalization.font.importedGroup"), 11) });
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

                var check = new Border { Width = 22, Height = 22, CornerRadius = new(11), Background = Ui.Brush(Ui.P.Accent), Child = Ui.Icon("check", 14), Visibility = selected ? Visibility.Visible : Visibility.Collapsed, VerticalAlignment = VerticalAlignment.Center };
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
        bool isClay = Themes.IsClay(id);
        var clay = isClay ? Themes.Clay(id, resolved) : null;
        string clayStroke = resolved == "light" ? clay?.Drop ?? palette.FrameEdge : clay?.Highlight ?? palette.FrameEdge;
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

        var name = Ui.Text(Themes.Name(id), 14, true);
        var check = new Border { Width = 22, Height = 22, CornerRadius = new(11), Background = Ui.Brush(Ui.P.Accent), Child = Ui.Icon("check", 14), Visibility = Visibility.Collapsed, HorizontalAlignment = HorizontalAlignment.Right };
        Ui.Tint((FrameworkElement)check.Child, Ui.Brush(Ui.P.OnAccent));
        var heading = new Grid(); heading.Children.Add(name); heading.Children.Add(check);
        var text = new StackPanel { Spacing = 4 }; text.Children.Add(heading);
        var philosophy = Ui.Row(Ui.Muted(Themes.Philosophy(id), 12));
        if (Themes.Modes(id).Count == 1) philosophy.Children.Add(new Border { CornerRadius = new(10), Padding = new(8, 2, 8, 2), Background = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x12)), Child = Ui.Muted("Solo oscuro", 11) });
        text.Children.Add(philosophy);
        var content = new StackPanel { Spacing = 12 }; content.Children.Add(preview); content.Children.Add(text);
        var card = new Button { Tag = id, Content = content, Padding = new(10), CornerRadius = new(14), HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch, Background = Ui.Brush(Ui.P.Surface), BorderThickness = new(2) };
        AutomationProperties.SetName(card, $"Tema {Themes.Name(id)}, {Themes.Philosophy(id)}");
        RoutedEventHandler clicked = (_, _) => choose();
        card.Click += clicked; Ui.OnRelease(card, () => card.Click -= clicked);
        return card;
    }

    private static void PaintThemeCard(Button card, bool selected)
    {
        card.BorderBrush = Ui.Brush(selected ? Ui.P.Accent : ThemePalette.WithAlpha(Ui.P.Overlay, 0x12));
        if (card.Content is StackPanel { Children: [_, StackPanel { Children: [Grid heading, ..] }] } && heading.Children.OfType<Border>().FirstOrDefault() is { } check)
            check.Visibility = selected ? Visibility.Visible : Visibility.Collapsed;
        AutomationProperties.SetItemStatus(card, selected ? "Seleccionado" : "");
        // Narrator does not reliably read ItemStatus on a button, so the name carries the state too.
        if (card.Tag is string id) AutomationProperties.SetName(card, $"Tema {Themes.Name(id)}, {Themes.Philosophy(id)}{(selected ? ", seleccionado" : "")}");
    }

    private static FrameworkElement ComingSoonCard()
    {
        var placeholder = new Border { Height = 92, CornerRadius = new(10), BorderBrush = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x1A)), BorderThickness = new(1), Child = Ui.Icon("clock", 20) };
        ((FrameworkElement)placeholder.Child).HorizontalAlignment = HorizontalAlignment.Center; ((FrameworkElement)placeholder.Child).VerticalAlignment = VerticalAlignment.Center;
        var text = new StackPanel { Spacing = 4 }; text.Children.Add(Ui.Muted("Próximamente", 14)); text.Children.Add(Ui.Muted("Nuevo tema en preparación", 12));
        var content = new StackPanel { Spacing = 12 }; content.Children.Add(placeholder); content.Children.Add(text);
        var card = new Border { Padding = new(10), CornerRadius = new(14), Background = Ui.Brush(Ui.P.Surface), BorderBrush = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x0D)), BorderThickness = new(2), Child = content };
        AutomationProperties.SetItemStatus(card, "No disponible");
        AutomationProperties.SetName(card, "Próximamente, nuevo tema en preparación, no disponible");
        return card;
    }
}
