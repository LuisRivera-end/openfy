using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Openfy.Core;
using Openfy.Windows.Services;
using Openfy.Windows.ViewModels;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    private readonly FriendsStore friendsStore = new(MainViewModel.StateDirectory());
    private FriendsChannel? friendsChannel;
    private Action<JsonElement>? friendsReceiver;
    private bool migrating, formReady, startingFriends, migratedForCheck;
    private string friendsRoute = "";
    private ScrollViewer? friendsScroll;
    private TextBox? friendsSearch;
    private FriendsView? friendsView;
    private sealed record FriendsView(string Route, string Base, string List, string Query, string? Owner, bool Searched, bool Signed, bool Returning,
        bool Lost, string Error, string Notice, bool Pending, int Minutes, bool Paused, bool Locked, bool Sync,
        bool Cached, int Incoming, bool Moderator, bool Form, bool Native, Person[] Rows, Person? Profile);
    private sealed record Person(string Id, string Name, string Handle, string Visibility, string? Avatar, bool Online,
        Relation Rel, YouTubeSong? Now, YouTubeSong? Last, string? Banner, int Frames, Mood? Mood, string? Bio,
        YouTubeSong? Anthem, int Start, int FollowerCount, int FollowingCount, string? Link, Dictionary<string,string>? Theme, SharedList[]? Lists);
    private sealed record Relation(bool Self, bool Follower, bool Follows, bool Requested, bool Approved, bool Friend);
    private sealed record Mood(string Color, string Effect, double Speed, int Intensity);
    private sealed record SharedList(string Id, string Name, int Count, string Link, string? FirstVideo);

    private void AttachFriends()
    {
        void Connected() => DispatcherQueue.TryEnqueue(() => {
            if (released || model.Host.Friends == friendsChannel) return;
            ResetFriendsView();
            socialReady = startingFriends = false;
            socialLastPlayback = null;
            SetProfileIdentity(null);
            SetSocialSummary([]);
            if (model.SocialSigned || socialOpen) StartFriends();
        });
        Subscribe(() => model.Host.Reconnected += Connected, () => model.Host.Reconnected -= Connected);
        root.Loaded += (_, _) => { if (model.SocialSigned) StartFriends(); };
    }

    private void StartFriends()
    {
        if (released || socialReady || startingFriends || migrating || model.Host.Friends is not { } channel) return;
        if (friendsChannel != null && friendsReceiver != null) friendsChannel.Message -= friendsReceiver;
        friendsChannel = channel;
        friendsReceiver = message => DispatcherQueue.TryEnqueue(() => {
            if (!released && channel == friendsChannel) _ = HandleSocialAsync(message);
        });
        channel.Message += friendsReceiver;
        socialControl = model.SocialManual;
        var state = MainViewModel.StateDirectory();
        if (!File.Exists(friendsStore.Marker)) {
            if (Directory.Exists(Path.Combine(state, "social-webview"))) {
                if (Environment.GetCommandLineArgs().Contains("--social-check")) migratedForCheck = true;
                migrating = true;
                _ = PrepareSocialAsync();
                return;
            }
            Directory.CreateDirectory(Path.GetDirectoryName(friendsStore.Marker)!);
            File.WriteAllText(friendsStore.Marker, "1");
        }
        var args = Environment.GetCommandLineArgs();
        int index = Array.IndexOf(args, "--social-test-port");
        var origin = App.CheckRun && index > 0 && index + 1 < args.Length && int.TryParse(args[index + 1], out int port)
            && port is >= 1024 and <= 65535 ? "http://127.0.0.1:" + port : null;
        startingFriends = true;
        PostSocial(new { action = "init", process = SocialProcess, foreground = model.MainWindowVisible,
            reduced = !WindowsIntegration.AnimationsEnabled, origin, forms = NativeForms });
    }

    private async Task ImportFriendsAsync(JsonElement m)
    {
        try
        {
            switch (m.GetProperty("action").GetString()) {
                case "import":
                    var browser = socialBrowser;
                    var key = m.GetProperty("name").GetString()!;
                    if (key is not ("active-session" or "library-owner") && !key.StartsWith("account:") &&
                        !key.StartsWith("unlock:") && !key.StartsWith("pending:")) throw new InvalidDataException();
                    await friendsStore.AccessAsync("write", key, m.GetProperty("value"));
                    if (migrating && browser == socialBrowser)
                        PostForm(new { action = "reply", id = m.GetProperty("id").GetString() });
                    break;
                case "imported":
                    Directory.CreateDirectory(Path.GetDirectoryName(friendsStore.Marker)!);
                    File.WriteAllText(friendsStore.Marker, "1");
                    migrating = false;
                    ResetFriendsView();
                    StartFriends();
                    break;
                case "migrationError": FriendsFailure(); break;
            }
        }
        catch (Exception) { FriendsFailure(); }
    }

    private void FriendsFailure()
    {
        migrating = startingFriends = socialReady = false;
        ResetFriendsView();
        SetSocialSummary([]);
        if (model.SocialSigned) model.ApplySocialStatus(true, true, false, 0, 0);
        if (!socialOpen || released || socialLayer == null) return;
        var retry = new StackPanel { Spacing = 14, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
        retry.Children.Add(Ui.Text("No se pudo abrir Amigos.", 18, true));
        retry.Children.Add(Ui.Button("Reintentar", () => OpenFriends(socialSource, profileShortcut)));
        retry.Children.Add(Ui.Button("Cerrar", CloseFriends));
        socialLayer.Children.Add(retry);
    }
    private bool CurrentVisit(JsonElement m) => m.TryGetProperty("visit", out var v) && v.GetInt32() == socialVisit;
    private void PostSocial(object message)
    {
        if (!released && friendsChannel?.Send(message) == false) FriendsFailure();
    }
    private void FriendsCommand(string target, string value = "") =>
        PostSocial(new { action = "command", target, value, visit = socialVisit });

    // A side panel owns its own visual tree. Keep the page attached so media, drafts and scroll survive.
    private sealed record SocialPage(Grid Layer, FriendsView State, ScrollViewer? Scroll, Control? Focus,
        WebView2? Browser, NativeForm? Form, Microsoft.Web.WebView2.Core.CoreWebView2? Core,
        global::Windows.Foundation.TypedEventHandler<Microsoft.Web.WebView2.Core.CoreWebView2, Microsoft.Web.WebView2.Core.CoreWebView2WebMessageReceivedEventArgs>? Receiver);
    private SocialPage? savedPage;
    private Border? drawerDismissArea;
    private ProfileBrushes? drawerColors;

    private void ApplyDrawerPalette()
    {
        if (savedPage == null || profilePalette == null || socialLayer == null) return;
        drawerColors ??= new ProfileBrushes();
        drawerColors.Apply(new(profilePalette) {
            ["--of-accent"] = profilePalette["--text"], ["--of-ink"] = profilePalette["--of-bg"]
        });
        socialLayer.Background = PlaybackGlassEnabled ? sidePanelGlass : drawerColors.Panel;
        socialLayer.BorderBrush = drawerColors.Hairline;
        socialLayer.RequestedTheme = profileLight ? ElementTheme.Light : ElementTheme.Dark;
        if (formReady) SendFormAppearance();
    }
    private double profileOffset;
    private string? offsetOwner;

    private void ShowDrawerOverPage()
    {
        if (socialLayer == null || friendsView == null || savedPage != null) return;
        savedPage = new(socialLayer, friendsView, friendsScroll,
            Microsoft.UI.Xaml.Input.FocusManager.GetFocusedElement(root.XamlRoot) as Control,
            socialBrowser, nativeForm, socialCore, socialReceiver);
        if (friendsRoute is "playlist" or "collection") PostForm(new { action = "suspendPage" });
        socialLayer.IsHitTestVisible = false;
        drawerDismissArea = new Border { Background = Ui.Brush("#00000000") };
        drawerDismissArea.Tapped += (_, _) => DismissFriendsPanel();
        Grid.SetRow(drawerDismissArea, 2);
        Canvas.SetZIndex(drawerDismissArea, 7);
        socialHost.Children.Add(drawerDismissArea);
        if (socialBrowser != null) socialBrowser.IsTabStop = false;
        socialBrowser = null;
        nativeForm = null;
        socialCore = null;
        socialReceiver = null;
        formLoaded = null;
        formReady = false;
        socialLayer = null;
        friendsScroll = null;
        EnsureFriendsLayer();
        ApplyDrawerPalette();
    }

    private void RemoveDrawer()
    {
        if (savedPage is not { } page) return;
        ReleaseSocialBrowser();
        ClearFriendsContent();
        socialHost.Children.Remove(socialLayer!);
        if (drawerDismissArea != null) socialHost.Children.Remove(drawerDismissArea);
        drawerDismissArea = null;
        drawerColors = null;
        savedPage = null;
        socialLayer = page.Layer;
        socialLayer.IsHitTestVisible = true;
        friendsScroll = page.Scroll;
        friendsView = page.State;
        friendsRoute = page.State.Route;
        friendsDrawer = false;
        socialBrowser = page.Browser;
        nativeForm = page.Form;
        socialCore = page.Core;
        socialReceiver = page.Receiver;
        formReady = socialCore != null;
    }

    private void DismissFriendsPanel()
    {
        if (savedPage != null) FriendsCommand("dismissDrawer");
        else CloseFriends();
    }

    private void ResetFriendsView()
    {
        if (migrating && !released) return;
        RemoveDrawer();
        offsetOwner = null;
        ReleaseSocialBrowser();
        ClearFriendsContent();
        friendsRoute = "";
        friendsView = null;
        friendsForms.Clear();
        SetProfileTint(null);
    }
    private void ClearFriendsContent()
    {
        if (savedPage == null) ClearNativeMedia();
        else friendFaces.Clear();
        friendsSearch = null;
        friendsScroll = null;
        nativeForm?.Close();
        nativeForm = null;
        if (socialLayer == null) return;
        foreach (var item in socialLayer.Children) Ui.ReleaseTree(item, permanent: true);
        socialLayer.Children.Clear();
    }
    private void RenderFriends(JsonElement message)
    {
        if (socialLayer == null || !socialReady) return;
        var state = message.Deserialize<FriendsView>(Contracts.Json)!;
        var route = state.Route;
        bool layered = !string.IsNullOrEmpty(state.Base) && (state.Base is "edit" or "privacy" or "account" or "backup" ||
            !state.Lost && model.MainWindowVisible);
        // Do not leave an earlier audience, song or banner visible behind the panel after a live change.
        static bool SameProfile(Person? first, Person? second) =>
            JsonSerializer.Serialize(first, Contracts.Json) == JsonSerializer.Serialize(second, Contracts.Json);
        if (savedPage is { } saved && (!layered || saved.State.Route != state.Base ||
            saved.State.Owner != state.Owner || !SameProfile(saved.State.Profile, state.Profile))) {
            RemoveDrawer();
            if (route == saved.State.Route && state.List == saved.State.List && !state.Lost &&
                state.Owner == saved.State.Owner && state.Moderator == saved.State.Moderator &&
                SameProfile(saved.State.Profile, state.Profile)) {
                friendsView = state;
                nativeForm?.Show(state);
                UpdateSocialVisibility();
                UpdateNavigation();
                if (socialBrowser != null) PostSocial(new { action = "formReady", target = route, visit = socialVisit });
                if (saved.Focus?.IsLoaded == true && (saved.Focus.FocusState == FocusState.Unfocused)) saved.Focus.Focus(FocusState.Programmatic);
                return;
            }
        }
        if (layered && state.Base is "mine" or "profile" && state.Profile != null && savedPage == null &&
            (friendsRoute != state.Base || !SameProfile(friendsView?.Profile, state.Profile))) {
            var page = state with { Route = state.Base, Base = "", Form = false, List = "", Rows = [] };
            RenderFriends(JsonSerializer.SerializeToElement(page, Contracts.Json));
        }
        if (layered && friendsRoute == state.Base && friendsView != null && friendsView.Owner == state.Owner &&
            (!friendsView.Form || formReady || friendsView.Native)) ShowDrawerOverPage();
        var previous = friendsView;
        bool same = friendsRoute == route && previous?.List == state.List
            && (state.Form || previous.Profile?.Id == state.Profile?.Id);
        bool share = route == "share" && friendsRoute == "mine";
        bool returnFromShare = route == "mine" && friendsRoute == "share";
        if (!same && savedPage == null && profileAudioKey != "card") EndProfileAudio();
        if (state.Form && same && socialBrowser != null) return;
        if (state.Native && same && nativeForm != null) {
            friendsView = state;
            nativeForm.Show(state);
            return;
        }
        if (same && !friendsDrawer && state.Profile != null && previous != null &&
            SameProfile(previous.Profile, state.Profile) && (previous.Error, previous.Notice, previous.Moderator, previous.Paused) ==
            (state.Error, state.Notice, state.Moderator, state.Paused)) {
            friendsView = state;
            return;
        }
        // Dismissing an unchanged picker must not reload the banner or reset its pause state.
        if (returnFromShare && state.Profile != null && previous != null && shareTrigger != null &&
            JsonSerializer.Serialize(state.Profile, Contracts.Json) == JsonSerializer.Serialize(previous.Profile, Contracts.Json) &&
            (state.Error, state.Notice, state.Moderator) == (previous.Error, previous.Notice, previous.Moderator)) {
            ReleaseSocialBrowser();
            friendsView = state;
            friendsRoute = route;
            SetBannerActivity();
            (shareReturn ?? shareTrigger).Focus(FocusState.Programmatic);
            shareReturn = null;
            return;
        }
        if (savedPage == null && previous?.Profile is { } before && friendsRoute is "mine" or "profile" && !same && !share) {
            profileOffset = friendsScroll?.VerticalOffset ?? 0;
            offsetOwner = before.Id;
        }
        var offset = same || returnFromShare ? friendsScroll?.VerticalOffset ?? 0 :
            state.Profile != null && state.Profile.Id == offsetOwner && route is "mine" or "profile" ? profileOffset : 0;
        var oldQuery = same ? friendsSearch?.Text : null;
        var focus = same && friendsSearch?.FocusState is FocusState.Keyboard or FocusState.Programmatic or FocusState.Pointer;
        if (!share) {
            ReleaseSocialBrowser();
            ClearFriendsContent();
        }
        friendsView = state;
        friendsRoute = route;
        friendsDrawer = route is "friends" or "following" or "followers" or "incoming" or "search" or "auth" or "near";
        if (savedPage == null && (state.Profile == null || friendsDrawer) && !share) SetProfileTint(null);
        UpdateSocialVisibility();
        UpdateNavigation();
        if (state.Form && !state.Native) {
            if (!share && drawerColors == null) socialLayer.Background = Ui.Brush(Ui.P.Bg);
            _ = PrepareSocialAsync();
            return;
        }
        if (share) { ShowShareSheet(state); return; }
        if (drawerColors == null) socialLayer.Background = friendsDrawer && PlaybackGlassEnabled ? sidePanelGlass : Ui.Brush(Ui.P.Surface);
        var scroll = friendsScroll = new ScrollViewer { HorizontalScrollMode = ScrollMode.Disabled,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        var content = new StackPanel { Spacing = 14, Padding = new(18, 18, 18, 30) };
        if (state.Native) { content.MaxWidth = 680; content.HorizontalAlignment = HorizontalAlignment.Stretch; }
        // A scroll viewer misplaces a stretched child that has a maximum width. The grid centers it.
        scroll.Content = state.Native ? new Grid { Children = { content } } : content;
        if (!friendsDrawer && !state.Native && state.Profile is { } profile) {
            socialLayer.Children.Add(scroll);
            BuildNativeProfile(state, profile, content, scroll);
        }
        else {
            var frame = new Grid { RowDefinitions = { new() { Height = GridLength.Auto }, new() { Height = new(1, GridUnitType.Star) } } };
            if (friendsDrawer) frame.Children.Add(FriendsHeader(state));
            Grid.SetRow(scroll, 1);
            frame.Children.Add(scroll);
            socialLayer.Children.Add(frame);
            if (state.Native) {
                nativeForm = new NativeForm(this, route, content);
                nativeForm.Show(state);
                if (friendsForms.TryGetValue(route, out var form)) nativeForm.Apply(form);
            }
            else FriendsNotices(state, content, drawerColors);
            if (state.Native) { }
            else if (route == "search") BuildFriendsSearch(state, content, oldQuery);
            else if (state.Signed) BuildFriendsFeed(state, content);
            else BuildFriendsWelcome(state, content);
        }
        if (returnFromShare && shareTrigger != null) {
            var trigger = shareTrigger;
            scroll.Loaded += (_, _) => trigger.Focus(FocusState.Programmatic);
        }
        if (friendsDrawer && !same && route != "search") scroll.Loaded += (_, _) => {
            if (scroll == friendsScroll) scroll.Focus(FocusState.Programmatic);
        };
        if (offset > 0 || focus || route == "search" && !same) scroll.Loaded += (_, _) => {
            if (scroll != friendsScroll) return;
            if (offset > 0) scroll.ChangeView(null, offset, null, true);
            if (focus || !same) {
                friendsSearch?.Focus(FocusState.Programmatic);
                if (friendsSearch != null) friendsSearch.SelectionStart = friendsSearch.Text.Length;
            }
        };
    }

    private TextBlock FriendsHeading(string title, double size)
    {
        var text = Ui.Heading(title, size);
        if (FormColors != null) text.Foreground = FormColors.Text;
        return text;
    }

    private TextBlock FriendsHint(string title, double size = 13)
    {
        var text = Ui.Muted(title, size);
        if (FormColors != null) text.Foreground = FormColors.Muted;
        return text;
    }

    private Button FriendButton(string title, string id, Action action, bool primary = false)
    {
        // Profile controls own their hover resources, including the banner's white icons.
        var b = Ui.IsClay && (!friendsDrawer || FormColors != null)
            ? Ui.Button(title, action, palette: Ui.P)
            : primary ? Ui.PrimaryButton(title, action) : Ui.Button(title, action);
        AutomationProperties.SetAutomationId(b, "friends." + id);
        FormColors?.Style(b, primary);
        b.MinHeight = 36;
        b.Padding = new(12, 6, 12, 6);
        return b;
    }
    private Button FriendAction(string title, string command, string value = "", bool primary = false) =>
        FriendButton(title, command, () => FriendsCommand(command, value), primary);
    private Button FriendIcon(string label, string glyph, string id, Action action)
    {
        var b = FriendButton(label, id, action);
        b.Padding = new(0);
        b.Width = b.Height = 36;
        b.Content = new FontIcon { Glyph = glyph, FontSize = 17, Foreground = b.Foreground };
        b.BorderThickness = new(0);
        b.Background = Ui.Brush("#00000000");
        ToolTipService.SetToolTip(b, label);
        return b;
    }
    private static Grid FriendsLine(FrameworkElement main, params FrameworkElement[] tail)
    {
        var line = new Grid { ColumnSpacing = 5, ColumnDefinitions = { new() { Width = new(1, GridUnitType.Star) } } };
        main.VerticalAlignment = VerticalAlignment.Center;
        line.Children.Add(main);
        foreach (var item in tail) {
            Grid.SetColumn(item, line.ColumnDefinitions.Count);
            line.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
            line.Children.Add(item);
        }
        return line;
    }
    private FrameworkElement FriendsHeader(FriendsView state)
    {
        var head = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
        if (state.Route == "search") head.Children.Add(FriendIcon("Volver a Amigos", "\uE72B", "back", () => FriendsCommand("friends")));
        var title = FriendButton("Amigos", "home", () => FriendsCommand("friends"));
        title.Content = FriendsHeading("Amigos", 23);
        title.Background = Ui.Brush("#00000000");
        title.BorderThickness = new(0);
        title.Padding = new(0);
        head.Children.Add(title);
        var actions = new List<FrameworkElement> { FriendIcon("Buscar personas", "\uE721", "search", () => FriendsCommand("search")) };
        if (state.Signed || state.Returning) actions.Add(FriendIcon("Conectar cerca", "\uE95A", "near", () => FriendsCommand("near")));
        if (state.Signed) {
            var me = FriendAction("Mi perfil", "mine");
            me.Padding = new(0);
            me.BorderThickness = new(0);
            me.Content = ProfileAvatar(32, out var paint);
            paint();
            actions.Add(me);
        } else if (!state.Returning) actions.Add(FriendAction("Entrar", "auth"));
        actions.Add(FriendIcon("Cerrar Amigos", "\uE711", "close", DismissFriendsPanel));
        var line = FriendsLine(head, actions.ToArray());
        line.Padding = new(18, 12, 14, 12);
        line.BorderBrush = drawerColors?.Hairline ?? Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 24));
        line.BorderThickness = new(0, 0, 0, 1);
        return line;
    }
    private void FriendsNotices(FriendsView v, StackPanel body, ProfileBrushes? colors = null)
    {
        TextBlock Notice(string text) {
            var block = Ui.Muted(text, 13);
            if (colors != null) {
                block.Foreground = colors.Text;
                block.Margin = new(0, 12, 0, 0);
            }
            return block;
        }
        if (v.Lost) body.Children.Add(Notice("Reconectando con Amigos… El contenido compartido volverá cuando se confirme el acceso."));
        if (v.Paused) body.Children.Add(Notice("Se alcanzó el límite diario de actividad. La publicación se reanudará mañana a las 00:00 UTC."));
        foreach (var text in new[] { v.Error, v.Notice }.Where(x => !string.IsNullOrEmpty(x)))
            body.Children.Add(FriendsLine(Notice(text), FriendIcon("Cerrar aviso", "\uE711", "dismiss", () => FriendsCommand("dismiss"))));
    }
    private void BuildFriendsWelcome(FriendsView v, StackPanel body)
    {
        if (v.Returning) {
            body.Children.Add(FriendsHeading("Tu cuenta sigue en el dispositivo", 23));
            body.Children.Add(FriendsHint("Reconecta para ver los perfiles. También puedes guardar una invitación para después."));
            if (v.Cached) body.Children.Add(FriendAction("Abrir biblioteca sin conexión", "collection"));
            var privacy = FriendAction(v.Pending ? "Sesión privada pendiente de conexión" : "Activar sesión privada", "private");
            privacy.IsEnabled = !v.Pending;
            body.Children.Add(privacy);
            body.Children.Add(FriendAction("Reintentar", "retry", primary: true));
            body.Children.Add(FriendAction("Conectar cerca", "near"));
            body.Children.Add(FriendButton("Cerrar sesión", "signout", () => _ = ConfirmSignOutAsync()));
            return;
        }
        var hero = new Grid { Background = Ui.Gradient("#092C2A", "#167D6D"), CornerRadius = new(16) };
        var art = new Canvas { HorizontalAlignment = HorizontalAlignment.Right, Width = 140, Height = 120,
            VerticalAlignment = VerticalAlignment.Top, IsHitTestVisible = false };
        void Record(double center, double top, double radius, string color, string label)
        {
            for (int i = 0; i <= 16; i++) {
                double r = radius - i * 3;
                var ring = new Microsoft.UI.Xaml.Shapes.Ellipse { Width = 2 * r, Height = 2 * r, StrokeThickness = 1,
                    Stroke = Ui.Brush("#FFFFFF34"), Fill = i == 0 ? Ui.Brush(color) : i == 16 ? Ui.Brush(label) : null };
                Canvas.SetLeft(ring, center - r);
                Canvas.SetTop(ring, top - r);
                art.Children.Add(ring);
            }
        }
        Record(65, 37, 78, "#104440", "#79F9D1");
        Record(133, 90, 66, "#E28C67", "#662D37");
        hero.Children.Add(art);
        var copy = new StackPanel { Padding = new(21), Spacing = 16 };
        var h = FriendsHeading("La música\nde tu gente", 33);
        h.Foreground = Ui.Brush("#FFFFFF");
        copy.Children.Add(h);
        var description = Ui.Text("Encuentra a tus amigos, escucha sus recomendaciones y comparte tus playlists a tu manera.", 14);
        description.Foreground = Ui.Brush("#F0FFFA");
        description.Margin = new(0, 12, 0, 0);
        copy.Children.Add(description);
        var login = FriendAction("Iniciar sesión", "auth", primary: true);
        AutomationProperties.SetAutomationId(login, "friends.login");
        login.Background = Ui.Brush("#FFFFFF");
        login.Foreground = Ui.Brush("#102E29");
        var explore = FriendAction("Explorar perfiles", "search");
        explore.Foreground = Ui.Brush("#FFFFFF");
        copy.Children.Add(Ui.Row(login, explore));
        hero.Children.Add(copy);
        body.Children.Add(hero);
        foreach (var (glyph, title, hint) in new[] {
            ("\uE902", "Escucha con amigos", "Síganse mutuamente para ver la música que comparten."),
            ("\uEA18", "Tú eliges quién ve qué", "Tu actividad comienza oculta. Comparte cada playlist por separado."),
            ("\uE753", "Tu colección viaja contigo", "Recupera tu catálogo en otro equipo. Los archivos y las descargas se quedan aquí.")
        }) {
            var detail = new StackPanel { Spacing = 3, Margin = new(34, 0, 0, 0), Children = { FriendsHeading(title, 16), FriendsHint(hint, 14) } };
            body.Children.Add(new Grid { Margin = new(0, 7, 0, 0), Children = { detail, new FontIcon { Glyph = glyph,
                HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top, Foreground = drawerColors?.Muted ?? Ui.Brush(Ui.P.TextMuted) } } });
        }
    }
    private void BuildFriendsSearch(FriendsView state, StackPanel body, string? text)
    {
        var searchBox = friendsSearch = new TextBox { PlaceholderText = "Nombre, @usuario o referencia", Text = text ?? state.Query,
            MinHeight = 41, CornerRadius = new(Ui.IsMinimal ? 4 : Ui.IsClay ? Math.Min(20, ClayVisuals.PillRadius) : 12) };
        if (drawerColors is { } colors) {
            searchBox.Background = colors.Lift;
            searchBox.Foreground = colors.Text;
            searchBox.PlaceholderForeground = colors.Muted;
            searchBox.BorderBrush = colors.Hairline;
            searchBox.SelectionHighlightColor = colors.Accent;
            foreach (string suffix in new[] { "", "Focused", "PointerOver" }) {
                searchBox.Resources["TextControlBackground" + suffix] = colors.Lift;
                searchBox.Resources["TextControlForeground" + suffix] = colors.Text;
                searchBox.Resources["TextControlPlaceholderForeground" + suffix] = colors.Muted;
                searchBox.Resources["TextControlBorderBrush" + suffix] = suffix == "Focused" ? colors.Text : colors.Hairline;
            }
        }
        AutomationProperties.SetName(searchBox, "Buscar por nombre, @usuario o referencia");
        AutomationProperties.SetAutomationId(searchBox, "friends.query");
        void Submit() { if (!string.IsNullOrWhiteSpace(searchBox.Text)) FriendsCommand("query", searchBox.Text.Trim()); }
        searchBox.KeyDown += (_, e) => { if (e.Key == global::Windows.System.VirtualKey.Enter) { e.Handled = true; Submit(); } };
        searchBox.TextChanged += (_, _) => {
            if (friendsSearch == searchBox && state.Searched && searchBox.Text != state.Query) FriendsCommand("clear", searchBox.Text);
        };
        body.Children.Add(FriendsLine(searchBox, FriendButton("Buscar", "submit", Submit, true)));
        if (!state.Searched) body.Children.Add(FriendsHint("También puedes pegar la referencia de un perfil o una playlist."));
        else BuildPeople(state, body);
    }
    private void BuildFriendsFeed(FriendsView state, StackPanel body)
    {
        var headings = new StackPanel { Children = { FriendsHeading("Lo que escuchan", 18), FriendsHint("Últimas 24 horas") } };
        var label = state.Pending ? "Aplicar en todos" : state.Minutes > 0 ? $"Privada · {state.Minutes} min" : "Sesión privada";
        body.Children.Add(FriendsLine(headings, FriendAction(label, "private")));
        if (state.Pending || state.Minutes > 0) body.Children.Add(FriendsHint(state.Pending ?
            "Oculta en este equipo. Pendiente de conexión para aplicarla a toda la cuenta." :
            "Tu actividad está oculta en todos los equipos y en Discord. El historial personal sigue activo."));
        if (state.Locked || state.Sync) body.Children.Add(FriendAction(state.Locked ? "Desbloquear biblioteca privada" : "Revisar sincronización pendiente", "backup"));
        var tabs = new Grid { ColumnSpacing = 2 };
        foreach (var (key, name) in new[] { ("friends", "Amigos"), ("incoming", "Solicitudes" + (state.Incoming > 0 ? $" {state.Incoming}" : "")),
            ("followers", "Seguidores"), ("following", "Siguiendo") }) {
            var tab = FriendAction(name, key);
            tab.FontSize = 12;
            tab.Padding = new(2, 6, 2, 6);
            tab.CornerRadius = Ui.IsMinimal ? new(0) : new(8, 8, 0, 0);
            tab.Background = Ui.Brush("#00000000");
            tab.HorizontalAlignment = HorizontalAlignment.Stretch;
            tab.BorderThickness = new(0, 0, 0, state.Route == key ? 2 : 0);
            tab.BorderBrush = drawerColors?.Accent ?? Ui.Brush(Ui.P.Accent);
            tab.Foreground = state.Route == key ? drawerColors?.Text ?? Ui.Brush(Ui.P.Text) :
                drawerColors?.Muted ?? Ui.Brush(Ui.P.TextMuted);
            if (drawerColors != null)
                tab.Resources["ButtonBorderBrushPointerOver"] = tab.Resources["ButtonBorderBrushPressed"] = tab.BorderBrush;
            Grid.SetColumn(tab, tabs.ColumnDefinitions.Count);
            tabs.ColumnDefinitions.Add(new() { Width = new(key == "friends" ? .82 : 1, GridUnitType.Star) });
            tabs.Children.Add(tab);
        }
        body.Children.Add(tabs);
        BuildPeople(state, body);
    }
    private void BuildPeople(FriendsView state, StackPanel body)
    {
        if (state.Rows.Length == 0 && !state.Lost) {
            var empty = new StackPanel { Margin = new(12, 30, 12, 0), Spacing = 12, HorizontalAlignment = HorizontalAlignment.Center };
            empty.Children.Add(new FontIcon { Glyph = "\uE716", FontSize = 36, Foreground = drawerColors?.Muted ?? Ui.Brush(Ui.P.TextMuted) });
            var heading = FriendsHeading(state.Route switch { "search" => "Sin coincidencias", "friends" => "Encuentra a tu gente",
                "incoming" => "No tienes solicitudes pendientes", _ => "Todavía no hay personas aquí" }, 19);
            heading.HorizontalAlignment = HorizontalAlignment.Center;
            empty.Children.Add(heading);
            if (state.Route is "friends" or "search") {
                var hint = FriendsHint(state.Route == "search" ? "Prueba con el @usuario exacto." : "Cuando dos personas se siguen, aparecen aquí como amigas.", 14);
                hint.TextAlignment = TextAlignment.Center;
                hint.MaxWidth = 245;
                empty.Children.Add(hint);
            }
            if (state.Route == "friends") {
                foreach (var (label, id) in new[] { ("Buscar personas", "search"), ("Conectar cerca", "near") }) {
                    var action = FriendAction(label, id, primary: id == "search");
                    action.HorizontalAlignment = HorizontalAlignment.Stretch;
                    empty.Children.Add(action);
                }
            }
            body.Children.Add(empty);
        }
        foreach (var p in state.Rows) {
            var name = ProfileLine(15, true); if (drawerColors != null) name.Foreground = drawerColors.Text; name.Text = p.Name + (p.Visibility == "private" ? "  · Privada" : "");
            var line = ProfileLine(12); line.Foreground = drawerColors?.Muted ?? Ui.Brush(Ui.P.TextMuted);
            line.Text = p.Now != null ? SongCaption(p.Now) : p.Last != null ? "Última escucha · " + p.Last.Title : p.Online ? "En línea" : "@" + p.Handle;
            var person = FriendAction(p.Name, "profile", p.Id);
            var details = new StackPanel { Margin = new(55, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center, Children = { name, line } };
            person.Content = new Grid { Children = { NativeAvatar(p, 44), details } };
            person.HorizontalAlignment = person.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            person.Padding = new(2, 6, 2, 6);
            person.Background = Ui.Brush("#00000000");
            person.BorderThickness = new(0);
            FrameworkElement[] actions = state.Route == "incoming" ?
                [FriendAction("Aceptar", "accept", p.Id), FriendIcon("Descartar", "\uE711", "reject", () => FriendsCommand("reject", p.Id))] :
                p.Now != null || p.Last != null ? [FriendIcon("Escuchar canción", "\uE768", "listen", () => FriendsCommand(p.Now != null ? "now" : "last", p.Id))] :
                state.Route == "search" && !p.Rel.Follower ? [FollowButton(p)] :
                [FriendIcon("Ver perfil", "\uE76C", "details", () => FriendsCommand("profile", p.Id))];
            body.Children.Add(FriendsLine(person, actions));
        }
    }
    private static string SongCaption(YouTubeSong song) => song.Title + (song.Artists.Length > 0 ? " · " + string.Join(", ", song.Artists) : "");
    private Button FollowButton(Person p) => FriendAction(p.Rel.Requested ? "Cancelar solicitud" : p.Rel.Follower ? "Dejar de seguir" :
        p.Visibility == "private" ? "Solicitar seguimiento" : "Seguir", p.Rel.Follower || p.Rel.Requested ? "unfollow" : "follow", p.Id);
}
