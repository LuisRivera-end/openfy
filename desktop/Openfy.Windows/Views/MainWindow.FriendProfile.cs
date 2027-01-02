using System.Globalization;
using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Media.Imaging;
using Openfy.Core;
using Openfy.Windows.Services;
using global::Windows.ApplicationModel.DataTransfer;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    private readonly Dictionary<(string Owner, string Id), Image> friendFaces = [];
    private Image? bannerImage;
    private Grid? bannerArt;
    private DispatcherTimer? bannerTimer;
    private Storyboard? bannerMotion;
    private bool bannerPaused, bannerStill;
    private Button? bannerButton, nativeAnthem, shareTrigger, shareReturn;
    private ProfileBrushes? pageBrushes;
    private FrameworkElement? anthemPlay, anthemStop;
    private Dictionary<string, string>? profilePalette;
    private void ClearNativeMedia()
    {
        bannerTimer?.Stop();
        bannerMotion?.Stop();
        bannerMotion = null;
        bannerTimer = null;
        bannerImage = null;
        anthemPlay = anthemStop = null;
        pageBrushes = null;
        bannerButton = nativeAnthem = shareTrigger = shareReturn = null;
        bannerArt = null;
        profilePalette = null;
        friendFaces.Clear();
    }
    private void SetBannerActivity()
    {
        bool active = socialOpen && model.MainWindowVisible && !bannerPaused && (savedPage?.State.Route ?? friendsRoute) is "mine" or "profile";
        if (active) { bannerTimer?.Start(); bannerMotion?.Resume(); }
        else { bannerTimer?.Stop(); bannerMotion?.Pause(); }
        if (bannerButton != null) {
            AutomationProperties.SetName(bannerButton, bannerPaused ? "Reproducir animación" : "Pausar animación");
            if (bannerButton.Content is FontIcon icon) icon.Glyph = bannerPaused ? "\uE768" : "\uE769";
        }
    }
    private Grid NativeAvatar(Person p, int size, ProfileBrushes? colors = null)
    {
        var initial = Ui.Text(StringInfo.GetNextTextElement(p.Name).ToUpperInvariant(), size * .4, true);
        initial.HorizontalAlignment = HorizontalAlignment.Center;
        initial.VerticalAlignment = VerticalAlignment.Center;
        initial.Foreground = colors?.OnAccent ?? drawerColors?.OnAccent ?? Ui.Brush(Ui.P.OnAccent);
        var image = new Image { Stretch = Stretch.UniformToFill };
        var face = new Grid { CornerRadius = new(size / 2), Background = colors?.Accent ?? drawerColors?.Accent ?? Ui.Brush(Ui.P.Accent), Children = { initial, image } };
        var avatar = new Grid { Width = size, Height = size, HorizontalAlignment = HorizontalAlignment.Left, Children = { face } };
        if (colors == null && p.Online) avatar.Children.Add(new Border { Background = Ui.Brush("#2FD775"), BorderBrush = drawerColors?.Top ?? Ui.Brush(Ui.P.Surface),
            BorderThickness = new(2), Width = 13, Height = 13, CornerRadius = new(7), VerticalAlignment = VerticalAlignment.Bottom,
            HorizontalAlignment = HorizontalAlignment.Right });
        if (p.Avatar is { } id) {
            if (sidebarIdentity?.Owner == p.Id && sidebarIdentity.Avatar == id && profilePhoto != null) image.Source = profilePhoto;
            else {
                friendFaces[(p.Id, id)] = image;
                PostSocial(new { action = "media", kind = "avatar", visit = socialVisit, owner = p.Id, id });
            }
        }
        return avatar;
    }
    private void SetNativePalette(Dictionary<string,string>? theme)
    {
        if (theme == null || socialLayer == null) return;
        profilePalette = theme;
        bool light = theme["colorScheme"] == "light";
        if (pageBrushes == null) return;
        pageBrushes.Apply(theme);
        (savedPage?.Layer ?? socialLayer).Background = pageBrushes.Wash;
        SetProfileTint(new(theme["--of-top"], theme["--of-lift"], theme["--of-muted"], theme["--of-bg"]), light);
        ApplyDrawerPalette();
        if (shareLayer != null) { PaintShareSheet(); SendFormAppearance(); }
    }
    private async Task NativeMediaAsync(JsonElement m)
    {
        var current = friendsView?.Profile;
        var owner = m.GetProperty("owner").GetString()!;
        if (m.GetProperty("action").GetString() == "anthem") {
            if (current?.Id == owner && current.Anthem is { } song && song.VideoId == m.GetProperty("videoId").GetString() &&
                current.Start == m.GetProperty("start").GetInt32() && profileAudio == null) {
                try { await ListenToProfileAsync("native", song.VideoId, current.Start); }
                finally { PaintNativeAnthem(); }
            }
            return;
        }
        var id = m.GetProperty("id").GetString()!;
        if (m.GetProperty("action").GetString() == "palette") {
            if (owner == current?.Id && id == current.Banner) {
                var theme = m.GetProperty("theme").Deserialize<Dictionary<string, string>>();
                if (owner == sidebarIdentity?.Owner && id == sidebarIdentity?.Banner) {
                    profileCoverTheme = theme;
                    paintProfileCard?.Invoke();
                }
                SetNativePalette(theme);
            }
            return;
        }
        bool avatar = m.GetProperty("kind").GetString() == "avatar";
        await ShowFormMediaAsync(m, avatar, owner, id);
        var output = avatar ? friendFaces.GetValueOrDefault((owner, id)) : current?.Id == owner && current.Banner == id ? bannerImage : null;
        if (output == null) return;
        var parts = m.GetProperty("parts").EnumerateArray().Take(60).Select(x => x.GetString()!).ToArray();
        if (parts.Length == 0 || parts.Sum(x => x.Length) > 1_500_000) return;
        async Task Decode(int index)
        {
            using var bytes = new MemoryStream(Convert.FromBase64String(parts[index]));
            using var input = bytes.AsRandomAccessStream();
            var bitmap = new BitmapImage { DecodePixelWidth = avatar ? 180 : 1080 };
            await bitmap.SetSourceAsync(input);
            if (!socialOpen || !CurrentVisit(m) || !model.MainWindowVisible) return;
            if (avatar) { if (friendFaces.GetValueOrDefault((owner, id)) == output) output.Source = bitmap; return; }
            if (output != bannerImage) return;
            output.Source = bitmap;
            if (index != 0 || bannerTimer != null) return;
            var pixels = await BannerSampleAsync(input);
            if (output == bannerImage) PostSocial(new { action = "palette", owner, id, visit = socialVisit, pixels });
        }
        await Decode(0);
        if (avatar || output != bannerImage) return;
        bannerStill = m.TryGetProperty("still", out var still) && still.GetBoolean();
        if (bannerStill) bannerPaused = true;
        if (parts.Length > 1) {
            int index = 0;
            bool decoding = false;
            bannerTimer?.Stop();
            var timer = bannerTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1 / Math.Clamp(m.GetProperty("fps").GetDouble(), 1, 10)) };
            timer.Tick += async (_, _) => {
                if (decoding || bannerTimer != timer || bannerPaused) return;
                decoding = true;
                try { index = (index + 1) % parts.Length; await Decode(index); }
                catch { timer.Stop(); }
                finally { decoding = false; }
            };
        }
        SetBannerActivity();
    }
    private void BuildNativeBanner(Person p, StackPanel content)
    {
        bannerPaused = !WindowsIntegration.AnimationsEnabled;
        bannerStill = false;
        var color = Palette.NormalizeSeed(p.Mood?.Color) ?? "#30343B";
        var art = bannerArt = new Grid { Height = Math.Clamp(socialHost.ActualWidth / 3, 208, 560), Background = Ui.Gradient(color, "#11171F") };
        content.Children.Add(art);
        art.SizeChanged += (_, _) => art.Clip = new RectangleGeometry { Rect = new(0, 0, art.ActualWidth, art.ActualHeight) };
        if (p.Banner != null) {
            bannerImage = new Image { Stretch = Stretch.UniformToFill,
                Source = sidebarIdentity?.Owner == p.Id && sidebarIdentity.Banner == p.Banner ? profileCover : null };
            art.Children.Add(bannerImage);
            PostSocial(new { action = "media", kind = "banner", visit = socialVisit, owner = p.Id, id = p.Banner });
        } else {
            var effect = p.Mood?.Effect ?? "still";
            var orbit = new Grid { Width = 900, Height = 470, HorizontalAlignment = HorizontalAlignment.Right,
                VerticalAlignment = VerticalAlignment.Center, RenderTransformOrigin = new(.5, .5),
                RenderTransform = new CompositeTransform { Rotation = -24 }, Opacity = (p.Mood?.Intensity ?? 65) / 100d };
            for (int i = 1; i <= 19; i++) orbit.Children.Add(new Microsoft.UI.Xaml.Shapes.Ellipse {
                Width = 110 + 28 * i, Height = 86 + 12 * i, Margin = new(6 * i, 0, 0, 0),
                StrokeThickness = 1.4, Stroke = Ui.Brush("#FFFFFF72") });
            art.Children.Add(orbit);
            if (effect != "still") {
                var animation = new DoubleAnimation { Duration = TimeSpan.FromSeconds(5 / Math.Clamp(p.Mood?.Speed ?? 1, .25, 3)),
                    AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever,
                    EasingFunction = new SineEase { EasingMode = EasingMode.EaseInOut },
                    To = effect switch { "pulse" => 1.25, "drift" => -200, "waves" => 32, _ => 18 } };
                Storyboard.SetTarget(animation, orbit.RenderTransform);
                Storyboard.SetTargetProperty(animation, effect switch { "pulse" => "ScaleX", "drift" => "TranslateX", "waves" => "TranslateY", _ => "Rotation" });
                bannerMotion = new Storyboard { Children = { animation } };
                bannerMotion.Begin();
            }
        }
        art.Children.Add(new Border { IsHitTestVisible = false, Background = new LinearGradientBrush {
            StartPoint = new(0, 0), EndPoint = new(0, 1), GradientStops = {
                new() { Color = ArtistThemes.Color("#08090D88"), Offset = 0 },
                new() { Color = ArtistThemes.Color("#08090D00"), Offset = .42 },
                new() { Color = ArtistThemes.Color("#08090D00"), Offset = .65 },
                new() { Color = ArtistThemes.Color("#08090D30"), Offset = 1 }
            } } });
        if (p.Frames > 1 || bannerMotion != null) {
            var toggle = bannerButton = FriendIcon("Pausar animación", "\uE769", "motion", () => {
                bannerPaused = !bannerPaused;
                if (!bannerPaused && bannerStill) PostSocial(new { action = "media", kind = "banner", visit = socialVisit,
                    owner = p.Id, id = p.Banner, expanded = true });
                SetBannerActivity();
            });
            toggle.HorizontalAlignment = HorizontalAlignment.Left;
            toggle.VerticalAlignment = VerticalAlignment.Bottom;
            toggle.Margin = new(48, 0, 0, 66);
            BannerControl(toggle);
            ((FontIcon)toggle.Content).Foreground = Ui.Brush("#FFFFFF");
            art.Children.Add(toggle);
        }
        SetBannerActivity();
    }

    private static void BannerControl(Button button)
    {
        button.Width = button.Height = 40;
        button.CornerRadius = new(20);
        button.BorderThickness = new(1);
        button.BorderBrush = Ui.Brush("#FFFFFF33");
        button.Background = Ui.Brush("#0E10168C");
        button.Foreground = Ui.Brush("#FFFFFF");
        button.Padding = new(0);
        button.Resources["ButtonBackgroundPointerOver"] = Ui.Brush("#0E1016C8");
        button.Resources["ButtonBackgroundPressed"] = Ui.Brush("#0E1016E0");
        button.Resources["ButtonForegroundPointerOver"] = Ui.Brush("#FFFFFF");
        button.Resources["ButtonForegroundPressed"] = Ui.Brush("#FFFFFF");
    }

    private StackPanel BannerActions(FriendsView state)
    {
        var links = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8,
            HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom };
        void Add(string label, string icon, string target, string? automation = null)
        {
            var button = FriendAction(label, target);
            AutomationProperties.SetAutomationId(button, "friends." + (automation ?? target));
            BannerControl(button);
            button.Content = ProfileIcon(icon, 21, button.Foreground);
            ToolTipService.SetToolTip(button, label);
            links.Children.Add(button);
        }
        Add("Amigos", "people", "friends", "backToFriends");
        Add("Buscar personas", "search", "search");
        if (state.Signed || state.Returning) Add("Conectar cerca", "radio", "near");
        if (state.Signed) {
            if (state.Profile?.Rel is { Self: true, Approved: true }) {
                var share = FriendAction("Compartir playlist", "share");
                AutomationProperties.SetAutomationId(share, "friends.bannerShare");
                BannerControl(share);
                share.Content = ProfileIcon("queue", 21, share.Foreground);
                share.Click += (_, _) => shareReturn = share;
                ToolTipService.SetToolTip(share, "Compartir playlist");
                links.Children.Add(share);
            }
            var mine = FriendAction("Mi perfil", "mine");
            BannerControl(mine);
            mine.BorderThickness = new(0);
            mine.Content = ProfileAvatar(40, out var paint, state.Profile?.Rel.Self == true ? pageBrushes : null, presence: false);
            paint();
            ToolTipService.SetToolTip(mine, "Mi perfil");
            links.Children.Add(mine);
        } else if (!state.Returning) {
            var login = FriendAction("Entrar", "auth");
            BannerControl(login);
            login.Width = 72;
            links.Children.Add(login);
        }
        AutomationProperties.SetAutomationId(links, "friends.profile.links");
        bannerArt!.Children.Add(links);
        return links;
    }

    private static Button ProfileButtonContent(Button button, ProfileBrushes colors, string? icon = null, bool primary = false)
    {
        colors.Style(button, primary);
        button.FontSize = 14;
        button.MinHeight = 44;
        button.Padding = new(17, 9, 17, 9);
        button.CornerRadius = new(Ui.IsMinimal ? 4 : Ui.IsClay ? Math.Min(22, ClayVisuals.PillRadius) : 12);
        if (icon != null && button.Content is string title) {
            var label = Ui.Text(title, 14, true);
            label.Foreground = button.Foreground;
            var row = Ui.Row(ProfileIcon(icon, 16, button.Foreground), label);
            row.Spacing = 8;
            button.Content = row;
        }
        return button;
    }

    private void BuildNativeProfile(FriendsView state, Person p, StackPanel content, ScrollViewer scroll)
    {
        var colors = pageBrushes = new ProfileBrushes();
        bool ownBanner = sidebarIdentity is { } me && p.Id == me.Owner && p.Banner == me.Banner;
        SetNativePalette(ownBanner ? profileCoverTheme ?? p.Theme : p.Theme);
        profileHeading = p.Name;
        profileCanPlay = p.Rel.Approved && SocialContract.Valid(p.Anthem);
        profileScrolled = false;
        content.Padding = new(0);
        content.Spacing = 0;
        BuildNativeBanner(p, content);
        var links = BannerActions(state);
        var body = new StackPanel();
        content.Children.Add(body);
        TextBlock Line(string text, double size = 14, bool bold = false, bool muted = false) {
            var block = Ui.Text(text, size, bold);
            block.Foreground = muted ? colors.Muted : colors.Text;
            return block;
        }
        Button Action(string title, string target, string icon) =>
            ProfileButtonContent(FriendAction(title, target), colors, icon);
        var name = Line(p.Name, 44, true);
        name.FontWeight = Microsoft.UI.Text.FontWeights.Bold;
        name.CharacterSpacing = -40;
        name.MaxLines = 2;
        name.TextTrimming = TextTrimming.CharacterEllipsis;
        AutomationProperties.SetAutomationId(name, "friends.profile.name");
        var handle = Ui.Row(Line("@" + p.Handle, 15, muted: true));
        if (p.Visibility == "private") {
            var locked = ProfileIcon("lock", 14, colors.Muted);
            AutomationProperties.SetName(locked, "Perfil privado");
            ToolTipService.SetToolTip(handle, "Perfil privado");
            handle.Children.Add(locked);
        }
        var identity = new StackPanel { VerticalAlignment = VerticalAlignment.Bottom, Children = { name, handle } };
        var face = new Viewbox { Child = NativeAvatar(p, 130, colors) };
        var portrait = new Border { Padding = new(5), Background = colors.Top, Child = face, CornerRadius = new(80),
            VerticalAlignment = VerticalAlignment.Top, HorizontalAlignment = HorizontalAlignment.Left };
        AutomationProperties.SetAutomationId(portrait, "friends.profile.avatar");
        var header = new Grid { ColumnDefinitions = {
            new() { Width = GridLength.Auto }, new() { Width = new(1, GridUnitType.Star) }, new() { Width = GridLength.Auto }
        }, RowDefinitions = { new() { Height = GridLength.Auto }, new() { Height = GridLength.Auto } } };
        header.Children.Add(portrait);
        Grid.SetColumn(identity, 1);
        header.Children.Add(identity);
        var actions = new CollectionWrapPanel(9, 9) { VerticalAlignment = VerticalAlignment.Bottom };
        actions.Children.Add(p.Rel.Self ? Action("Editar perfil", "edit", "pencil") :
            ProfileButtonContent(FollowButton(p), colors, primary: !p.Rel.Follower && !p.Rel.Requested));
        if (!p.Rel.Self) {
            var refresh = FriendButton("Actualizar perfil", "refresh", () => FriendsCommand("profile", p.Id));
            colors.Style(refresh);
            refresh.Padding = new(10);
            refresh.Content = ProfileIcon("refresh", 18, colors.Text);
            ToolTipService.SetToolTip(refresh, "Actualizar perfil");
            actions.Children.Add(refresh);
        }
        actions.Children.Add(ProfileButtonContent(FriendButton("Compartir perfil", "copy",
            () => _ = ShareReferenceAsync("perfil", p.Link!)), colors, "share"));
        if (!p.Rel.Self) {
            var more = FriendButton("Opciones de perfil", "options", () => {});
            colors.Style(more);
            more.Padding = new(10);
            more.Content = ProfileIcon("more", 18, colors.Text);
            ToolTipService.SetToolTip(more, "Opciones de perfil");
            var menu = new MenuFlyout();
            void Add(string title, Action fn) { var item = new MenuFlyoutItem { Text = title }; item.Click += (_, _) => fn(); menu.Items.Add(item); }
            if (p.Rel.Follows) Add("Retirar seguidor", () => FriendsCommand("remove", p.Id));
            Add("Denunciar perfil", () => _ = ReportFriendAsync(p, "profile"));
            if (p.Avatar != null) Add("Denunciar foto", () => _ = ReportFriendAsync(p, "avatar"));
            if (p.Banner != null) Add("Denunciar banner", () => _ = ReportFriendAsync(p, "banner"));
            if (state.Signed) Add("Bloquear", () => _ = ReportFriendAsync(p, "block"));
            more.Flyout = menu;
            actions.Children.Add(more);
        }
        header.Children.Add(actions);
        body.Children.Add(header);
        void Layout(double width)
        {
            bool narrow = width <= 580, stack = width < (p.Rel.Self ? 820 : 1000);
            var pad = Math.Clamp(width * .03, 14, 36);
            var overlap = narrow ? 26 : 48;
            var diameter = narrow ? 86 : Math.Clamp(width * .12, 86, 130);
            portrait.Width = portrait.Height = diameter + 10;
            name.FontSize = narrow ? 24 : Math.Clamp(width * .03, 28, 44);
            body.Padding = new(pad, 0, pad, 136);
            header.Margin = new(width >= 850 ? 19 : 0, -overlap - 5, width >= 850 ? 18 : 0, 0);
            header.ColumnSpacing = narrow ? 7 : 17;
            identity.Margin = new(0, overlap + 11, 0, 5);
            Grid.SetRow(actions, stack ? 1 : 0);
            Grid.SetColumn(actions, stack ? 0 : 2);
            Grid.SetColumnSpan(actions, stack ? 3 : 1);
            actions.HorizontalAlignment = stack ? HorizontalAlignment.Left : HorizontalAlignment.Right;
            actions.Margin = stack ? new(0, 14, 0, 0) : new(5, overlap + 11, 0, 5);
            links.Spacing = width < 410 ? 3 : 8;
            links.Margin = new(0, 0, pad, narrow ? 14 : 22);
            if (bannerButton != null) bannerButton.Margin = new(narrow ? 14 : pad + 12, 0, 0, narrow ? 50 : 66);
        }
        Layout(socialHost.ActualWidth);
        content.SizeChanged += (_, e) => { if (scroll == (savedPage?.Scroll ?? friendsScroll) && e.NewSize.Width != e.PreviousSize.Width) Layout(e.NewSize.Width); };
        FriendsNotices(state, body, colors);
        if (!string.IsNullOrWhiteSpace(p.Bio)) {
            var bio = Line(p.Bio, 16);
            bio.Margin = new(0, 15, 0, 12);
            body.Children.Add(bio);
        }
        if (profileCanPlay) body.Children.Add(BuildProfileAnthem(p.Anthem!, colors));
        var metrics = new CollectionWrapPanel(12, 8) { Margin = new(0, 12, 0, 18) };
        void Count(int count, string label) {
            var item = Ui.Row(Line(count.ToString(), 14, true), Line(label, muted: true));
            item.Spacing = 4;
            metrics.Children.Add(item);
        }
        Count(p.FollowerCount, p.FollowerCount == 1 ? "seguidor" : "seguidores");
        Count(p.FollowingCount, "siguiendo");
        if (p.Rel.Friend) metrics.Children.Add(Line("Amigos", muted: true));
        if (p.Online) metrics.Children.Add(Line("En línea", muted: true));
        body.Children.Add(metrics);
        if (p.Rel.Self) {
            var options = new CollectionWrapPanel(9, 9);
            options.Children.Add(Action("Privacidad", "privacy", "shieldCheck"));
            options.Children.Add(Action("Biblioteca privada", "backup", "cloud"));
            options.Children.Add(Action("Cuenta", "account", "sliders"));
            if (state.Moderator) options.Children.Add(Action("Revisar denuncias", "moderation", "flag"));
            body.Children.Add(new Border { Child = options, Padding = new(0, 0, 0, 20), Margin = new(0, 0, 0, 18),
                BorderBrush = colors.Hairline, BorderThickness = new(0, 0, 0, 1) });
        }
        if (!p.Rel.Approved) {
            body.Children.Add(Line("Esta cuenta es privada", 20, true));
            body.Children.Add(Line("Solicita seguirla para ver la música que comparte con sus seguidores."));
        } else {
            void Listen(YouTubeSong song, bool now) {
                var label = now ? "Escuchando ahora" : "Última canción escuchada";
                var button = FriendAction(label + " · " + SongCaption(song), now ? "now" : "last", p.Id);
                colors.Style(button, flat: true);
                var title = Line(SongCaption(song), 15, true);
                title.MaxLines = 1;
                title.TextTrimming = TextTrimming.CharacterEllipsis;
                var detail = new StackPanel { Margin = new(36, 0, 0, 0), Children = { Line(label, 13, muted: true), title } };
                var icon = ProfileIcon(now ? "waveform" : "headphones", 22, colors.Text);
                icon.HorizontalAlignment = HorizontalAlignment.Left;
                button.Content = FriendsLine(new Grid { Children = { detail, icon } }, ProfileIcon("play", 18, colors.Text));
                button.HorizontalAlignment = button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                button.MinHeight = 62;
                button.CornerRadius = new(10);
                button.Padding = new(0, 7, 0, 7);
                body.Children.Add(button);
            }
            if (p.Now != null) Listen(p.Now, true);
            if (p.Last != null && p.Last.VideoId != p.Now?.VideoId) Listen(p.Last, false);
            var title = Line("Playlists compartidas", 23, true);
            title.Margin = new(0, 12, 0, 12);
            if (p.Rel.Self) {
                shareTrigger = FriendAction("Compartir playlist", "share");
                shareTrigger.Click += (_, _) => shareReturn = shareTrigger;
                colors.Style(shareTrigger, flat: true);
                shareTrigger.FontSize = 14;
                shareTrigger.CornerRadius = new(10);
                body.Children.Add(FriendsLine(title, shareTrigger));
            } else body.Children.Add(title);
            if (p.Lists is not { Length: > 0 }) body.Children.Add(Line("Todavía no hay playlists para mostrar.", muted: true));
            foreach (var list in p.Lists ?? []) {
                var open = FriendAction(list.Name, "playlist", list.Id);
                colors.Style(open, flat: true);
                open.HorizontalAlignment = open.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                open.Padding = new(0, 8, 8, 8);
                open.CornerRadius = new(10);
                var picture = new Border { Width = 44, Height = 44, CornerRadius = new(8), Background = colors.Lift,
                    HorizontalAlignment = HorizontalAlignment.Left,
                    Child = SocialContract.Video(list.FirstVideo) ? Thumbnail(list.FirstVideo) : ProfileIcon("music", 22, colors.Muted) };
                var copy = new StackPanel { Margin = new(58, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center,
                    Children = { Line(list.Name, 15, true), Line($"{list.Count} {(list.Count == 1 ? "canción" : "canciones")}", 13, muted: true) } };
                open.Content = FriendsLine(new Grid { Children = { picture, copy } }, ProfileIcon("forward", 18, colors.Muted));
                var send = FriendButton("Compartir playlist", "copyList", () => _ = ShareReferenceAsync("playlist", list.Link));
                colors.Style(send, flat: true);
                send.Content = ProfileIcon("share", 18, colors.Text);
                ToolTipService.SetToolTip(send, "Compartir playlist");
                body.Children.Add(new Border { Child = FriendsLine(open, send), BorderBrush = colors.Hairline, BorderThickness = new(0, 0, 0, 1) });
            }
        }
        if (p.Rel.Self) {
            var leave = FriendButton("Cerrar sesión", "signout", () => _ = ConfirmSignOutAsync());
            colors.Style(leave, flat: true);
            var label = Line("Cerrar sesión", 14, true);
            label.Foreground = colors.Danger;
            leave.Content = Ui.Row(ProfileIcon("signOut", 16, colors.Danger), label);
            leave.Margin = new(0, 24, 0, 0);
            leave.CornerRadius = new(10);
            leave.Padding = new(0, 8, 10, 8);
            body.Children.Add(leave);
        }
        scroll.ViewChanged += (_, _) => {
            if (scroll != (savedPage?.Scroll ?? friendsScroll) || !name.IsLoaded) return;
            var bottom = name.TransformToVisual(scroll).TransformPoint(new(0, name.ActualHeight)).Y;
            profileScrolled = bottom < 80;
            UpdateTopBarScrollState(profileScrolled);
        };
        UpdateProfileBar();
    }

    private static Image Thumbnail(string? video) => new() { Width = 44, Height = 44, Stretch = Stretch.UniformToFill,
        Source = SocialContract.Video(video) ? new BitmapImage(new Uri($"https://i.ytimg.com/vi/{video}/hqdefault.jpg")) { DecodePixelWidth = 90 } : null };

    private Button BuildProfileAnthem(YouTubeSong song, ProfileBrushes colors)
    {
        var button = nativeAnthem = FriendButton("Reproducir canción de perfil", "anthem", ToggleNativeAnthem);
        colors.Style(button);
        button.MinWidth = 280;
        button.MaxWidth = 450;
        button.Margin = new(0, 16, 0, 16);
        button.Padding = new(7, 7, 12, 7);
        button.CornerRadius = new(14);
        button.HorizontalAlignment = HorizontalAlignment.Left;
        button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        button.BorderThickness = new(1);
        button.BorderBrush = colors.Hairline;
        var art = new Image { Width = 42, Height = 42, Stretch = Stretch.UniformToFill };
        if (ProfileArt(song) is { } uri) art.Source = new BitmapImage(uri) { DecodePixelWidth = 96 };
        var cover = new Border { Width = 42, Height = 42, CornerRadius = new(8), Background = colors.Top,
            Child = new Grid { Children = { ProfileIcon("music", 18, colors.Muted), art } } };
        var title = ProfileLine(15, true);
        title.Foreground = colors.Text;
        title.Text = song.Title;
        var caption = ProfileLine(13);
        caption.Foreground = colors.Muted;
        var seconds = song.Duration is > 0 and < SocialContract.ClipSeconds ? song.Duration.Value : SocialContract.ClipSeconds;
        caption.Text = string.Join(" · ", new[] { string.Join(", ", song.Artists), $"{seconds} s" }.Where(s => s.Length > 0));
        var copy = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Children = { title, caption } };
        anthemPlay = ProfileIcon("play", 19, colors.Deep);
        anthemStop = new Border { Width = 12, Height = 12, Background = colors.Deep, CornerRadius = new(2) };
        var disc = new Grid { Width = 32, Height = 32, CornerRadius = new(16), Background = colors.Text, Children = { anthemPlay, anthemStop } };
        Grid.SetColumn(copy, 1);
        Grid.SetColumn(disc, 2);
        button.Content = new Grid { ColumnSpacing = 12, ColumnDefinitions = { new() { Width = GridLength.Auto },
            new() { Width = new(1, GridUnitType.Star) }, new() { Width = GridLength.Auto } }, Children = { cover, copy, disc } };
        PaintNativeAnthem();
        return button;
    }

    private void PaintNativeAnthem()
    {
        if (nativeAnthem == null || friendsView?.Profile?.Anthem is not { } song || anthemPlay == null || anthemStop == null) return;
        bool playing = profileAudioKey == "native";
        anthemPlay.Visibility = playing ? Visibility.Collapsed : Visibility.Visible;
        anthemStop.Visibility = playing ? Visibility.Visible : Visibility.Collapsed;
        AutomationProperties.SetName(nativeAnthem, (playing ? "Detener fragmento" : "Reproducir canción de perfil") + " " + song.Title);
    }
    private void ToggleNativeAnthem()
    {
        if (profileAudioKey == "native") EndProfileAudio("native");
        else if (friendsView?.Profile is { } p) FriendsCommand("anthem", p.Id);
    }
    private async Task ShareReferenceAsync(string kind, string link)
    {
        var field = new TextBox { Text = link, IsReadOnly = true };
        var dialog = new ContentDialog { XamlRoot = root.XamlRoot, RequestedTheme = root.ActualTheme, Title = "Compartir " + kind,
            Content = field, PrimaryButtonText = "Copiar enlace", CloseButtonText = "Cerrar" };
        dialog.PrimaryButtonClick += (_, args) => {
            try { var data = new DataPackage(); data.SetText(link); Clipboard.SetContent(data); }
            catch { args.Cancel = true; field.SelectAll(); field.Focus(FocusState.Programmatic); }
        };
        try { await dialog.ShowAsync(); } catch (Exception) { }
    }
    private async Task ReportFriendAsync(Person p, string kind)
    {
        bool block = kind == "block";
        var text = new TextBox { PlaceholderText = "Describe el problema sin incluir tus datos personales.", AcceptsReturn = true, MaxLength = 400 };
        var dialog = new ContentDialog { XamlRoot = root.XamlRoot, RequestedTheme = root.ActualTheme,
            Title = block ? "Bloquear a @" + p.Handle : "Denunciar contenido",
            Content = block ? "Ambos dejarán de verse con estas cuentas. Se eliminarán los seguimientos y las solicitudes. Lo publicado para invitados seguirá visible sin sesión." : text,
            PrimaryButtonText = block ? "Confirmar bloqueo" : "Enviar denuncia", CloseButtonText = "Cancelar",
            DefaultButton = ContentDialogButton.Close, IsPrimaryButtonEnabled = block };
        text.TextChanged += (_, _) => dialog.IsPrimaryButtonEnabled = text.Text.Trim().Length >= 3;
        try {
            if (await dialog.ShowAsync() != ContentDialogResult.Primary || friendsView?.Profile?.Id != p.Id) return;
            if (block) FriendsCommand("block", p.Id);
            else PostSocial(new { action = "command", target = "report", value = p.Id, kind, data = text.Text.Trim(), visit = socialVisit });
        } catch (Exception) { }
    }
}
