using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;
using Openfy.Windows.Services;
using System.Text.Json;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    private void CheckClayTopBar(bool tinted)
    {
        if (!Ui.IsClay) return;
        static bool HasFill(Control? control, string fill) =>
            control?.Background is LinearGradientBrush gradient &&
            gradient.GradientStops.Count >= 2 && gradient.GradientStops[1].Color == ArtistThemes.Color(fill);
        if (clayTopbar == null || topbarScrollBackdrop == null ||
            (tinted ? clayTopbar.Background != null || clayTopbar.BorderBrush != null || clayTopbar.BorderThickness.Top != 0
                    : clayTopbar.Background == null || clayTopbar.BorderBrush == null) ||
            Math.Abs(topbarScrollBackdrop.Opacity - (tinted && profileScrolled ? 1 : 0)) > .01)
            throw new IOException("El fondo de la barra Clay no sigue el desplazamiento del perfil.");
        if (tinted && (ClayVisuals.ActiveTint is not { } tint || tint.Slab != profileTint?.Background.ToUpperInvariant() ||
            tint.Text != (profileLight ? "#000000" : "#FFFFFF") ||
            search.Foreground is not SolidColorBrush ink || ink.Color != ArtistThemes.Color(tint.Text)))
            throw new IOException("Clay cambió el fondo del perfil o perdió el contraste del buscador.");
        var raised = ClayVisuals.EffectivePalette(tinted).Raised;
        if (!HasFill(search, ClayVisuals.EffectiveTokens(tinted).Well) || !HasFill(topbarBack, raised) ||
            !HasFill(topbarImport, raised) || !HasFill(socialEntry, raised) || !HasFill(topbarAvatar, raised))
            throw new IOException("Los controles Clay de la barra no siguen el color de la página.");
    }

    internal async Task<object> CheckFriendsResumeAsync()
    {
        for (int i = 0; i < 240 && (!socialReady || sidebarIdentity == null); i++) await Task.Delay(100);
        if (!socialReady || sidebarIdentity == null || !model.SocialSigned || socialBrowser != null)
            throw new IOException("No se recuperó la sesión nativa. " + socialPhase);
        OpenFriends();
        for (int i = 0; i < 100 && friendsView?.Signed != true; i++) await Task.Delay(100);
        if (friendsView?.Signed != true || socialBrowser != null || friendsView.Minutes > 0)
            throw new IOException("La sesión restaurada no respetó el reinicio del equipo.");
        CloseFriends();
        return new { passed = true, restored = true, migrated = migratedForCheck, native = socialBrowser == null };
    }

    // Enrich only the presentation of the local test account. No song, playback or history goes to a service.
    private async Task CheckProfileLayoutAsync(YouTubeSong song)
    {
        var original = friendsView!;
        var size = AppWindow.Size;
        var profile = original.Profile! with { Anthem = song,
            Last = new YouTubeSong("qaHistory01", "Por la costa", ["Elena Vega"], null, null, 217) };
        void Render(Person person) => RenderFriends(JsonSerializer.SerializeToElement(original with { Profile = person }, Contracts.Json));
        FrameworkElement? Element(DependencyObject parent, string id) {
            if (parent is FrameworkElement e && AutomationProperties.GetAutomationId(e) == "friends.profile." + id) return e;
            for (int i = 0; i < VisualTreeHelper.GetChildrenCount(parent); i++)
                if (Element(VisualTreeHelper.GetChild(parent, i), id) is { } found) return found;
            return null;
        }
        var folder = ViewModels.MainViewModel.StateDirectory();
        try {
            Render(profile);
            foreach (var (width, height) in new[] { (1917, 1034), (1280, 812), (780, 740) }) {
                AppWindow.Resize(new(width + 14, height + 7));
                await Task.Delay(700);
                if (width == 780) {
                    Render(profile with { Name = "Aurora Ríos y la orquesta de la costa del norte",
                        Anthem = song with { Title = "Horizonte al amanecer con la orquesta de la costa", Duration = 19 } });
                    await Task.Delay(500);
                }
                if (socialBrowser != null || nativeAnthem == null || model.Playing || bannerArt == null || bannerImage?.Source == null ||
                    Element(friendsScroll!, "avatar") is not { } avatar || Element(friendsScroll!, "links") is not { } links ||
                    Element(friendsScroll!, "name") is not { } name)
                    throw new IOException("Faltan elementos del perfil nativo.");
                var y = avatar.TransformToVisual(bannerArt).TransformPoint(new()).Y;
                var button = links.TransformToVisual(bannerArt).TransformPoint(new());
                if (y >= bannerArt.ActualHeight || y + avatar.ActualHeight <= bannerArt.ActualHeight ||
                    name.TransformToVisual(bannerArt).TransformPoint(new()).Y < bannerArt.ActualHeight ||
                    button.Y < bannerArt.ActualHeight - 70 || button.X + links.ActualWidth > bannerArt.ActualWidth ||
                    friendsScroll!.ScrollableWidth > 0 || nativeAnthem.ActualWidth > 451)
                    throw new IOException($"Distribución incorrecta del perfil en {width}.");
                if (await SaveWindowFrameAsync(Path.Combine(folder, $"profile-{width}.png")) == null)
                    throw new IOException("No se pudo capturar el perfil.");
            }
        }
        finally {
            AppWindow.Resize(size);
            Render(original.Profile!);
        }
    }

    internal async Task<object> CheckFriendsAsync()
    {
        if (socialEntry == null || !socialEntry.IsLoaded) throw new IOException("Falta el acceso a Amigos.");
        if (profileButton?.IsLoaded != true || sidebarIdentity != null)
            throw new IOException("Falta el acceso local al perfil.");
        new ButtonAutomationPeer(profileButton).Invoke();
        static Button? FindAction(DependencyObject parent, string id) {
            if (parent is Button b && AutomationProperties.GetAutomationId(b) == id) return b;
            for (int i = 0; i < VisualTreeHelper.GetChildrenCount(parent); i++)
                if (FindAction(VisualTreeHelper.GetChild(parent, i), id) is { } found) return found;
            return null;
        }
        static FrameworkElement? FindControl(DependencyObject parent, string id) {
            if (parent is FrameworkElement view && AutomationProperties.GetAutomationId(view) == id) return view;
            for (int i = 0; i < VisualTreeHelper.GetChildrenCount(parent); i++)
                if (FindControl(VisualTreeHelper.GetChild(parent, i), id) is { } found) return found;
            return null;
        }
        async Task Native(string route, string? action = null, Func<bool>? extra = null)
        {
            for (int i = 0; i < 160; i++) {
                if (friendsRoute == route && socialBrowser == null && (extra?.Invoke() ?? true)) {
                    if (action == null) return;
                    if ((shareLayer ?? socialLayer) is { } layer && FindAction(layer, "friends." + action) is { IsLoaded: true, IsEnabled: true } button) {
                        new ButtonAutomationPeer(button).Invoke();
                        return;
                    }
                }
                await Task.Delay(100);
            }
            throw new IOException($"Falta la vista nativa {route} / {action}. Estado {friendsRoute}, {socialPhase}.");
        }
        FormNode? Node(string route, string key) => friendsForms.GetValueOrDefault(route) is { } shown ? shown.Nodes.Concat(shown.Sheet?.Nodes ?? [])
            .FirstOrDefault(n => n.Key == key || n.Items?.Any(x => x.Key == key) == true) : null;
        async Task Capture(string name)
        {
            if (!Environment.GetCommandLineArgs().Contains("--social-capture")) return;
            await Task.Delay(450);
            await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), name + ".png"));
        }
        await Native("friends", extra: () => friendsScroll?.ActualWidth > 0);
        if (profileButton.ActualWidth <= 0 || socialLayer?.Parent != socialHost || Grid.GetColumn(socialHost) != 1 ||
            Grid.GetRow(socialLayer) != 2 || socialLayer.ActualWidth > Math.Min(SocialContract.DrawerWidth, socialHost.ActualWidth) + 1 ||
            socialLayer.HorizontalAlignment != HorizontalAlignment.Right || SocialPageOpen ||
            pageScroll.Visibility != Visibility.Visible && searchSurface.Visibility != Visibility.Visible)
            throw new IOException("Amigos cubre la barra lateral.");
        var probe = System.Text.Json.JsonSerializer.SerializeToElement("prueba-local");
        await friendsStore.AccessAsync("write", "test", probe);
        if (await friendsStore.AccessAsync("read", "test") is not System.Text.Json.JsonElement stored || stored.GetString() != "prueba-local")
            throw new IOException("Falló la lectura protegida.");
        await friendsStore.AccessAsync("delete", "test");
        await Native("friends", "search");
        await Native("search", "back");
        await Native("friends");
        var args = Environment.GetCommandLineArgs();
        var pos = Array.IndexOf(args, "--social-test-port");
        var account = false;
        var reader = false;
        bool banner = args.Contains("--social-banner");
        bool layout = args.Contains("--social-layout") && args.Contains("--social-capture");
        if (pos >= 0 && pos + 1 < args.Length && int.TryParse(args[pos + 1], out int port) && port is >= 1024 and <= 65535) {
            if (args.Contains("--social-capture")) {
                await Task.Delay(400);
                await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "welcome-native.png"));
            }
            await Native("friends", "login");
            FormNode? AccessNode(string key) => Node("auth", key);
            await Native("auth", extra: () => AccessNode("local") != null);
            if (friendsForms["auth"].Nodes.Any(n => (n.Text + n.Label).Contains("127.0.0.1"))) throw new IOException("Se mostró una dirección técnica.");
            if (args.Contains("--social-capture")) {
                await Task.Delay(350);
                await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "access-native.png"));
            }
            await Native("auth", "form.switch");
            await Native("auth", extra: () => AccessNode("terms") != null);
            async Task Fill(string key, string value) {
                switch (FindControl(socialLayer!, "friends.form." + key)) {
                    case PasswordBox secret: secret.Password = value; break;
                    case TextBox box: box.Text = value; break;
                    default: throw new IOException("Falta el campo " + key);
                }
                await Native("auth", extra: () => AccessNode(key) is { } sent && (key == "password" ? sent.Seq > 0 && sent.Value.ValueKind == System.Text.Json.JsonValueKind.Undefined : sent.Written == value));
            }
            var handle = layout ? "aurora" : "win_" + Guid.NewGuid().ToString("N")[..8];
            await Fill("email", banner || layout ? "moderador@example.test" : handle + "@example.test");
            await Fill("password", "Solo-para-pruebas");
            await Fill("handle", handle);
            if (layout) {
                await Fill("name", "Aurora Ríos");
                ((RadioButton)FindControl(socialLayer!, "friends.form.visibility.public")!).IsChecked = true;
            }
            await Native("auth", "form.submit");
            await Native("auth", extra: () => friendsView?.Error == "Lee y acepta las normas para crear tu perfil.");
            Ui.Find<ToggleSwitch>(FindControl(socialLayer!, "friends.form.terms")!)!.IsOn = true;
            await Native("auth", extra: () => AccessNode("terms")?.Value.ValueKind == System.Text.Json.JsonValueKind.True);
            if (args.Contains("--social-capture"))
                await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "register-native.png"));
            await Native("auth", "form.submit");
            await Native("mine", extra: () => friendsView?.Profile?.Link?.StartsWith("openfy-profile:v1:") == true);
            await Native("mine", "copy");
            for (int i = 0; i < 40 && DialogButton("CloseButton") == null; i++) await Task.Delay(50);
            if (DialogButton("CloseButton") is not { } dismiss) throw new IOException("No se abrió el enlace.");
            new ButtonAutomationPeer(dismiss).Invoke();
            await Task.Delay(400);
            await Native("mine", "edit");
            FormView? Editor() => friendsForms.GetValueOrDefault("edit");
            FormNode? EditNode(string key) => Editor()?.Nodes.Concat(Editor()!.Sheet?.Nodes ?? []).FirstOrDefault(n => n.Key == key);
            FrameworkElement? SheetControl(string id) => VisualTreeHelper.GetOpenPopupsForXamlRoot(root.XamlRoot)
                .Select(p => p.Child == null ? null : FindControl(p.Child, id)).FirstOrDefault(x => x != null);
            async Task Sheet(string? key) => await Native("edit", extra: () => Editor() is { } form && form.Sheet?.Key == key &&
                (key == null ? VisualTreeHelper.GetOpenPopupsForXamlRoot(root.XamlRoot).Count == 0 : SheetControl("friends.form.sheet")?.IsLoaded == true));
            async Task Press(string id) {
                await Native("edit", extra: () => SheetControl("friends.form." + id) is Button { IsLoaded: true, IsEnabled: true });
                new ButtonAutomationPeer((Button)SheetControl("friends.form." + id)!).Invoke();
            }
            async Task Shot(string name) {
                if (!args.Contains("--social-capture")) return;
                await Task.Delay(450);
                await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), name + ".png"));
            }
            async Task Media(string kind, string file) {
                await Native("edit", "form.portrait." + kind);
                await Sheet("menu");
                FormInput("edit", "@dismiss");
                await Sheet(null);
                await OpenFormMediaAsync(await global::Windows.Storage.StorageFile.GetFileFromPathAsync(file), kind == "banner");
                await Sheet("crop");
                await Shot("crop-" + kind);
                await Press("crop.save");
                await Sheet(null);
                await Native("edit", extra: () => kind == "banner" ? EditNode("portrait")?.Banner != null : EditNode("portrait")?.Avatar != null);
            }
            await Native("edit", extra: () => EditNode("portrait") != null);
            await Native("edit", "form.portrait.banner");
            await Sheet("menu");
            if (EditNode("mediaView")?.Disabled != true || EditNode("mediaRemove")?.Disabled != true) throw new IOException("El menú de banner ofrece acciones sin imagen.");
            await Shot("edit-menu");
            FormInput("edit", "@dismiss");
            await Sheet(null);
            await Native("edit", "form.song");
            await Sheet("songs");
            await Shot("edit-songs");
            FormInput("edit", "@dismiss");
            await Sheet(null);
            var assets = Path.Combine(AppContext.BaseDirectory, "Assets", "ScenesPlayer", "scenes");
            if (banner) {
                // Two solid GIF frames, 12 by 4 pixels, generated locally with gifenc.
                var gif = Path.Combine(ViewModels.MainViewModel.StateDirectory(), "banner.gif");
                await File.WriteAllBytesAsync(gif, Convert.FromBase64String("R0lGODlhDAAEAPAAAPjstvbYsyH/C05FVFNDQVBFMi4wAwEAAAAh+QQAKAAAACwAAAAADAAEAAAIDgABCBxIsKDBgwgTDgwIACH5BAAoAAAALAAAAAAMAAQAgPjstvbYswgOAAMIHEiwoMGDCBMODAgAOw=="));
                await Media("banner", gif);
            }
            await Media("avatar", Path.Combine(assets, "3d-lotus-pond.webp"));
            if (layout && !banner) await Media("banner", Path.Combine(assets, "3d-sky-lanterns.webp"));
            ((TextBox)FindControl(socialLayer!, "friends.form.bio")!).Text = "Música para el camino";
            await Native("edit", extra: () => EditNode("bio")?.Written == "Música para el camino");
            await Shot("edit-native");
            await Native("edit", "form.submit");
            await Native("mine", extra: () => sidebarIdentity?.Bio == "Música para el camino" && profilePhoto != null);
            if (banner) {
                await Native("mine", extra: () => profileLight && bannerImage?.Source != null);
                if (bannerPaused) await Native("mine", "motion");
                await Native("mine", extra: () => bannerTimer?.IsEnabled == true);
                var first = bannerImage!.Source;
                await Native("mine", extra: () => bannerImage.Source != first);
                await Native("mine", "motion");
                await Native("mine", extra: () => bannerTimer?.IsEnabled == false);
                await Task.Delay(250);
                var still = bannerImage.Source;
                await Task.Delay(350);
                if (still != bannerImage.Source) throw new IOException("El banner no quedó en pausa.");
            }
            await Native("mine", "privacy");
            FormNode? PrivacyNode(string key) => friendsForms.GetValueOrDefault("privacy")?.Nodes.FirstOrDefault(n => n.Key == key);
            await Native("privacy", extra: () => PrivacyNode("submit") != null);
            if (socialBrowser != null) throw new IOException("Privacidad abrió un navegador.");
            FormInput("privacy", "audience.last", "selected");
            await Native("privacy", "form.audience.last.find");
            await Native("privacy", extra: () => PrivacyNode("audience.last.query") != null && PrivacyNode("submit")?.Disabled != true);
            if (args.Contains("--social-capture")) {
                await Task.Delay(400);
                await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "privacy.png"));
            }
            FormInput("privacy", "audience.last", "onlyMe");
            FormInput("privacy", "discover", false);
            await Native("privacy", extra: () => PrivacyNode("discover")?.Value.ValueKind == JsonValueKind.False && PrivacyNode("audience.last.query") == null);
            await Native("privacy", "form.submit");
            await Native("mine", extra: () => friendsScroll?.IsLoaded == true && profilePalette != null);
            await Native("mine", extra: () => !frameTintAnimating && profileTint != null &&
                frameBackground.Color == ArtistThemes.Color(profileTint.Background) &&
                (friendsView?.Profile?.Banner == null || bannerImage?.Source != null && profileCoverTheme != null));
            CheckClayTopBar(true);
            var profileScroll = friendsScroll;
            var brushes = pageBrushes;
            bool SamePageTheme() => brushes != null && pageBrushes == brushes && profileTint != null &&
                profilePalette != null && frameBackground.Color == ArtistThemes.Color(profileTint.Background);
            await Native("mine", "backToFriends");
            await Native("friends", extra: () => friendsScroll?.IsLoaded == true);
            await Native("friends", extra: () => !frameTintAnimating);
            CheckClayTopBar(true);
            if (profileScroll == null || !profileScroll.IsLoaded || !SocialPageOpen || !SamePageTheme() ||
                savedPage?.Scroll != profileScroll || pageScroll.Visibility == Visibility.Visible)
                throw new IOException($"El panel de Amigos sustituyó al perfil. Página {SocialPageOpen}, anterior {profileScroll?.IsLoaded}, posición {savedPage?.Scroll == profileScroll}, color {SamePageTheme()}, fondo {pageScroll.Visibility}.");
            if (drawerColors == null || socialLayer!.Background != (PlaybackGlassEnabled ? sidePanelGlass : drawerColors.Panel) ||
                Ui.IsMinimal && (socialLayer.CornerRadius.TopLeft != 0 || socialLayer.Margin.Bottom != 0) ||
                Ui.IsClay && socialHost.ActualWidth >= SocialContract.DrawerWidth + 24 && socialLayer.Shadow == null ||
                drawerColors.Top.Color != pageBrushes!.Top.Color || drawerColors.Deep.Color != pageBrushes.Deep.Color ||
                drawerColors.Accent.Color != pageBrushes.Text.Color || drawerColors.OnAccent.Color != pageBrushes.Deep.Color ||
                FindAction(socialLayer, "friends.friends")?.BorderBrush != drawerColors.Accent ||
                FindAction(socialLayer, "friends.private")?.Background != (Brush)(Ui.IsClay ? drawerColors.Relief : Ui.IsMinimal ? drawerColors.Deep : drawerColors.Lift))
                throw new IOException("El panel no adoptó los colores del perfil.");
            if (Ui.IsGlass) {
                var original = model.Settings.Transparency;
                try {
                    foreach (var mode in new[] { "off", "on" }) {
                        model.Settings.Transparency = mode;
                        UpdatePlaybackTransparency();
                        if (socialLayer.Background != (mode == "on" ? sidePanelGlass : drawerColors.Panel))
                            throw new IOException("Amigos no respetó la transparencia.");
                    }
                } finally {
                    model.Settings.Transparency = original;
                    UpdatePlaybackTransparency();
                }
            }
            if (!Run("queue") || !queueVisible || !Run("close") || queueVisible || !socialOpen)
                throw new IOException("La cola no respondió dentro de Amigos.");
            await Native("friends", "search");
            await Native("search", extra: () => friendsSearch?.IsLoaded == true);
            if (friendsSearch!.Foreground != drawerColors.Text || friendsSearch.Background != drawerColors.Lift)
                throw new IOException("El buscador no adoptó los colores del perfil.");
            if (args.Contains("--social-capture")) {
                await Task.Delay(350);
                await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "friends-search.png"));
            }
            if (!Run("back")) throw new IOException("No se pudo volver de la búsqueda.");
            await Native("friends");
            Run("forward");
            await Native("search", "close");
            await Native("mine", extra: () => !frameTintAnimating);
            if (friendsScroll != profileScroll || !SamePageTheme() || !profileScroll.IsLoaded)
                throw new IOException($"Se perdió el perfil al cerrar la búsqueda. Vista {friendsScroll == profileScroll}, color {SamePageTheme()}, cargada {profileScroll.IsLoaded}.");
            new ButtonAutomationPeer(socialEntry).Invoke();
            await Native("friends");
            if (args.Contains("--social-capture")) {
                await Task.Delay(350);
                await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "friends-over-profile.png"));
            }
            await Native("friends", "near");
            await Native("near", extra: () => Node("near", "invite") != null && Node("near", "radar") == null);
            if (FindAction(socialLayer!, "friends.form.invite") is not { } invite || invite.Background == null || socialRadio != null)
                throw new IOException("No se respetó la detección desactivada.");
            await Native("near", "form.invite");
            await Native("near", extra: () => Node("near", "qr")?.Bits?.Length > 400 && Node("near", "submit")?.Disabled == false);
            await Capture("near");
            var symbol = Node("near", "qr")!;
            var invitation = Node("near", "code")!.Text!;
            // A picture of the code goes through the same reader as the one a person chooses.
            const int dot = 6;
            int side = (symbol.Size + 8) * dot;
            var pixels = new byte[side * side * 4];
            Array.Fill(pixels, (byte)255);
            for (int y = 0; y < symbol.Size * dot; y++)
                for (int x = 0; x < symbol.Size * dot; x++)
                    if (symbol.Bits![y / dot * symbol.Size + x / dot] == '1') pixels.AsSpan(((y + 4 * dot) * side + x + 4 * dot) * 4, 3).Clear();
            var shot = Path.Combine(ViewModels.MainViewModel.StateDirectory(), "invitation.png");
            File.WriteAllBytes(shot, []);
            var image = await global::Windows.Storage.StorageFile.GetFileFromPathAsync(shot);
            using (var output = await image.OpenAsync(global::Windows.Storage.FileAccessMode.ReadWrite))
            {
                var encoder = await global::Windows.Graphics.Imaging.BitmapEncoder.CreateAsync(global::Windows.Graphics.Imaging.BitmapEncoder.PngEncoderId, output);
                encoder.SetPixelData(global::Windows.Graphics.Imaging.BitmapPixelFormat.Bgra8, global::Windows.Graphics.Imaging.BitmapAlphaMode.Ignore, (uint)side, (uint)side, 96, 96, pixels);
                await encoder.FlushAsync();
            }
            if (await DecodePictureAsync(image) != invitation) throw new IOException("El lector no reconoció la imagen.");
            await Native("near", "form.scan");
            for (int i = 0; i < 40 && closeScanner == null; i++) await Task.Delay(50);
            if (closeScanner == null) throw new IOException("No se abrió el lector de invitaciones.");
            await Capture("scanner");
            closeScanner();
            for (int i = 0; i < 40 && closeScanner != null; i++) await Task.Delay(50);
            PostSocial(new { action = "scan", value = invitation, visit = socialVisit });
            await Native("near", extra: () => Node("near", "keep") != null && Node("near", "invitation")?.Written == invitation);
            reader = true;
            await Native("near", "form.back");
            await Native("friends", "incoming");
            await Native("incoming", "followers");
            await Native("followers", "following");
            await Native("following", "friends");
            await Native("friends");
            if (args.Contains("--social-capture")) {
                await Task.Delay(450);
                await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "friends-drawer.png"));
            }
            await Native("friends", "search");
            await Native("search", extra: () => friendsSearch?.IsLoaded == true);
            friendsSearch!.Text = "@" + sidebarIdentity!.Handle;
            await Native("search", "submit");
            await Native("search", extra: () => friendsView is { Searched: true });
            await Native("search", "back");
            await Native("friends", "private");
            await Native("friends", extra: () => friendsView is { Minutes: > 0, Pending: false });
            account = model.SocialSigned && File.Exists(ViewModels.MainViewModel.SocialFlag);
            if (!account) throw new IOException("No se activó la protección de actividad.");
        }
        await Native("friends", "close");
        if (account) {
            await Native("mine");
            CloseFriends();
        }
        await Native("", extra: () => !socialOpen);
        OpenFriends();
        if (drawerColors != null) throw new IOException("Se conservó la paleta después de salir del perfil.");
        await Native("friends", extra: () => !account || friendsView?.Minutes > 0);
        CloseFriends();
        if (account) {
            await Native("");
            if (args.Contains("--social-measure")) {
                await File.WriteAllTextAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "closed.flag"), "1");
                await Task.Delay(10000);
            }
            if (sidebarIdentity == null || !AutomationProperties.GetName(profileButton).Contains("@" + sidebarIdentity.Handle))
                throw new IOException("Falta la identidad en la barra lateral.");
            var sampleSong = new YouTubeSong("qaProfile01", "Horizonte", ["Aurora Ríos"], null, null, 189);
            foreach (var (target, _) in new[] {
                ("mine", ""), ("edit", ""),
                ("privacy", ""), ("account", ""), ("backup", "")
            }) {
                if (target == "mine" && args.Contains("--social-capture")) {
                    if (layout) SetProfileIdentity(sidebarIdentity! with { Anthem = sampleSong });
                    await Task.Delay(500);
                    if (await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "profile-shortcut.png")) == null)
                        throw new IOException("No se pudo capturar el acceso al perfil.");
                }
                new ButtonAutomationPeer(profileButton).Invoke();
                for (int i = 0; i < 60 && profileCard?.Content is not FrameworkElement { IsLoaded: true }; i++)
                    await Task.Delay(50);
                if (profileCard?.Content is not FrameworkElement { IsLoaded: true } card || socialOpen ||
                    FindAction(card, target is "edit" or "backup" ? "profile.mine" : "profile." + target) is not { } action)
                    throw new IOException("No se encontró la acción del perfil: " + target);
                if (FindAction(card, "profile.edit") != null)
                    throw new IOException("La tarjeta repite el acceso a Editar perfil.");
                if (target == "mine" && args.Contains("--social-capture")) {
                    for (int i = 0; i < 40 && sidebarIdentity?.Banner != null && profileCoverTheme == null; i++) await Task.Delay(100);
                    await Task.Delay(550);
                    var theme = profileCoverTheme ?? sidebarIdentity?.Theme;
                    if (theme == null || (sidebarIdentity?.Banner != null && profileCoverTheme == null) ||
                        cardBrushes?.Top.Color != ArtistThemes.Color(theme["--of-top"]) ||
                        cardBrushes.Text.Color != ArtistThemes.Color(theme["--text"]) || socialBrowser != null || profileTint != null)
                        throw new IOException("La tarjeta perdió la paleta o cambió la página que queda detrás.");
                    if (await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "profile-card.png")) == null)
                        throw new IOException("No se pudo capturar la tarjeta de perfil.");
                }
                new ButtonAutomationPeer(action).Invoke();
                if (target is "edit") await Native("mine", "edit");
                if (target == "backup") { await Native("mine"); FriendsCommand("backup"); }
                if (target == "mine") await Native("mine", extra: () => friendsScroll?.IsLoaded == true);
                else if (target == "edit") await Native("edit", extra: () => friendsForms.GetValueOrDefault("edit")?.Nodes.Any(n => n.Key == "portrait") == true);
                else if (target == "privacy") await Native("privacy", extra: () => friendsForms.GetValueOrDefault("privacy")?.Nodes.Any(n => n.Key == "submit") == true);
                else await Native(target, extra: () => Node(target, target == "account" ? "signout" : "submit") != null);
                if (target == "mine") {
                    if (layout) {
                        SetProfileIdentity(sidebarIdentity! with { Anthem = null });
                        await CheckProfileLayoutAsync(sampleSong);
                        await Native("mine", extra: () => friendsScroll?.IsLoaded == true);
                    }
                    if (sidebarIdentity?.Anthem != null) {
                        if (nativeAnthem == null) throw new IOException("Falta la canción de perfil.");
                        if (model.Playing) throw new IOException("La canción se inició sin pulsar reproducir.");
                    }
                    if (args.Contains("--social-capture")) {
                        await Task.Delay(800);
                        if (profileTint == null || frameBackground.Color != ArtistThemes.Color(profileTint.Background))
                            throw new IOException("El marco no adoptó el color del perfil.");
                        if (Grid.GetRow(socialLayer) != 0 || Grid.GetRowSpan(socialLayer) != 3 || topbarBack.Visibility != Visibility.Visible)
                            throw new IOException("La cabecera no se superpone al banner.");
                        await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "profile.png"));
                        var content = (StackPanel)friendsScroll!.Content;
                        content.MinHeight = friendsScroll.ActualHeight * 2;
                        content.UpdateLayout();
                        friendsScroll.ChangeView(null, (bannerArt?.ActualHeight ?? 300) + 115, null, true);
                        for (int i = 0; !profileScrolled && i < 35; i++) await Task.Delay(70);
                        if (!profileScrolled || topbarArtistName?.Text != sidebarIdentity?.Name ||
                            profileCanPlay != (sidebarIdentity?.Anthem != null) || model.Playing)
                            throw new IOException("No se mostró el nombre al desplazar el perfil.");
                        await Task.Delay(350);
                        CheckClayTopBar(true);
                        await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "profile-compact.png"));
                        friendsScroll.ChangeView(null, 0, null, true);
                        content.MinHeight = 0;
                        await Task.Delay(300);
                        if (profileScrolled) throw new IOException("La barra no volvió al estado inicial.");
                        CheckClayTopBar(true);
                        if (AppWindow.TitleBar.BackgroundColor != frameBackground.Color)
                            throw new IOException("El título de Windows perdió el color del banner.");
                        var originalPalette = profilePalette;
                        await Native("mine", "share");
                        await Native("share", extra: () => Node("share", "tab") != null);
                        await Task.Delay(350);
                        if (profileTint == null || !content.IsLoaded || !friendsScroll.IsLoaded || shareLayer?.Parent != root ||
                            shareLayer.ActualWidth != root.ActualWidth || shareLayer.ActualHeight != root.ActualHeight ||
                            shareSheet?.Opacity != 1 || shareSheet.ActualWidth > 621 || originalPalette == null)
                            throw new IOException("El selector no se superpone al marco completo del perfil.");
                        var surface = originalPalette["--of-surface"];
                        if ((shareSheet.Background as SolidColorBrush)?.Color != ArtistThemes.Color(surface))
                            throw new IOException("El selector perdió el color del banner.");
                        await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "share-playlist.png"));
                        await Native("share", "form.back");
                        await Native("mine");
                        if (shareLayer != null || profilePalette != originalPalette || !content.IsLoaded ||
                            AppWindow.TitleBar.BackgroundColor != frameBackground.Color)
                            throw new IOException("Cerrar el selector reinició el perfil.");
                        if (layout) {
                            await Native("mine", "bannerShare");
                            await Native("share", "form.back", () => Node("share", "tab") != null);
                            await Native("mine");
                            if (FindAction(content, "friends.bannerShare")?.FocusState is null or FocusState.Unfocused ||
                                friendsScroll.VerticalOffset > 1 || !content.IsLoaded)
                                throw new IOException("El selector perdió el acceso del banner al cerrarse.");
                        }
                        if (friendsView?.Profile?.Lists is null or []) {
                            var sea = Enumerable.Range(0, 4).Select(i => new YouTubeSong("qaSong0000" + i, "Marea " + (i + 1), ["Aurora Ríos"], "Costa", null, 180 + i)).ToArray();
                            await model.Api.SendAsync<JsonElement>("api/library-backup", HttpMethod.Post,
                                new LibraryBackup([], [new("aaaaaaaa-0000-4000-8000-000000000001", "Ruta de la costa", sea.Select(x => "youtube:" + x.VideoId).ToList())], sea));
                            await model.RefreshAsync();
                            await Native("mine", "share");
                            FormNode? Local() => friendsForms.GetValueOrDefault("share")?.Nodes.FirstOrDefault(n => n.Key.StartsWith("local."));
                            await Native("share", extra: () => Local()?.Disabled == false);
                            await Native("share", "form." + Local()!.Key);
                            await Native("share", extra: () => Node("share", "audience") != null);
                            FormInput("share", "audience", "friends");
                            await Native("share", extra: () => Node("share", "submit")?.Disabled == false);
                            await Capture("share-permissions");
                            await Native("share", "form.submit");
                            await Native("share", extra: () => Node("share", "copyLink") != null && Node("share", "track.3") != null);
                            await Capture("share-published");
                            await Native("share", "form.back");
                            await Native("share", "form.back", () => Node("share", "tab") != null);
                            await Native("mine", extra: () => friendsView?.Profile?.Lists?.Length == 1);
                        }
                        if (friendsView?.Profile?.Lists?.Length > 0) {
                            await Native("mine", "playlist");
                            await Native("playlist", extra: () => Node("playlist", "track.0") != null);
                            await Task.Delay(700);
                            await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "playlist.png"));
                        }
                    }
                    if (profileTint != null)
                    {
                        new ButtonAutomationPeer(topbarBack).Invoke();
                        await Native("friends");
                        if (profileTint != null || AppWindow.TitleBar.BackgroundColor != Ui.Brush(Ui.P.Bg).Color)
                            throw new IOException("Amigos conservó el color del perfil.");
                    }
                    new ButtonAutomationPeer(navButtons["home"]).Invoke();
                    await Native("");
                    if (profileTint != null) throw new IOException("Inicio conservó el tinte del perfil.");
                    CheckClayTopBar(false);
                    continue;
                }
                if (target == "edit") {
                    FormView? Form() => friendsForms.GetValueOrDefault("edit");
                    bool Opened(string? key) => Form()?.Sheet?.Key == key &&
                        (key != null || VisualTreeHelper.GetOpenPopupsForXamlRoot(root.XamlRoot).Count == 0);
                    var editor = nativeForm;
                    ((TextBox)FindControl(socialLayer!, "friends.form.bio")!).Text = "Borrador del recorrido local";
                    await Native("edit", extra: () => Form()?.Nodes.Any(n => n.Key == "bio" && n.Written == "Borrador del recorrido local") == true);
                    FriendsCommand("friends");
                    await Native("friends", "close");
                    await Native("edit", extra: () => FindControl(socialLayer!, "friends.form.bio") is TextBox { IsLoaded: true, Text: "Borrador del recorrido local" });
                    if (nativeForm != editor) throw new IOException("Se reinició el editor.");
                    if (sidebarIdentity?.Anthem != null && args.Contains("--social-capture")) {
                        await Native("edit", "form.song");
                        await Native("edit", extra: () => Opened("songs"));
                        FormInput("edit", "songCurrent");
                        await Native("edit", extra: () => Opened("clip"));
                        FormInput("edit", "songClip", new { start = 42, held = false });
                        await Native("edit", extra: () => Form()?.Sheet?.Nodes.Any(n => n.Shown?.StartsWith("0:42") == true) == true);
                        if (model.Playing || profileAudio != null) throw new IOException("El editor inició el audio por sí solo.");
                        await Task.Delay(300);
                        await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "clip.png"));
                        FormInput("edit", "@dismiss");
                        await Native("edit", extra: () => Opened(null));
                    }
                }
                if (target == "account") {
                    await Capture("account");
                    await Native("account", "form.signout");
                    await Native("account", extra: () => friendsForms["account"].Sheet?.Key == "leave");
                    await Capture("signout-panel");
                    FormInput("account", "leaveCancel");
                    await Native("account", extra: () => friendsForms["account"].Sheet == null);
                    if (sidebarIdentity == null) throw new IOException("Cancelar cerró la sesión.");
                }
                if (target == "backup") await Capture("backup");
                CloseFriends();
                await Native("");
                for (int i = 0; profileCard != null && i < 30; i++) await Task.Delay(50);
            }
            foreach (var choice in new[] { "PrimaryButton", "SecondaryButton" })
            {
                new ButtonAutomationPeer(profileButton).Invoke();
                await Task.Delay(450);
                if (profileCard?.Content is not FrameworkElement { IsLoaded: true } card || FindAction(card, "profile.signout") is not { } leave)
                    throw new IOException("Falta Cerrar sesión en la tarjeta.");
                new ButtonAutomationPeer(leave).Invoke();
                Button? answer = null;
                for (int i = 0; answer == null && i < 40; i++) {
                    await Task.Delay(50);
                    answer = DialogButton(choice);
                }
                if (answer == null) throw new IOException("No se pidió confirmación para cerrar sesión.");
                await Task.Delay(500);
                if (choice == "PrimaryButton" && args.Contains("--social-capture"))
                    await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "signout-dialog.png"));
                var cancel = DialogButton("PrimaryButton");
                if (cancel?.FocusState is null or FocusState.Unfocused)
                    throw new IOException("El foco inicial no está en Cancelar.");
                if (cancel.Background is SolidColorBrush neutral &&
                    DialogButton("SecondaryButton")?.Background is SolidColorBrush danger && neutral.Color == danger.Color)
                    throw new IOException("Cancelar y Cerrar sesión tienen el mismo fondo.");
                new ButtonAutomationPeer(answer).Invoke();
                for (int i = 0; confirmingSignOut && i < 40; i++) await Task.Delay(50);
                if (choice == "PrimaryButton") {
                    await Task.Delay(700);
                    if (sidebarIdentity == null || !model.SocialSigned) throw new IOException("Cancelar cerró la sesión.");
                    continue;
                }
                for (int i = 0; (sidebarIdentity != null || model.SocialSigned) && i < 100; i++) await Task.Delay(100);
                if (sidebarIdentity != null || profilePhoto != null || profileCover != null || profileCoverTheme != null || model.SocialSigned)
                    throw new IOException("El acceso lateral conservó datos tras cerrar sesión.");
            }
            OpenFriends();
            await Native("friends", extra: () => friendsView is { Signed: false, Returning: false });
            CloseFriends();
        }
        return new { passed = true, account, navigation = account, immersion = account, shortcuts = account, reopened = true, protectedStorage = true, reader, banner, layout = layout && account, sidebar = account };
    }
}
