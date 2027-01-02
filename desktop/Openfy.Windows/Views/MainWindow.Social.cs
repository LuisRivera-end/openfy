using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;
using Openfy.Core;
using Openfy.Windows.Services;
using Openfy.Windows.ViewModels;
using Windows.Storage.Pickers;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    private CancellationTokenSource? profileAudio;
    private string? profileAudioKey;
    private bool resumeAfterClip;
    private Action<int?>? moveProfileClip;
    private long clipControl;
    private SongRow? clipEntry;

    private void EndProfileAudio(string? key = null, bool restore = true)
    {
        if (profileAudio == null || (key != null && key != profileAudioKey)) return;
        var audio = profileAudio;
        profileAudio = null;
        profileAudioKey = null;
        moveProfileClip = null;
        bool resume = restore && resumeAfterClip && !released && model.SocialManual == clipControl &&
            model.Current == clipEntry && !model.Playing;
        resumeAfterClip = false;
        clipEntry = null;
        audio.Cancel();
        paintProfileCard?.Invoke();
        PaintNativeAnthem();
        if (resume) model.Engine.Toggle();
    }

    private async Task ListenToProfileAsync(string key, string video, int start, string? requestId = null, bool native = false)
    {
        if (!model.MainWindowVisible || !SocialContract.Video(video) || !SocialContract.ValidCue(start))
            throw new IOException("No se puede reproducir el fragmento.");
        bool resume = resumeAfterClip || model.Playing;
        EndProfileAudio(restore: false);
        using var source = new CancellationTokenSource(TimeSpan.FromSeconds(50));
        profileAudio = source;
        profileAudioKey = key;
        resumeAfterClip = resume;
        clipEntry = model.Current;
        clipControl = model.SocialManual;
        paintProfileCard?.Invoke();
        PaintNativeAnthem();
        try
        {
            if (model.Playing) model.Engine.Pause();
            int? cue = start;
            int revision = 0;
            CancellationTokenSource? segment = null;
            var releasedCue = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            moveProfileClip = next => {
                source.CancelAfter(TimeSpan.FromSeconds(50));
                revision++;
                cue = next;
                segment?.Cancel();
                releasedCue.TrySetResult();
            };
            while (!source.IsCancellationRequested)
            {
                if (cue is not int from)
                {
                    releasedCue = new(TaskCreationOptions.RunContinuationsAsynchronously);
                    await releasedCue.Task.WaitAsync(source.Token);
                    continue;
                }
                int owned = revision;
                using var slice = CancellationTokenSource.CreateLinkedTokenSource(source.Token);
                segment = slice;
                try
                {
                    await model.RecapAudio.PlayProfileClipAsync(video, from, slice.Token, requestId == null ? null : elapsed => {
                        if (profileAudio == source && revision == owned)
                        {
                            var progress = new { v = 1, action = "previewProgress", token = key, id = requestId, start = from, elapsed };
                            if (native) PostSocial(progress);
                            else PostForm(progress);
                        }
                    });
                }
                catch (Exception) when (revision != owned) { }
                finally { segment = null; }
                if (revision == owned) break;
            }
        }
        catch (Exception) when (profileAudio != source) { }
        finally { if (profileAudio == source) EndProfileAudio(); }
    }

    private const string ShareShade = "#090B1280";
    private Grid? shareLayer;
    private Border? shareSheet;
    private TaskCompletionSource? formLoaded;
    private WebView2? socialBrowser;
    private Grid? socialLayer;
    private Grid socialHost = null!;
    private AlbumTint? profileTint;
    private bool profileLight;
    private bool profileScrolled, profileCanPlay;
    private string profileHeading = "";
    private void ProfileAction(string command)
    {
        if (command == "play") ToggleNativeAnthem();
        else FriendsCommand(command);
    }
    private void UpdateProfileBar()
    {
        if (socialLayer == null || released) return;
        ApplyWindowCaption();
        bool showing = socialOpen && profileTint != null;
        var page = savedPage?.Layer ?? socialLayer;
        Grid.SetRow(page, showing ? 0 : 2);
        Grid.SetRowSpan(page, showing ? 3 : 1);
        Canvas.SetZIndex(page, showing ? 1 : 7);
        if (!showing) { profileScrolled = profileCanPlay = false; profileHeading = ""; }
        UpdateTopBarGlassColors();
        UpdateTopBar();
        if (SocialPageOpen) UpdateTopBarScrollState(profileScrolled);
        else UpdateArtistTopBarOnScroll();
    }

    private void SetProfileTint(AlbumTint? tint, bool light = false)
    {
        if (profileTint == tint && profileLight == light) return;
        profileTint = tint;
        profileLight = light;
        if (!released) { UpdateFrameTint(); UpdateProfileBar(); }
    }

    private int socialVisit;
    private void NavigateFromSidebar(Action action)
    {
        if (socialOpen) CloseFriends();
        action();
    }
    private Button? socialEntry;
    private CoreWebView2? socialCore;
    private global::Windows.Foundation.TypedEventHandler<CoreWebView2, CoreWebView2WebMessageReceivedEventArgs>? socialReceiver;
    private bool socialOpen, socialReady, socialContentVisible;
    private bool friendsDrawer;
    private bool SocialPageOpen => socialOpen && (!friendsDrawer || savedPage != null);
    private double ShareHeightLimit => Math.Clamp(root.ActualHeight - 48, 140, 740);
    private void SizeFriendsLayer()
    {
        if (socialLayer == null) return;
        if (bannerArt != null) bannerArt.Height = Math.Clamp(socialHost.ActualWidth / 3, 208, 560);
        if (shareSheet != null && shareSheet.MaxHeight != ShareHeightLimit) {
            shareSheet.MaxHeight = ShareHeightLimit;
            PostForm(new { v = 1, action = "sheetLimit", height = ShareHeightLimit });
        }
        bool narrow = socialOpen && friendsDrawer;
        bool floating = narrow && Ui.IsClay && socialHost.ActualWidth >= SocialContract.DrawerWidth + 24;
        socialLayer.CornerRadius = !narrow || Ui.IsMinimal ? new(0) : floating ? new(ClayVisuals.ContainerRadius) : new(18, 0, 0, 18);
        socialLayer.BorderThickness = !narrow ? new(0) : Ui.IsMinimal ? new(1, 0, 0, 0) : floating ? new(2) : new(1, 1, 0, 1);
        socialLayer.BorderBrush = floating ? ClayVisuals.HighlightBorder() : drawerColors?.Hairline ?? Ui.Brush(Ui.P.Line);
        if (Ui.IsClay) {
            socialLayer.Shadow = floating ? socialLayer.Shadow ?? new Microsoft.UI.Xaml.Media.ThemeShadow() : null;
            socialLayer.Translation = new(0, 0, floating ? 24 : 0);
        }
        socialLayer.HorizontalAlignment = narrow ? HorizontalAlignment.Right : HorizontalAlignment.Stretch;
        socialLayer.Width = !socialOpen ? 1 : narrow ? Math.Min(SocialContract.DrawerWidth, socialHost.ActualWidth) : double.NaN;
        socialLayer.Height = socialOpen ? double.NaN : 1;
        socialLayer.Margin = new(0, floating ? 12 : 0, floating ? 12 : 0, narrow && !Ui.IsMinimal && socialHost.ActualHeight >= 480 ? 94 : 0);
    }
    private string socialSource = "";
    private string[] socialSummary = [];
    private long socialControl;
    private int socialEvent;
    private string? socialLastPlayback;
    private string socialPhase = "initial";
    private SocialBluetooth? socialRadio;

    private Button FriendsButton()
    {
        var button = Ui.Button("Amigos", () => { if (!socialOpen) OpenFriends(); else if (friendsDrawer) DismissFriendsPanel(); else ProfileAction("friends"); });
        button.MinWidth = button.Width = button.Height = button.MinHeight = 38;
        button.Padding = new(0);
        button.CornerRadius = new(19);
        button.Content = new SymbolIcon(Symbol.People) { Foreground = frameWhite };
        AutomationProperties.SetName(button, "Amigos");
        AutomationProperties.SetAutomationId(button, "social.open");
        ToolTipService.SetToolTip(button, "Amigos");
        return socialEntry = button;
    }

    public void OpenSocialLink(string link)
    {
        if (SocialContract.Link(link)) OpenFriends(link);
    }

    private void OpenFriends(string source = "", string? shortcut = null)
    {
        if (released) return;
        profileCard?.Hide();
        RemoveDrawer();
        socialVisit++;
        friendsDrawer = source.Length == 0 && (shortcut == null || !model.SocialSigned);
        SetProfileTint(null);
        profileShortcut = shortcut;
        socialSource = source;
        socialOpen = true;
        ResetFriendsView();
        EnsureFriendsLayer();
        if (!migrating) socialLayer!.Children.Add(new ProgressRing { IsActive = true, Width = 32, Height = 32 });
        UpdateNavigation();
        UpdateSocialVisibility();
        StartFriends();
    }

    private void CloseFriends() => CloseFriends(true);
    private void CloseFriends(bool restoreFocus)
    {
        if (profileAudioKey != "card") EndProfileAudio();
        socialOpen = false;
        socialSource = "";
        bool fromShortcut = profileShortcut != null;
        profileShortcut = null;
        ResetFriendsView();
        UpdateSocialVisibility();
        UpdateNavigation();
        if (restoreFocus) (fromShortcut ? profileButton : socialEntry)?.Focus(FocusState.Programmatic);
    }

    private void EnsureFriendsLayer()
    {
        if (socialLayer != null) return;
        var layer = socialLayer = new Grid { Background = Ui.Brush(Ui.P.Bg) };
        Grid.SetRow(layer, 2);
        Canvas.SetZIndex(layer, 7);
        socialHost.Children.Add(layer);
    }

    private async Task PrepareSocialAsync()
    {
        if (released || socialBrowser != null) return;
        EnsureFriendsLayer();
        var layer = socialLayer!;
        var waiting = new ProgressRing { IsActive = true, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        var view = socialBrowser = new WebView2 { DefaultBackgroundColor = drawerColors?.Top.Color ?? Ui.Brush(Ui.P.Bg).Color };
        AutomationProperties.SetName(view, "Amigos");
        if (friendsRoute == "share") {
            // Keep the profile intact. Only the sheet needs a browser, the scrim covers the entire client area.
            var dim = new Border { Background = Ui.Brush(ShareShade) };
            dim.Tapped += (_, _) => FriendsCommand("back");
            var surface = Ui.Brush(profilePalette?["--of-surface"] ?? Ui.P.Surface);
            view.DefaultBackgroundColor = surface.Color;
            shareSheet = new Border { CornerRadius = new(Ui.IsMinimal ? 4 : Ui.IsClay ? ClayVisuals.ContainerRadius : 20), MaxWidth = 620, MaxHeight = ShareHeightLimit,
                Margin = new(24), VerticalAlignment = VerticalAlignment.Center, Child = view, Background = surface,
                Opacity = 0, Shadow = new Microsoft.UI.Xaml.Media.ThemeShadow(), Translation = new(0, 0, 32) };
            view.Height = 320;
            shareLayer = new Grid { Children = { dim, waiting, shareSheet }, TabFocusNavigation = Microsoft.UI.Xaml.Input.KeyboardNavigationMode.Cycle };
            Grid.SetRowSpan(shareLayer, Math.Max(1, root.RowDefinitions.Count));
            Canvas.SetZIndex(shareLayer, 60);
            root.Children.Add(shareLayer);
            ApplyWindowCaption();
        }
        else {
            layer.Children.Add(view);
            layer.Children.Add(waiting);
        }
        UpdateSocialVisibility();
        try
        {
            string folder = Path.Combine(AppContext.BaseDirectory, "Assets", "Social");
            if (!File.Exists(Path.Combine(folder, "index.html"))) throw new FileNotFoundException();
            var environment = await CoreWebView2Environment.CreateWithOptionsAsync(null,
                Path.Combine(MainViewModel.StateDirectory(), "social-webview"), null);
            if (released || socialBrowser != view) return;
            await view.EnsureCoreWebView2Async(environment);
            if (released || socialBrowser != view) return;
            var core = socialCore = view.CoreWebView2;
            socialPhase = "created";
            core.Settings.AreBrowserAcceleratorKeysEnabled = false;
            core.Settings.AreHostObjectsAllowed = false;
            core.Settings.IsWebMessageEnabled = true;
            core.Settings.IsStatusBarEnabled = core.Settings.AreDefaultContextMenusEnabled = false;
            core.Settings.AreDefaultScriptDialogsEnabled = core.Settings.IsSwipeNavigationEnabled = core.Settings.AreDevToolsEnabled = false;
            core.Settings.IsGeneralAutofillEnabled = core.Settings.IsPasswordAutosaveEnabled = false;
            core.SetVirtualHostNameToFolderMapping(SocialContract.Host, folder, CoreWebView2HostResourceAccessKind.Deny);
            core.NavigationStarting += (_, e) => e.Cancel = e.Uri != SocialContract.Page || formReady;
            core.NewWindowRequested += (_, e) => e.Handled = true;
            core.PermissionRequested += SocialPermission;
            // WinRT can give the event sender a different managed wrapper. Bind the event to
            // this exact control and keep both source checks at the message boundary.
            socialReceiver = (sender, args) => {
                if (socialBrowser == view && sender.Source == SocialContract.Page) ReceiveSocial(core, args);
            };
            core.WebMessageReceived += socialReceiver;
            core.NavigationCompleted += (_, result) => {
                if (!formReady && result.IsSuccess && core.Source == SocialContract.Page) {
                    socialPhase += "/loaded";
                    core.PostWebMessageAsJson("{\"v\":1,\"action\":\"hello\"}");
                } else if (!result.IsSuccess) socialPhase = "navigation-" + result.WebErrorStatus;
            };
            core.ProcessFailed += (_, e) => {
                if (e.ProcessFailedKind is CoreWebView2ProcessFailedKind.BrowserProcessExited or CoreWebView2ProcessFailedKind.RenderProcessExited)
                    SocialFailed(view);
            };
            var loaded = formLoaded = new(TaskCreationOptions.RunContinuationsAsynchronously);
            core.Navigate(SocialContract.Page);
            await loaded.Task.WaitAsync(TimeSpan.FromSeconds(15));
        }
        catch (Exception ex) { socialPhase = ex.GetType().Name + "/" + ex.HResult; SocialFailed(view); }
    }

    private async void SocialPermission(CoreWebView2 sender, CoreWebView2PermissionRequestedEventArgs args)
    {
        args.State = CoreWebView2PermissionState.Deny;
        if (args.PermissionKind != CoreWebView2PermissionKind.Camera || !CameraAvailable()) return;
        using var deferral = args.GetDeferral();
        try
        {
            args.SavesInProfile = false;
            var dialog = new ContentDialog
            {
                XamlRoot = root.XamlRoot, RequestedTheme = root.ActualTheme,
                Title = "Permitir la cámara para esta invitación",
                Content = "Openfy leerá el QR en este equipo. La cámara se detendrá al cerrar el lector.",
                PrimaryButtonText = "Permitir esta vez", CloseButtonText = "Cancelar",
                DefaultButton = ContentDialogButton.Close
            };
            if (await dialog.ShowAsync() == ContentDialogResult.Primary && CameraAvailable())
                args.State = CoreWebView2PermissionState.Allow;
        }
        catch (Exception) { /* Closing the window or a competing dialog leaves permission denied. */ }
        bool CameraAvailable() => !released && socialOpen && model.MainWindowVisible && socialCore == sender &&
            sender.Source == SocialContract.Page && Uri.TryCreate(args.Uri, UriKind.Absolute, out var uri) &&
            uri.Scheme == "https" && uri.IsDefaultPort && uri.Host == SocialContract.Host;
    }

    private void SocialFailed(WebView2 view)
    {
        if (released || socialBrowser != view || socialLayer == null) return;
        FriendsFailure();
    }

    private void PostForm(object message)
    {
        if (socialCore == null || !formReady || released) return;
        try { socialCore.PostWebMessageAsJson(JsonSerializer.Serialize(message, Contracts.Json)); }
        catch (Exception) { if (socialBrowser != null) SocialFailed(socialBrowser); }
    }

    private void UpdateSocialVisibility()
    {
        if (!model.MainWindowVisible) EndProfileAudio();
        if (!socialOpen || !model.MainWindowVisible) { StopSocialRadio(); closeScanner?.Invoke(); }
        SetBannerActivity();
        if (socialReady) PostSocial(new { action = "visibility", visible = socialOpen, visit = socialVisit,
            target = profileShortcut, value = socialSource, foreground = model.MainWindowVisible });
        if (socialLayer == null) return;
        SizeFriendsLayer();
        socialLayer.Visibility = socialOpen || migrating ? Visibility.Visible : Visibility.Collapsed;
        socialLayer.Opacity = socialOpen ? 1 : 0;
        // Foreground changes only affect the bridge. Keep the underlying page and scroll position intact.
        if (socialContentVisible != SocialPageOpen)
        {
            socialContentVisible = SocialPageOpen;
            if (socialContentVisible)
            {
                pageScroll.Visibility = searchSurface.Visibility = Visibility.Collapsed;
                if (pageWash != null) pageWash.Visibility = Visibility.Collapsed;
                artistMediaLayer.Visibility = Visibility.Collapsed;
            }
            else
            {
                profileTint = null;
                profileLight = false;
                UpdateSearchSurface();
                if (pageWash != null) pageWash.Visibility = Visibility.Visible;
                UpdatePageWash();
            }
            UpdateFrameTint();
            UpdateProfileBar();
        }
        socialLayer.IsHitTestVisible = socialOpen;
        if (socialBrowser != null) socialBrowser.IsTabStop = socialOpen;
        if (!migrating) SendFormAppearance();
    }

    private void SendFormAppearance()
    {
        PostForm(new {
            v = 1, action = "visibility", target = friendsRoute, height = ShareHeightLimit, visible = socialOpen, foreground = model.MainWindowVisible,
            source = socialSource, shortcut = profileShortcut, visit = socialVisit, process = SocialProcess,
            theme = ThemeStartup.Theme,
            light = shareLayer != null || drawerColors != null ? profileLight : root.ActualTheme == ElementTheme.Light,
            profile = drawerColors != null && profilePalette != null ? new Dictionary<string, string>(profilePalette) {
                ["--of-surface"] = profilePalette["--of-top"], ["--of-drawer-end"] = profilePalette["--of-bg"],
                ["--of-accent"] = profilePalette["--text"], ["--of-ink"] = profilePalette["--of-bg"]
            } : shareLayer != null ? profilePalette : null,
            palette = new Dictionary<string, string> {
                ["bg"] = Ui.P.Bg, ["text"] = Ui.P.Text, ["surface"] = Ui.P.Surface, ["raised"] = Ui.P.Raised,
                ["accent"] = Ui.P.Accent, ["text-muted"] = Ui.P.TextMuted, ["on-accent"] = Ui.P.OnAccent
            }
        });
    }

    private static readonly string SocialProcess = Guid.NewGuid().ToString("N");

    private void StopSocialRadio()
    {
        socialRadio?.Dispose();
        socialRadio = null;
    }

    private void SetSocialRadio(string? token)
    {
        StopSocialRadio();
        if (released || !socialReady || !socialOpen || !model.MainWindowVisible || !SocialContract.Id(token)) return;
        var radio = new SocialBluetooth(DispatcherQueue, value =>
        {
            if (!socialOpen || !model.MainWindowVisible) return;
            PostForm(new { v = 1, action = "near", value });
            PostSocial(new { action = "near", value, visit = socialVisit });
        });
        socialRadio = radio;
        _ = radio.StartAsync(token!);
    }

    private void SocialChanged(string? name)
    {
        if (profileAudio != null && (name == nameof(model.Playing) && model.Playing ||
            name == nameof(model.Current) && model.Current != clipEntry || name == nameof(model.SocialManual) && model.SocialManual != clipControl))
            EndProfileAudio(restore: false);
        if (!socialReady) return;
        if (name == nameof(model.Library)) PostSocial(new { v = 1, action = "changed" });
        else if (name == nameof(model.SocialPlaylistEdit)) PostSocial(new { v = 1, action = "changed", edited = model.SocialPlaylistEdit });
        else if (name == nameof(model.MainWindowVisible)) UpdateSocialVisibility();
        else if (name is nameof(model.Playing) or nameof(model.Current) or nameof(model.SocialManual)) _ = SocialPlaybackAsync();
    }

    private async Task SocialPlaybackAsync()
    {
        int next = ++socialEvent;
        await Task.Delay(130);
        if (released || !socialReady || next != socialEvent) return;
        var entry = model.Current?.Entry;
        var song = SocialContract.Playback(entry);
        var key = (song?.VideoId ?? "") + ":" + entry?.QueueId + ":" + model.Playing;
        bool manual = model.SocialManual != socialControl;
        if (key == socialLastPlayback && !manual) return;
        socialLastPlayback = key;
        socialControl = model.SocialManual;
        PostSocial(new { v = 1, action = "playback", song, playing = model.Playing, position = model.Position, manual, @event = entry?.QueueId });
    }

    private void SetSocialSummary(string[] summary)
    {
        if (socialSummary.SequenceEqual(summary)) return;
        socialSummary = summary;
        if (!released && model.Page == "home") BuildCatalog();
    }

    private async void ReceiveSocial(CoreWebView2 sender, CoreWebView2WebMessageReceivedEventArgs args)
    {
        if (released || sender != socialCore || args.Source != SocialContract.Page || sender.Source != SocialContract.Page) {
            socialPhase = "unexpected-origin";
            return;
        }
        try
        {
            string raw = args.TryGetWebMessageAsString();
            if (raw.Length > 48 * 1024 * 1024) return;
            var m = JsonSerializer.Deserialize<JsonElement>(raw);
            if (m.GetProperty("v").GetInt32() != 1) return;
            var action = m.GetProperty("action").GetString();
            if (action == "ready") {
                if (formReady) return;
                formReady = true;
                formLoaded?.TrySetResult();
                if (socialLayer?.Children.LastOrDefault() is ProgressRing ring) socialLayer.Children.Remove(ring);
                if (migrating) PostForm(new { action = "migrate" });
                else UpdateSocialVisibility();
                return;
            }
            if (migrating) { await ImportFriendsAsync(m); return; }
            if (!socialOpen || !CurrentVisit(m) || m.GetProperty("target").GetString() != friendsRoute) return;
            if (action == "shortcut" && shareLayer == null && recapOverlay == null &&
                Microsoft.UI.Xaml.Media.VisualTreeHelper.GetOpenPopupsForXamlRoot(root.XamlRoot).Count == 0) {
                var key = m.GetProperty("key").GetString();
                if (key is { Length: > 0 and <= 16 } && Shortcuts.Command(new(key,
                    m.GetProperty("ctrl").GetBoolean(), m.GetProperty("shift").GetBoolean(),
                    m.GetProperty("alt").GetBoolean())) is { } command) Run(command);
                return;
            }
            if (action == "sheetHeight" && friendsRoute == "share" && shareSheet != null && socialBrowser != null) {
                var height = Math.Clamp(m.GetProperty("height").GetDouble(), 140, 740);
                socialBrowser.Height = Math.Min(height, ShareHeightLimit);
                if (shareSheet.Opacity == 0) {
                    if (shareLayer?.Children.OfType<ProgressRing>().FirstOrDefault() is { } spinner) shareLayer.Children.Remove(spinner);
                    shareSheet.Opacity = 1;
                    socialBrowser.Focus(FocusState.Programmatic);
                }
                return;
            }
            if (action is "call" or "formReady" or "watch") { PostSocial(m); return; }
            if (action == "navigate") { FriendsCommand(m.GetProperty("command").GetString()!, m.GetProperty("value").GetString() ?? ""); return; }
            if (action is "close" or "near" or "catalog" or "save" or "export" or "searchSongs" or "preview" or "scrubPreview" or "stopPreview" or "play" or "external")
                await HandleSocialAsync(m, sender);
        }
        catch (Exception ex) { socialPhase = "form-" + ex.GetType().Name; }
    }

    private async Task HandleSocialAsync(JsonElement m, CoreWebView2? sender = null)
    {
        var channel = friendsChannel;
        string? id = null;
        void Reply(object? data = null, string? error = null)
        {
            if (!SocialContract.Id(id)) return;
            var packet = new { v = 1, action = "reply", id, data, error };
            if (sender == null) channel?.Send(packet);
            else if (sender == socialCore) PostForm(packet);
        }
        try
        {
            var action = m.GetProperty("action").GetString();
            if (action is "record" or "catalog" or "save" or "export" or "copy" or "preview" or "searchSongs")
            {
                id = m.GetProperty("id").GetString();
                if (!SocialContract.Id(id)) return;
            }
            switch (action)
            {
                case "record":
                    m.TryGetProperty("value", out var value);
                    Reply(await friendsStore.AccessAsync(m.GetProperty("op").GetString()!, m.GetProperty("name").GetString()!, value));
                    break;
                case "ready":
                    startingFriends = false;
                    socialReady = true;
                    socialPhase = "ready";
                    UpdateSocialVisibility();
                    await SocialPlaybackAsync();
                    break;
                case "failed": FriendsFailure(); break;
                case "view":
                    if (socialOpen && CurrentVisit(m)) RenderFriends(m);
                    break;
                case "form":
                    if (socialOpen && CurrentVisit(m)) ApplyForm(m.Deserialize<FormView>(Contracts.Json)!);
                    break;
                case "pick":
                    if (socialOpen && CurrentVisit(m)) await PickFormMediaAsync(m.GetProperty("kind").GetString() == "banner");
                    break;
                case "answer": case "formState":
                    if (socialOpen && CurrentVisit(m)) PostForm(m);
                    break;
                case "media": case "palette": case "anthem":
                    if (socialOpen && CurrentVisit(m) && model.MainWindowVisible) await NativeMediaAsync(m);
                    break;
                case "close":
                    DismissFriendsPanel();
                    break;
                case "near":
                    // A form that closes stops the radio after its visit has ended.
                    SetSocialRadio(CurrentVisit(m) ? m.GetProperty("token").GetString() : null);
                    break;
                case "scan":
                    if (socialOpen && CurrentVisit(m) && model.MainWindowVisible) await ScanInvitationAsync();
                    break;
                case "decoded":
                    if (m.GetProperty("id").GetString() == decodeId) decoding?.TrySetResult(m.GetProperty("text").GetString() ?? "");
                    break;
                case "copy":
                    if (!socialOpen || !CurrentVisit(m)) throw new InvalidOperationException();
                    var copied = new global::Windows.ApplicationModel.DataTransfer.DataPackage();
                    copied.SetText(m.GetProperty("text").GetString() ?? "");
                    global::Windows.ApplicationModel.DataTransfer.Clipboard.SetContent(copied);
                    Reply();
                    break;
                case "identity":
                    SetProfileIdentity(m.Deserialize<SidebarIdentity>(Contracts.Json));
                    break;
                case "cardPalette":
                    if (sidebarIdentity is { Banner: not null } me && m.GetProperty("owner").GetString() == me.Owner &&
                        m.GetProperty("id").GetString() == me.Banner) {
                        profileCoverTheme = m.GetProperty("theme").Deserialize<Dictionary<string, string>>();
                        paintProfileCard?.Invoke();
                    }
                    break;
                case "portrait":
                    await ReceivePortraitAsync(m);
                    break;
                case "status":
                    var signed = m.GetProperty("signed").GetBoolean();
                    model.ApplySocialStatus(signed, m.GetProperty("private").GetBoolean(), m.GetProperty("enabled").GetBoolean(),
                        m.GetProperty("expires").GetInt64(), m.GetProperty("epoch").GetInt64());
                    if (!signed) SetProfileIdentity(null);
                    paintProfileShortcut?.Invoke();
                    if (signed && !File.Exists(MainViewModel.SocialFlag)) File.WriteAllText(MainViewModel.SocialFlag, "1");
                    if (!signed && File.Exists(MainViewModel.SocialFlag)) File.Delete(MainViewModel.SocialFlag);
                    SetSocialSummary(signed ? m.GetProperty("summary").EnumerateArray().Take(4)
                        .Select(x => x.GetString() ?? "").Where(x => x.Length is > 0 and <= 520).ToArray() : []);
                    break;
                case "catalog":
                    Reply(SocialContract.Filter(LibraryBackup.From(model.Library)));
                    break;
                case "save":
                    var backup = SocialContract.Filter(m.GetProperty("library").Deserialize<LibraryBackup>(Contracts.Json)!);
                    await model.Api.SendAsync<JsonElement>("api/library-backup", HttpMethod.Post, backup);
                    await model.RefreshAsync();
                    Reply();
                    break;
                case "export":
                    var library = SocialContract.Filter(m.GetProperty("library").Deserialize<LibraryBackup>(Contracts.Json)!);
                    var picker = new FileSavePicker { SuggestedFileName = "Openfy-biblioteca" };
                    picker.FileTypeChoices.Add("JSON", new[] { ".json" });
                    WinRT.Interop.InitializeWithWindow.Initialize(picker, WindowsIntegration.Handle(this));
                    var file = await picker.PickSaveFileAsync();
                    if (file == null) { Reply(error: "Se canceló la exportación. Tu cuenta se conserva."); break; }
                    await File.WriteAllTextAsync(file.Path, JsonSerializer.Serialize(new { version = 1, library }, Contracts.Json));
                    Reply();
                    break;
                case "searchSongs":
                    string q = m.GetProperty("query").GetString()?.Trim() ?? "";
                    string? cursor = m.TryGetProperty("cursor", out var more) ? more.GetString() : null;
                    if (q.Length is < 2 or > 120 || cursor?.Length > 8192) throw new ArgumentException();
                    string request = "api/music/search?q=" + Uri.EscapeDataString(q) +
                        (cursor == null ? "" : "&cursor=" + Uri.EscapeDataString(cursor));
                    Reply(await model.Api.GetAsync<SongPage>(request));
                    break;
                case "preview":
                    string clipKey = m.GetProperty("token").GetString() ?? "";
                    if (!SocialContract.Id(clipKey)) throw new ArgumentException();
                    await ListenToProfileAsync(clipKey, m.GetProperty("videoId").GetString() ?? "", m.GetProperty("start").GetInt32(), id, native: sender == null);
                    Reply();
                    break;
                case "scrubPreview":
                    string? token = m.GetProperty("token").GetString();
                    if (token != profileAudioKey || !SocialContract.Id(token)) break;
                    int? cue = m.TryGetProperty("start", out var requested) ? requested.GetInt32() : null;
                    if (cue == null || SocialContract.ValidCue(cue.Value)) moveProfileClip?.Invoke(cue);
                    break;
                case "stopPreview":
                    string stopKey = m.GetProperty("token").GetString() ?? "";
                    if (SocialContract.Id(stopKey)) EndProfileAudio(stopKey);
                    break;
                case "play":
                    if (!socialOpen || !CurrentVisit(m)) return;
                    EndProfileAudio(restore: false);
                    var songs = m.GetProperty("songs").Deserialize<YouTubeSong[]>(Contracts.Json);
                    int start = m.GetProperty("start").GetInt32();
                    if (songs == null || songs.Length > 5000 || start < 0 || start >= songs.Length || !songs.All(SocialContract.Valid)) break;
                    var rows = songs.Select(s => new SongRow(new PlaybackEntry("youtube", Song: s), s.Title,
                        string.Join(", ", s.Artists), s.Album ?? "", s.Duration ?? 0, s.Artwork)).ToArray();
                    await model.RunAsync(() => model.PlayAsync(rows[start], rows));
                    break;
                case "external":
                    var url = m.GetProperty("url").GetString() ?? "";
                    if (SocialContract.Google(url)) await global::Windows.System.Launcher.LaunchUriAsync(new Uri(url));
                    break;
            }
        }
        catch (Exception ex) { socialPhase = "receive-" + ex.GetType().Name; Reply(error: "No se pudo completar la operación en este equipo."); }
    }

    private void ReleaseSocialBrowser()
    {
        StopSocialRadio();
        closeScanner?.Invoke();
        if (shareLayer != null && nativeForm?.Route == "share") { nativeForm.Close(); nativeForm = null; }
        if (socialCore != null) socialCore.PermissionRequested -= SocialPermission;
        formLoaded?.TrySetResult();
        formLoaded = null;
        formReady = false;
        if (socialCore != null && socialReceiver != null) socialCore.WebMessageReceived -= socialReceiver;
        socialReceiver = null;
        socialCore = null;
        var view = socialBrowser;
        socialBrowser = null;
        if (shareLayer != null) {
            if (shareSheet != null) shareSheet.Child = null;
            root.Children.Remove(shareLayer);
            shareLayer = null;
            shareSheet = null;
            shareColors = null;
            if (!released) ApplyWindowCaption();
        }
        if (view != null) {
            socialLayer?.Children.Remove(view);
            view.Close();
        }
    }

    private void ReleaseSocial()
    {
        if (friendsChannel != null && friendsReceiver != null) {
            friendsChannel.Send(new { action = "visibility", visible = false, visit = socialVisit, foreground = model.MainWindowVisible });
            friendsChannel.Message -= friendsReceiver;
        }
        ResetFriendsView();
        if (socialLayer != null) socialHost.Children.Remove(socialLayer);
        socialLayer = null;
        EndProfileAudio(restore: false);
        socialOpen = false;
    }
}
