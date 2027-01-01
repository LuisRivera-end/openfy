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
        if (resume) model.Engine.Toggle();
    }

    private async Task ListenToProfileAsync(string key, string video, int start, string? requestId = null)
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
                            PostSocial(new { v = 1, action = "previewProgress", token = key, id = requestId, start = from, elapsed });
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

    private WebView2? socialBrowser;
    private Grid? socialLayer;
    private Grid socialHost = null!;
    private AlbumTint? profileTint;
    private bool profileLight;
    private bool profileScrolled, profileCanPlay;
    private string profileHeading = "";
    private void ProfileAction(string command) =>
        PostSocial(new { v = 1, action = "profileAction", visit = socialVisit, command });
    private void UpdateProfileBar()
    {
        if (socialLayer == null || released) return;
        bool showing = socialOpen && profileTint != null;
        Grid.SetRow(socialLayer, showing ? 0 : 2);
        Grid.SetRowSpan(socialLayer, showing ? 3 : 1);
        Canvas.SetZIndex(socialLayer, showing ? 1 : 7);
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

    private void ReceiveProfileTint(JsonElement message)
    {
        if (!message.TryGetProperty("visit", out var visit) || visit.GetInt32() != socialVisit) return;
        static string? Hex(JsonElement m, string key) =>
            m.TryGetProperty(key, out var field) && field.GetString() is { Length: 7 } value &&
            value[0] == '#' && value.Skip(1).All(Uri.IsHexDigit) ? value : null;
        if (Hex(message, "background") is { } bg && Hex(message, "surface") is { } surface &&
            Hex(message, "muted") is { } muted && Hex(message, "edge") is { } edge)
            SetProfileTint(new(bg, surface, muted, edge), message.GetProperty("light").GetBoolean());
        else SetProfileTint(null);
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
    private bool SocialPageOpen => socialOpen && !friendsDrawer;
    private void SizeFriendsLayer()
    {
        if (socialLayer == null) return;
        bool narrow = socialOpen && friendsDrawer;
        socialLayer.HorizontalAlignment = narrow ? HorizontalAlignment.Right : HorizontalAlignment.Stretch;
        socialLayer.Width = !socialOpen ? 1 : narrow ? Math.Min(SocialContract.DrawerWidth, socialHost.ActualWidth) : double.NaN;
        socialLayer.Height = socialOpen ? double.NaN : 1;
        socialLayer.Margin = narrow && socialHost.ActualHeight >= 480 ? new Thickness(0, 0, 0, 94) : new Thickness(0);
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
        var button = Ui.Button("Amigos", () => { if (SocialPageOpen) ProfileAction("friends"); else if (socialOpen) CloseFriends(); else OpenFriends(); });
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
        socialVisit++;
        friendsDrawer = shortcut == null && source.Length == 0;
        SetProfileTint(null);
        profileShortcut = shortcut;
        socialSource = source;
        socialOpen = true;
        if (socialLayer != null && socialBrowser == null) ReleaseSocial();
        socialOpen = true;
        UpdateNavigation();
        if (socialLayer == null) _ = PrepareSocialAsync();
        else UpdateSocialVisibility();
    }

    private void CloseFriends()
    {
        if (profileAudioKey != "card") EndProfileAudio();
        socialOpen = false;
        socialSource = "";
        bool fromShortcut = profileShortcut != null;
        profileShortcut = null;
        UpdateSocialVisibility();
        UpdateNavigation();
        (fromShortcut ? profileButton : socialEntry)?.Focus(FocusState.Programmatic);
    }

    private async Task PrepareSocialAsync()
    {
        if (released || socialLayer != null) return;
        var layer = socialLayer = new Grid { Background = Ui.Brush(Ui.P.Bg) };
        Grid.SetRow(layer, 2);
        Canvas.SetZIndex(layer, 7);
        var waiting = new ProgressRing { IsActive = true, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        var view = socialBrowser = new WebView2 { DefaultBackgroundColor = Ui.Brush(Ui.P.Bg).Color };
        AutomationProperties.SetName(view, "Amigos");
        socialControl = model.SocialManual;
        layer.Children.Add(view);
        layer.Children.Add(waiting);
        UpdateSocialVisibility();
        socialHost.Children.Add(layer);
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
            core.Settings.AreHostObjectsAllowed = false;
            core.Settings.IsWebMessageEnabled = true;
            core.Settings.IsStatusBarEnabled = core.Settings.AreDefaultContextMenusEnabled = false;
            core.Settings.AreDefaultScriptDialogsEnabled = core.Settings.IsSwipeNavigationEnabled = core.Settings.AreDevToolsEnabled = false;
            core.Settings.IsGeneralAutofillEnabled = core.Settings.IsPasswordAutosaveEnabled = false;
            core.SetVirtualHostNameToFolderMapping(SocialContract.Host, folder, CoreWebView2HostResourceAccessKind.Deny);
            core.NavigationStarting += (_, e) => e.Cancel = e.Uri != SocialContract.Page || socialReady;
            core.NewWindowRequested += (_, e) => e.Handled = true;
            core.PermissionRequested += SocialPermission;
            // WinRT can give the event sender a different managed wrapper. Bind the event to
            // this exact control and keep both source checks at the message boundary.
            socialReceiver = (sender, args) => {
                if (socialBrowser == view && sender.Source == SocialContract.Page) ReceiveSocial(core, args);
            };
            core.WebMessageReceived += socialReceiver;
            core.NavigationCompleted += (_, result) => {
                if (!socialReady && result.IsSuccess && core.Source == SocialContract.Page) {
                    socialPhase += "/loaded";
                    core.PostWebMessageAsJson("{\"v\":1,\"action\":\"hello\"}");
                } else if (!result.IsSuccess) socialPhase = "navigation-" + result.WebErrorStatus;
            };
            core.ProcessFailed += (_, e) => {
                if (e.ProcessFailedKind is CoreWebView2ProcessFailedKind.BrowserProcessExited or CoreWebView2ProcessFailedKind.RenderProcessExited)
                    SocialFailed(view);
            };
            core.Navigate(SocialContract.Page);
            await Task.Delay(15_000);
            if (!socialReady) {
                if (App.CheckRun && socialCore == core)
                    socialPhase += " " + await core.ExecuteScriptAsync("[!!window.openfyReceiveSocial,!!window.chrome?.webview,!!window.crypto?.subtle,document.scripts.length,location.origin]");
                SocialFailed(view);
            }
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
        var layer = socialLayer;
        ReleaseSocialBrowser();
        layer.Children.Clear();
        var retry = new StackPanel { Spacing = 14, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
        retry.Children.Add(Ui.Text("No se pudo abrir Amigos.", 18, true));
        retry.Children.Add(Ui.Button("Reintentar", () => OpenFriends(socialSource, profileShortcut)));
        retry.Children.Add(Ui.Button("Cerrar", CloseFriends));
        layer.Children.Add(retry);
        SetSocialSummary([]);
    }

    private void PostSocial(object message)
    {
        if (socialCore == null || !socialReady || released) return;
        try { socialCore.PostWebMessageAsJson(JsonSerializer.Serialize(message, Contracts.Json)); }
        catch (Exception) { if (socialBrowser != null) SocialFailed(socialBrowser); }
    }

    private void UpdateSocialVisibility()
    {
        if (!model.MainWindowVisible) EndProfileAudio();
        if (!socialOpen || !model.MainWindowVisible) StopSocialRadio();
        if (socialLayer == null) return;
        // Keep a signed-in WebView alive for the account lease even while the panel is closed.
        SizeFriendsLayer();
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
        PostSocial(new {
            v = 1, action = "visibility", visible = socialOpen, foreground = model.MainWindowVisible,
            source = socialSource, shortcut = profileShortcut, visit = socialVisit, light = root.ActualTheme == ElementTheme.Light, process = SocialProcess,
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
            if (socialOpen && model.MainWindowVisible) PostSocial(new { v = 1, action = "near", value });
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
        string? id = null;
        void Reply(object? data = null, string? error = null)
        {
            if (sender == socialCore && SocialContract.Id(id)) PostSocial(new { v = 1, action = "reply", id, data, error });
        }
        try
        {
            socialPhase = "receive";
            string raw = args.TryGetWebMessageAsString();
            if (raw.Length > 8_388_608) return;
            var m = JsonSerializer.Deserialize<JsonElement>(raw);
            if (m.GetProperty("v").GetInt32() != 1) return;
            var action = m.GetProperty("action").GetString();
            if (!socialOpen && action is not ("status" or "ready" or "catalog" or "identity" or "portrait")) return;
            if (action is "catalog" or "save" or "export" or "preview" or "searchSongs")
            {
                id = m.GetProperty("id").GetString();
                if (!SocialContract.Id(id)) return;
            }
            switch (action)
            {
                case "ready":
                    socialPhase = "ready";
                    socialReady = true;
                    if (socialLayer?.Children.LastOrDefault() is ProgressRing ring) socialLayer.Children.Remove(ring);
                    UpdateSocialVisibility();
                    await SocialPlaybackAsync();
                    break;
                case "close":
                    CloseFriends();
                    break;
                case "near":
                    SetSocialRadio(m.GetProperty("token").GetString());
                    break;
                case "profileHeading":
                    if (m.GetProperty("visit").GetInt32() == socialVisit && profileTint != null) {
                        profileHeading = m.TryGetProperty("name", out var title) ? title.GetString() ?? "" : "";
                        profileCanPlay = m.TryGetProperty("canPlay", out var play) && play.GetBoolean();
                        profileScrolled = m.TryGetProperty("scrolled", out var small) && small.GetBoolean();
                        UpdateTopBarScrollState(profileScrolled);
                    }
                    break;
                case "drawer":
                    if (socialOpen && m.GetProperty("visit").GetInt32() == socialVisit &&
                        m.GetProperty("active").GetBoolean() != friendsDrawer)
                    {
                        friendsDrawer = !friendsDrawer;
                        UpdateSocialVisibility();
                        UpdateNavigation();
                    }
                    break;
                case "profileTheme":
                    ReceiveProfileTint(m);
                    break;
                case "identity":
                    SetProfileIdentity(m.Deserialize<SidebarIdentity>(Contracts.Json));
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
                    await ListenToProfileAsync(clipKey, m.GetProperty("videoId").GetString() ?? "", m.GetProperty("start").GetInt32(), id);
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
        if (socialCore != null) socialCore.PermissionRequested -= SocialPermission;
        socialReady = false;
        SetProfileTint(null);
        SetProfileIdentity(null);
        socialEvent++;
        socialLastPlayback = null;
        if (socialCore != null && socialReceiver != null) socialCore.WebMessageReceived -= socialReceiver;
        socialReceiver = null;
        socialCore = null;
        var view = socialBrowser;
        socialBrowser = null;
        view?.Close();
    }

    private void ReleaseSocial()
    {
        ReleaseSocialBrowser();
        if (socialLayer != null) socialHost.Children.Remove(socialLayer);
        socialLayer = null;
        EndProfileAudio(restore: false);
        socialOpen = false;
    }
}
