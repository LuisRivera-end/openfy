using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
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
        catalog.Children.Add(CatalogPageHeading(I18n.T("settings.greeting"), I18n.T("settings.title")));
        var library = SettingsSection(I18n.T("settings.library.title"));
        library.Children.Add(SettingRow(I18n.T("settings.library.pcConnection"), I18n.T("settings.library.pcConnectedDesc"), Ui.AsyncButton(I18n.T("common.refresh"), model, model.RefreshAsync)));
        PersonalizationSettings();
        var languageModes = Locales.Preferences;
        var languageCombo = new ComboBox
        {
            ItemsSource = new[] { I18n.T("locale.system"), I18n.T("locale.esMX"), I18n.T("locale.enUS") },
            SelectedIndex = Math.Max(0, Array.IndexOf(languageModes, model.Settings.Language)),
        };
        if (Ui.IsClay) ClayVisuals.StyleInput(languageCombo);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(languageCombo, I18n.T("locale.title"));
        SelectionChangedEventHandler languageChanged = (_, _) => {
            if (languageCombo.SelectedIndex < 0) return;
            var chosen = languageModes[languageCombo.SelectedIndex];
            if (chosen == model.Settings.Language) return;
            model.Settings.Language = chosen;
            _ = model.RunAsync(async () => {
                await model.PersistAsync();
                await ((App)Application.Current).ApplyLanguageAsync(fromPersonalization: true);
            });
        };
        languageCombo.SelectionChanged += languageChanged;
        Ui.OnRelease(languageCombo, () => languageCombo.SelectionChanged -= languageChanged);
        personalizationSection?.Children.Add(SettingRow(I18n.T("locale.title"), I18n.T("locale.description"), languageCombo));
        var android = SettingsSection(I18n.T("desktop.settings.androidSection"));
        android.Children.Add(SettingRow(I18n.T("desktop.settings.linkPhone"), I18n.T("desktop.settings.linkPhoneDesc"), Ui.AsyncButton(I18n.T("desktop.settings.generateCode"), model, async () => {
            var pairing = await model.Host.CallAsync<System.Text.Json.JsonElement>("createPairing");
            var text = new StackPanel { Spacing = 14 };
            text.Children.Add(new TextBlock { Text = pairing.GetProperty("origin").GetString(), IsTextSelectionEnabled = true, TextWrapping = TextWrapping.Wrap });
            text.Children.Add(new TextBlock { Text = pairing.GetProperty("code").GetString(), IsTextSelectionEnabled = true, FontSize = 28, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });
            text.Children.Add(Ui.Muted(I18n.T("desktop.settings.linkDialogHint"), 13));
            var linkDialog = new ContentDialog { Title = I18n.T("desktop.settings.linkDialogTitle"), Content = text, CloseButtonText = I18n.T("common.close"), XamlRoot = root.XamlRoot, RequestedTheme = ThemeStartup.ElementTheme };
            ClayVisuals.StyleDialog(linkDialog);
            await linkDialog.ShowAsync();
        })));
        android.Children.Add(SettingRow(I18n.T("desktop.settings.linkedPhones"), I18n.T("desktop.settings.linkedPhonesDesc"), Ui.AsyncButton(I18n.T("common.manage"), model, async () => {
            var devices = await model.Host.CallAsync<System.Text.Json.JsonElement>("listSyncDevices");
            var content = new StackPanel { Spacing = 12 };
            if(devices.GetArrayLength() == 0) content.Children.Add(Ui.Muted(I18n.T("desktop.settings.noLinkedPhones"), 13));
            foreach(var device in devices.EnumerateArray()) {
                string id = device.GetProperty("id").GetString()!;
                var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 18 };
                row.Children.Add(Ui.Text(device.GetProperty("name").GetString() ?? "Android", 14));
                var revoke = Ui.Button(I18n.T("desktop.settings.revokeAccess"), () => { });
                revoke.Click += async (_, _) => { await model.RunAsync(async () => { await model.Host.CallAsync<System.Text.Json.JsonElement>("revokeSyncDevice", new { id }); revoke.IsEnabled = false; revoke.Content = I18n.T("desktop.settings.accessRevoked"); }); };
                row.Children.Add(revoke); content.Children.Add(row);
            }
            var devicesDialog = new ContentDialog { Title = I18n.T("desktop.settings.linkedPhones"), Content = content, CloseButtonText = I18n.T("common.close"), XamlRoot = root.XamlRoot, RequestedTheme = ThemeStartup.ElementTheme };
            ClayVisuals.StyleDialog(devicesDialog);
            await devicesDialog.ShowAsync();
        })));
        library.Children.Add(SettingRow(I18n.T("settings.library.addMusic"), I18n.T("settings.library.addMusicDesc"), Ui.AsyncButton(I18n.T("common.import"), model, ShowImportAsync)));
        library.Children.Add(SettingRow(I18n.T("desktop.settings.webSession"), I18n.T("desktop.settings.webSessionDesc"), Ui.AsyncButton(I18n.T("settings.windowsApp.importSession"), model, ImportWebSessionAsync)));
        library.Children.Add(SettingRow(I18n.T("desktop.settings.exportSession"), I18n.T("desktop.settings.exportSessionDesc"), Ui.AsyncButton(I18n.T("desktop.settings.exportSession"), model, async () => {
            var picker = new FileSavePicker { SuggestedFileName = "openfy-sesion" }; picker.FileTypeChoices.Add("JSON", new[] { ".json" }); WinRT.Interop.InitializeWithWindow.Initialize(picker, WindowsIntegration.Handle(this));
            var file = await picker.PickSaveFileAsync(); if (file == null) return;
            await model.ExportSessionAsync(file.Path);
        })));
        var appearance = SettingsSection(I18n.T("settings.playbackAndAppearance.title"));
        var effects = new ToggleSwitch { IsOn = model.Settings.Effects, OffContent = "", OnContent = "", MinWidth = 48 }; Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(effects, I18n.T("settings.playbackAndAppearance.ambientMotionAria"));
        effects.Toggled += (_, _) => { model.Settings.Effects = effects.IsOn; model.NotifySettingsChanged(); _ = model.RunAsync(model.PersistAsync); };
        appearance.Children.Add(SettingRow(I18n.T("settings.playbackAndAppearance.ambientMotion"), I18n.T("desktop.settings.ambientMotionDesc"), effects));
        var motionArt = new ToggleSwitch { IsOn = model.Settings.MotionArt, OffContent = "", OnContent = "", MinWidth = 48 }; Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(motionArt, I18n.T("settings.playbackAndAppearance.motionArtAria"));
        motionArt.Toggled += (_, _) => { model.Settings.MotionArt = motionArt.IsOn; model.NotifySettingsChanged(); _ = model.RunAsync(model.PersistAsync); };
        appearance.Children.Add(SettingRow(I18n.T("settings.playbackAndAppearance.motionArt"), I18n.T("desktop.settings.motionArtDesc"), motionArt));
        var bigPictureStyle = new ComboBox
        {
            ItemsSource = new[] { I18n.T("settings.playbackAndAppearance.bigPictureStyleClassic"), I18n.T("settings.playbackAndAppearance.bigPictureStyleScenes") },
            SelectedIndex = Array.IndexOf(Kinetic.Styles, model.Settings.BigPictureStyle)
        };
        if (Ui.IsClay) { bigPictureStyle.CornerRadius = new(14); ClayVisuals.StyleFocus(bigPictureStyle); }
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(bigPictureStyle, I18n.T("settings.playbackAndAppearance.bigPictureStyle"));
        SelectionChangedEventHandler bigPictureStyleChanged = (_, _) => {
            if (bigPictureStyle.SelectedIndex < 0) return;
            model.Settings.BigPictureStyle = Kinetic.Styles[bigPictureStyle.SelectedIndex];
            model.NotifySettingsChanged();
            _ = model.RunAsync(model.PersistAsync);
        };
        bigPictureStyle.SelectionChanged += bigPictureStyleChanged;
        Ui.OnRelease(bigPictureStyle, () => bigPictureStyle.SelectionChanged -= bigPictureStyleChanged);
        appearance.Children.Add(SettingRow(I18n.T("settings.playbackAndAppearance.bigPictureStyle"), I18n.T("settings.playbackAndAppearance.bigPictureStyleDesc"), bigPictureStyle));
        var motionUi = new ToggleSwitch { IsOn = model.Settings.MotionUi, OffContent = "", OnContent = "", MinWidth = 48 }; Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(motionUi, I18n.T("settings.playbackAndAppearance.uiMotionAria"));
        motionUi.Toggled += (_, _) => { model.Settings.MotionUi = motionUi.IsOn; model.NotifySettingsChanged(); _ = model.RunAsync(model.PersistAsync); };
        appearance.Children.Add(SettingRow(I18n.T("settings.playbackAndAppearance.uiMotion"), I18n.T("settings.playbackAndAppearance.uiMotionDesc"), motionUi));
        var transparency = new ComboBox
        {
            ItemsSource = new[] { I18n.T("settings.playbackAndAppearance.transparencyDefault"), I18n.T("settings.playbackAndAppearance.transparencyOn"), I18n.T("settings.playbackAndAppearance.transparencyOff") },
            SelectedIndex = Array.IndexOf(TransparencyModes, model.Settings.Transparency)
        };
        if (Ui.IsClay) ClayVisuals.StyleInput(transparency);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(transparency, I18n.T("settings.playbackAndAppearance.transparency"));
        SelectionChangedEventHandler transparencyChanged = (_, _) => {
            if (transparency.SelectedIndex < 0) return;
            model.Settings.Transparency = TransparencyModes[transparency.SelectedIndex];
            UpdatePlaybackTransparency();
            model.NotifySettingsChanged();
            _ = model.RunAsync(model.PersistAsync);
        };
        transparency.SelectionChanged += transparencyChanged;
        Ui.OnRelease(transparency, () => transparency.SelectionChanged -= transparencyChanged);
        appearance.Children.Add(SettingRow(I18n.T("settings.playbackAndAppearance.transparency"), I18n.T("settings.playbackAndAppearance.transparencyDesc"), transparency));
        var limit = new ToggleSwitch { IsOn = model.Settings.Force24, OffContent = "", OnContent = "", MinWidth = 48 }; Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(limit, I18n.T("desktop.settings.limit24FpsAria"));
        limit.Toggled += (_, _) => { model.Settings.Force24 = limit.IsOn; model.NotifySettingsChanged(); _ = model.RunAsync(model.PersistAsync); };
        appearance.Children.Add(SettingRow(I18n.T("desktop.settings.limit24Fps"), I18n.T("desktop.settings.limit24FpsDesc"), limit));
        var compactLyrics = new ToggleSwitch { IsOn = model.Settings.CompactLyrics, OffContent = "", OnContent = "", MinWidth = 48 }; Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(compactLyrics, I18n.T("desktop.settings.compactLyrics"));
        compactLyrics.Toggled += (_, _) => { model.Settings.CompactLyrics = compactLyrics.IsOn; model.NotifySettingsChanged(); _ = model.RunAsync(async () => { if (model.WantsLyrics && model.Lyrics == null) await model.LoadLyricsAsync(); else model.RefreshLyricsViews(); await model.PersistAsync(); }); };
        appearance.Children.Add(SettingRow(I18n.T("desktop.settings.compactLyrics"), I18n.T("desktop.settings.compactLyricsDesc"), compactLyrics));
        appearance.Children.Add(SettingRow(I18n.T("desktop.settings.miniPlayer"), I18n.T("desktop.settings.miniPlayerDesc"), Ui.Button(I18n.T("desktop.settings.openMini"), () => openPlayer("mini"))));
        appearance.Children.Add(SettingRow(I18n.T("desktop.settings.widget"), I18n.T("desktop.settings.widgetDesc"), Ui.Button(I18n.T("desktop.settings.openWidget"), () => openPlayer("widget"))));
        EqualizerSettings();
        ShortcutSettings();
        var conversions = SettingsSection(I18n.T("settings.conversions.title"));
        int pending = model.Library.Tracks.Count(track => track.Conversion != "ready");
        conversions.Children.Add(SettingRow(I18n.T("desktop.settings.iphoneVersions"), pending == 0 ? I18n.T("desktop.settings.iphoneReady") : I18n.T("desktop.settings.iphonePending", ("count", pending)), Ui.AsyncButton(I18n.T("settings.conversions.resumeRetry"), model, async () => { await model.Api.SendAsync<System.Text.Json.JsonElement>("api/conversions", HttpMethod.Post); })));
        var diagnostics = SettingsSection(I18n.T("settings.windowsApp.title"));
        var discordToggle = new ToggleSwitch { IsOn = model.Settings.DiscordPresenceEnabled, OffContent = "", OnContent = "", MinWidth = 48 };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(discordToggle, I18n.T("desktop.settings.discord"));
        discordToggle.Toggled += (_, _) => _ = model.RunAsync(() => model.SetDiscordPresenceAsync(discordToggle.IsOn));
        diagnostics.Children.Add(SettingRow(I18n.T("desktop.settings.discord"), I18n.T("desktop.settings.discordDesc"), discordToggle));
        var discordStatus = Ui.Muted(model.DiscordStatus, 12);
        diagnostics.Children.Add(discordStatus);
        System.ComponentModel.PropertyChangedEventHandler discordChanged = (_, args) => { if (args.PropertyName == nameof(model.DiscordStatus)) discordStatus.Text = model.DiscordStatus; };
        model.PropertyChanged += discordChanged;
        Ui.OnRelease(discordStatus, () => model.PropertyChanged -= discordChanged);
        LaunchAtLoginSetting(diagnostics);
        var version = Openfy.Core.ReleaseInfo.Current;
        var updateStatus = Ui.Muted(model.Updates?.Status ?? $"Openfy {version.Version} · {version.Build}", 12);
        diagnostics.Children.Add(SettingRow(I18n.T("settings.updates.title"), $"v{version.Version} · #{version.Build}", Ui.Row(Ui.AsyncButton(I18n.T("settings.updates.releaseNotes"), model, ShowReleaseNotesHistoryAsync), Ui.Button(I18n.T("settings.updates.check"), async () => {
            if (model.Updates is { } updates) { await updates.CheckAsync(); updateStatus.Text = updates.Status; }
            else updateStatus.Text = I18n.T("settings.updates.title");
        }))));
        diagnostics.Children.Add(updateStatus);
        diagnostics.Children.Add(SettingRow(I18n.T("desktop.settings.libraryConnection"), I18n.T("desktop.settings.libraryConnectionDesc"), Ui.AsyncButton(I18n.T("desktop.settings.reconnect"), model, model.RetryBackendAsync)));
        diagnostics.Children.Add(SettingRow(I18n.T("desktop.settings.diagnostics"), I18n.T("desktop.settings.diagnosticsDesc"), Ui.AsyncButton(I18n.T("settings.diagnostics.export"), model, ExportNativeDiagnosticsAsync)));
        diagnostics.Children.Add(Ui.Muted(I18n.T("desktop.settings.trayHint"), 12));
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
    private StackPanel SettingsSection(string title)
    {
        var panel = new StackPanel { Spacing = 0, Margin = new(0, 12, 0, 28) }; var heading = Ui.Heading(title, 19); heading.Margin = new(0, 0, 0, 12); panel.Children.Add(heading);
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
