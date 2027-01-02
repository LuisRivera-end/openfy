using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;
using Openfy.Windows.Services;
using Openfy.Windows.ViewModels;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    private string renderedHomeKey = "";
    private List<UIElement>? cachedHome;
    private string cachedHomeKey = "";
    private readonly Dictionary<string, double> homeOffsets = [];
    private string HomeContentKey() => string.Join('|',
        string.Join(';', socialSummary),
        model.InternetAvailable, model.RecommendationsBusy, model.Recommendations.Error,
        string.Join(';', model.Recommendations.Songs.Select(song => song.VideoId + song.Artwork + song.Title + string.Join(',', song.Artists))),
        string.Join(';', (model.Recommendations.Releases ?? []).Select(release => release.Id + release.Year)),
        string.Join(';', model.Statistics.ByTrack.Where(pair => pair.Value.ListenedMs > 0).Select(pair => pair.Key).Order()),
        string.Join(';', model.RecentListening.Items.Select(card => card.Key + card.Artwork + card.Title + card.Subtitle)),
        model.HomeRecapPeriod?.Id,
        // A new listening checkpoint can change the summary timestamp with identical card content.
        model.HomeRecapPeriod is { } period ? RecapRules.FormatMinutes(period.ListenedMs, I18n.CurrentLocale) : "",
        string.Join(';', RecapRules.CollectCoverUrls(model.HomeRecapSummary, 4)),
        model.IsRecapSeen(model.HomeRecapPeriod?.Id),
        HomeLibraryKey());
    // Every library change replaces model.Library, so the per-song part of the key is rebuilt only when the snapshot changes.
    private object? homeLibraryKeySource;
    private string homeLibraryKey = "";
    private string HomeLibraryKey()
    {
        if (ReferenceEquals(homeLibraryKeySource, model.Library)) return homeLibraryKey;
        homeLibraryKeySource = model.Library;
        return homeLibraryKey = string.Join('|',
            string.Join(';', model.Library.Tracks.Select(track => track.Id + track.Artwork + track.Favorite + track.Title + track.Artist + track.Album + track.AddedAt)),
            string.Join(';', model.Library.SavedSongs.Select(saved => saved.Song.VideoId + saved.Song.Artwork + saved.LocalAudio?.Artwork + saved.Favorite + saved.Song.Title + saved.Song.Album + string.Join(',', saved.Song.Artists) + saved.AddedAt)),
            string.Join(';', model.Library.Playlists.Select(list => list.Id + list.Name + list.Revision)));
    }

    private static Button? FindHomeFocus(DependencyObject node, string name)
    {
        if (node is Button button && AutomationProperties.GetAutomationId(button) == name) return button;
        for (int i = 0; i < VisualTreeHelper.GetChildrenCount(node); i++) if (FindHomeFocus(VisualTreeHelper.GetChild(node, i), name) is { } found) return found;
        return null;
    }

    private IReadOnlyList<SongRow> HomeLibrarySongs() => model.LibrarySongs;

    private void BuildMusicHome()
    {
        renderedHomeKey = HomeContentKey();
        string titleCopy = "Inicio";
        if (Ui.IsClay)
            titleCopy = (VisualCheckGreetingHour ?? DateTime.Now.Hour) switch { < 12 => "Buenos días", < 19 => "Buenas tardes", _ => "Buenas noches" };
        var title = Ui.Heading(titleCopy, 34); title.Margin = new(0, 0, 0, 8); title.CharacterSpacing = -25;
        catalog.Children.Add(title);
        if (socialSummary.Length > 0)
        {
            var friends = Ui.Button("Amigos", () => OpenFriends());
            var lines = new StackPanel { Spacing = 6 };
            lines.Children.Add(Ui.Text("Amigos", 18, true));
            foreach (var item in socialSummary)
            {
                var row = Ui.Text(item, 14);
                row.TextTrimming = TextTrimming.CharacterEllipsis;
                lines.Children.Add(row);
            }
            friends.Content = lines;
            friends.HorizontalAlignment = HorizontalAlignment.Stretch;
            friends.HorizontalContentAlignment = HorizontalAlignment.Left;
            friends.Padding = new(18, 12, 18, 12);
            friends.Margin = new(0, 0, 0, 16);
            catalog.Children.Add(friends);
        }
        if (!model.InternetAvailable)
        {
            var local = HomeLibrarySongs().Where(row => model.IsDownloaded(row.Entry)).OrderByDescending(row => row.AddedAt).ToArray();
            if (local.Length > 0)
            {
                var libraryButton = Ui.Button(I18n.T("nav.library"), () => NavigateLocal("library"));
                catalog.Children.Add(HomeShelf(I18n.T("downloads.pageSubtitle"),
                    local.Take(12).Select(song => HomeSongCard(song, local, true)), libraryButton));
            }
            else
            {
                catalog.Children.Add(Ui.Muted(I18n.T("downloads.emptyTitle"), 14));
                catalog.Children.Add(Ui.PrimaryButton(I18n.T("home.importMusic"), () => _ = model.RunAsync(ImportAsync)));
            }
            return;
        }
        var suggestions = model.Recommendations.Songs.Where(model.IsDiscoverySong).Take(12).Select(song => model.Describe(new("youtube", Song: song))).ToArray();
        var releases = (model.Recommendations.Releases ?? []).Where(release => release.Year == DateTime.Now.Year).Take(12).ToArray();
        var recent = model.RecentListening.Items;
        var recentSongs = recent.Where(card => card.Kind == "song" && card.Item != null).Select(card => model.Describe(card.Item!.Entry)).ToArray();
        var library = HomeLibrarySongs();
        var recapPeriod = model.HomeRecapPeriod;
        var recapCard = recapPeriod != null ? HomeRecapCard(recapPeriod, model.HomeRecapSummary) : null;
        bool hasMusic = library.Count > 0 || recent.Length > 0 || model.Library.Playlists.Count > 0 || suggestions.Length > 0 || recapCard != null;
        if (hasMusic || model.RecommendationsBusy)
        {
            var refresh = Ui.Button(model.RecommendationsBusy ? "Buscando…" : "Actualizar", () => _ = model.RunAsync(() => model.LoadRecommendationsAsync(true)));
            AutomationProperties.SetAutomationId(refresh, "home:suggestions-refresh");
            if (Ui.IsClay) ClayVisuals.StyleTertiary(refresh);
            refresh.IsEnabled = !model.RecommendationsBusy; refresh.Background = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x00)); refresh.BorderThickness = new(0); refresh.Padding = new(8, 0, 8, 0); refresh.FontSize = 12;
            var songCards = suggestions.Select(song => HomeSongCard(song, suggestions, true));
            var cards = (recapCard != null ? new[] { recapCard }.Concat(songCards) : songCards).ToArray();
            if (cards.Length > 0) catalog.Children.Add(HomeShelf("Sugerencias para ti", cards, refresh));
            else if (model.RecommendationsBusy)
            {
                var placeholders = Enumerable.Range(0, 4).Select(_ => (FrameworkElement)new Border { Width = 280, Height = 350, CornerRadius = new(10), Background = Ui.Brush(Ui.P.Raised), Child = Ui.Icon("music", 36), Tag = "home-artwork", Margin = new(8) }).ToArray();
                catalog.Children.Add(HomeShelf("Sugerencias para ti", placeholders, refresh));
            }
            else
            {
                catalog.Children.Add(CatalogSectionHeading("Sugerencias para ti"));
                catalog.Children.Add(Ui.Muted(model.Recommendations.Error ?? "Descubre tu próxima canción a partir de lo que escuchas y guardas.", 13));
                var actions = Ui.Row(refresh, Ui.Button("Buscar música", ReturnToSearch)); catalog.Children.Add(actions);
            }
            if (suggestions.Length > 0 && model.Recommendations.Error is { } failure) catalog.Children.Add(Ui.Muted(failure, 12));
        }
        else
        {
            var empty = new StackPanel { Spacing = 16, Padding = new(0, 30, 0, 36) };
            var icon = Ui.Icon("headphones", 36); icon.HorizontalAlignment = HorizontalAlignment.Left; empty.Children.Add(icon);
            empty.Children.Add(Ui.Heading("¿Qué quieres escuchar?", 24)); empty.Children.Add(Ui.Muted("Busca una canción o añade música de tu PC.", 14));
            empty.Children.Add(Ui.Row(Ui.PrimaryButton("Buscar música", ReturnToSearch), Ui.Button("Importar música", () => _ = model.RunAsync(ImportAsync)))); catalog.Children.Add(empty);
        }
        if (releases.Length > 0) catalog.Children.Add(HomeShelf("Lanzamientos de " + DateTime.Now.Year, releases.Select(release => HomeCollectionCard(release.Title, string.Join(", ", release.Artists.Select(artist => artist.Name)) + " · " + release.Year, release.Artwork, () => _ = model.RunAsync(() => model.AlbumAsync(release.Id)), key: release.Id)).ToArray()));
        if (recent.Length > 0) catalog.Children.Add(HomeShelf("Escuchado recientemente", recent.Select(card => card.Kind == "song" && card.Item != null
            ? HomeSongCard(recentSongs.First(song => song.Key == card.Item.Id), recentSongs, listening: new("song"))
            : HomeCollectionCard(card.Title, card.Subtitle, card.Artwork, () => OpenRecentCollection(card), favorite: card.Kind == "favorites", key: card.Key)).ToArray()));
        var collections = new List<FrameworkElement>();
        var favorites = library.Where(song => song.Favorite).ToArray();
        if (favorites.Length > 0) collections.Add(HomeCollectionCard("Tus favoritas", favorites.Length + " canciones", null, () => NavigateLocal("favorites"), true, "favorites"));
        foreach (var list in model.Library.Playlists.Take(12 - collections.Count))
        {
            var art = list.TrackIds.Select(id => library.FirstOrDefault(song => song.Key == id)?.Artwork).FirstOrDefault(url => url != null);
            collections.Add(HomeCollectionCard(list.Name, "Playlist", art, () => NavigateLocal("playlist", list.Id), key: list.Id));
        }
        if (collections.Count > 0) catalog.Children.Add(HomeShelf("Tus favoritas y playlists", collections));
        MotionUi.StaggerChildren(catalog, maxItems: 6, stepMs: 22, offsetY: 12f);
    }

    private FrameworkElement HomeShelf(string title, IEnumerable<FrameworkElement> cards, Button? action = null)
    {
        var section = new StackPanel { Spacing = 12, Margin = new(0, 0, 0, 18) };
        AutomationProperties.SetName(section, title);
        var heading = new Grid { ColumnSpacing = 12 };
        heading.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) }); heading.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        var label = Ui.Heading(title, 22); label.VerticalAlignment = VerticalAlignment.Center; heading.Children.Add(label);
        // Cards carry an 8 px hover box around the artwork; the negative scroller margin keeps covers on the section edge.
        var row = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = Ui.IsClay ? 12 : 4,
            Padding = Ui.IsClay ? new(16, 12, 16, 20) : new(4)
        };
        foreach (var card in cards) {
            foreach (var button in HomeButtons(card)) AutomationProperties.SetAutomationId(button, title + ":" + AutomationProperties.GetAutomationId(button));
            row.Children.Add(card);
        }
        MotionUi.StaggerChildren(row, maxItems: 6, stepMs: 22, offsetY: 10f);
        var scroll = new ScrollViewer
        {
            Content = row, HorizontalScrollMode = ScrollMode.Enabled, VerticalScrollMode = ScrollMode.Disabled,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
            ZoomMode = ZoomMode.Disabled, IsTabStop = false,
            Margin = Ui.IsClay ? new(-16, -12, -16, -20) : new(-12, -12, -12, -12)
        };
        Button? previous = null, next = null;
        void Move(double direction) => scroll.ChangeView(Math.Clamp(scroll.HorizontalOffset + direction * Math.Max(200, scroll.ViewportWidth * .85), 0, scroll.ScrollableWidth), null, null, !MotionUi.BaseMotion);
        previous = Ui.IconButton("back", "Anterior en " + title, () => Move(-1), 34);
        next = Ui.IconButton("back", "Siguiente en " + title, () => Move(1), 34);
        AutomationProperties.SetAutomationId(previous, title + ":previous"); AutomationProperties.SetAutomationId(next, title + ":next");
        ((FrameworkElement)next.Content).RenderTransformOrigin = new(.5, .5); ((FrameworkElement)next.Content).RenderTransform = new RotateTransform { Angle = 180 };
        var tools = Ui.Row(); if (action != null) tools.Children.Add(action); tools.Children.Add(previous); tools.Children.Add(next); Grid.SetColumn(tools, 1); heading.Children.Add(tools);
        void Measure() { previous.IsEnabled = scroll.HorizontalOffset > 2; next.IsEnabled = scroll.HorizontalOffset < scroll.ScrollableWidth - 2; }
        EventHandler<ScrollViewerViewChangedEventArgs> changed = (_, _) => { homeOffsets[title] = scroll.HorizontalOffset; Measure(); };
        SizeChangedEventHandler resized = (_, _) => Measure();
        RoutedEventHandler loaded = (_, _) => { scroll.ChangeView(homeOffsets.GetValueOrDefault(title), null, null, true); Measure(); };
        KeyEventHandler keys = (_, args) => {
            if (args.Key is not (global::Windows.System.VirtualKey.Left or global::Windows.System.VirtualKey.Right or global::Windows.System.VirtualKey.Home or global::Windows.System.VirtualKey.End)) return;
            var buttons = row.Children.Select(card => FindHomeCard(card)).Where(button => button != null).Cast<Button>().ToArray();
            var focused = FocusManager.GetFocusedElement(root.XamlRoot) as Button; int index = Array.IndexOf(buttons, focused);
            if (index < 0) return;
            int target = args.Key == global::Windows.System.VirtualKey.Home ? 0 : args.Key == global::Windows.System.VirtualKey.End ? buttons.Length - 1 : Math.Clamp(index + (args.Key == global::Windows.System.VirtualKey.Right ? 1 : -1), 0, buttons.Length - 1);
            args.Handled = true; buttons[target].Focus(FocusState.Keyboard); buttons[target].StartBringIntoView(new BringIntoViewOptions { AnimationDesired = WindowsIntegration.AnimationsEnabled });
        };
        scroll.ViewChanged += changed; scroll.SizeChanged += resized; scroll.Loaded += loaded; scroll.KeyDown += keys;
        Ui.OnRelease(scroll, () => { homeOffsets[title] = scroll.HorizontalOffset; scroll.ViewChanged -= changed; scroll.SizeChanged -= resized; scroll.Loaded -= loaded; scroll.KeyDown -= keys; });
        section.Children.Add(heading); section.Children.Add(scroll); return section;
    }

    private static Button? FindHomeCard(DependencyObject node)
    {
        if (node is Button button && Equals(button.Tag, "home-card")) return button;
        if (node is Panel panel) foreach (var child in panel.Children) if (FindHomeCard(child) is { } found) return found;
        return null;
    }

    private static IEnumerable<Button> HomeButtons(DependencyObject node)
    {
        if (node is Button button) yield return button;
        else if (node is Panel panel) foreach (var child in panel.Children) foreach (var nested in HomeButtons(child)) yield return nested;
    }

    /// <summary>Card chrome shared by every home card: a quiet box hover with room around the artwork, never a pill.</summary>
    private static void HomeCardChrome(Button button)
    {
        if (Ui.IsClay)
        {
            button.Padding = new(10);
            ClayVisuals.StyleButton(button, radius: ClayVisuals.ContainerRadius);
            button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            button.VerticalAlignment = VerticalAlignment.Top;
            button.Tag = "home-card";
            return;
        }
        button.Padding = new(8); button.CornerRadius = new(9); button.BorderThickness = new(0); button.Background = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x00));
        button.HorizontalContentAlignment = HorizontalAlignment.Stretch; button.VerticalAlignment = VerticalAlignment.Top; button.Tag = "home-card";
        button.Resources["ButtonBackgroundPointerOver"] = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x0D)); button.Resources["ButtonBackgroundPressed"] = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x08));
        MotionUi.AttachTactile(button, TactileKind.Card);
    }

    private static global::Windows.UI.Color Tint(string? hex)
    {
        var color = Ui.Brush(hex is { Length: 7 } ? hex : "#28483E").Color;
        // Deep enough for white text at AA contrast, still recognisably the cover's colour.
        static byte Mix(byte value) => (byte)(value * .32 + 9 * .68);
        return global::Windows.UI.Color.FromArgb(255, Mix(color.R), Mix(color.G), Mix(color.B));
    }

    private void OpenRecentCollection(RecentCard card)
    {
        if (card.Kind == "favorites") { NavigateLocal("favorites"); return; }
        if (card.Id == null) return;
        if (card.Kind == "playlist") { NavigateLocal("playlist", card.Id); return; }
        bool catalog = card.Id.StartsWith("youtube:", StringComparison.Ordinal);
        var id = catalog ? card.Id[8..] : card.Id;
        if (card.Kind == "album") { if (catalog) _ = model.RunAsync(() => model.AlbumAsync(id)); else LocalAlbum(id); }
        if (card.Kind == "artist") { if (catalog) _ = model.RunAsync(() => model.ArtistAsync(id)); else LocalArtist(id); }
    }

    private FrameworkElement HomeSongCard(SongRow song, SongRow[] collection, bool featured = false, ListeningContext? listening = null)
    {
        double width = featured ? 280 : 180;
        var card = new Grid { VerticalAlignment = VerticalAlignment.Top };
        var content = new Grid { Width = width };
        var copy = new StackPanel { Spacing = 3 };
        var name = CatalogTruncatedText(song.Title, featured ? 19 : 14, true);
        if (featured) { name.TextWrapping = TextWrapping.Wrap; name.MaxLines = 2; name.LineHeight = 25; name.Foreground = Ui.Brush("#FFFFFF"); }
        copy.Children.Add(name); var artist = CatalogTruncatedText(song.Artist, featured ? 13 : 12); if (featured) artist.Foreground = Ui.Brush("#E0E0E5"); copy.Children.Add(artist);
        double badgeSize = featured ? 40 : 32;
        var playIcon = Ui.Icon("play", featured ? 18 : 16);
        playIcon.HorizontalAlignment = HorizontalAlignment.Center;
        playIcon.VerticalAlignment = VerticalAlignment.Center;
        var playBadge = new Border
        {
            Width = badgeSize,
            Height = badgeSize,
            CornerRadius = new(badgeSize / 2),
            IsHitTestVisible = false,
            HorizontalAlignment = HorizontalAlignment.Right,
            VerticalAlignment = featured ? VerticalAlignment.Top : VerticalAlignment.Bottom,
            Margin = featured ? new(0, 14, 14, 0) : new(0, 0, 10, 10),
            Child = playIcon,
            Tag = ClayVisuals.KeepGeometryTag
        };
        if (featured)
        {
            // The full square cover sits on top; the lower band continues in the cover's own colour,
            // so nothing is cropped to fit a portrait card.
            var surface = new Border { Width = width, Height = 350, CornerRadius = new(Ui.IsClay ? ClayVisuals.ArtRadius : 10), Background = new SolidColorBrush(Tint(null)), Tag = "home-artwork" };
            var layers = new Grid(); surface.Child = layers;
            var shade = new LinearGradientBrush { StartPoint = new(0, 0), EndPoint = new(0, 1) };
            void Paint(global::Windows.UI.Color tint)
            {
                ((SolidColorBrush)surface.Background).Color = tint; shade.GradientStops.Clear();
                shade.GradientStops.Add(new() { Color = global::Windows.UI.Color.FromArgb(0, tint.R, tint.G, tint.B), Offset = 0 });
                shade.GradientStops.Add(new() { Color = global::Windows.UI.Color.FromArgb(214, tint.R, tint.G, tint.B), Offset = .45 });
                shade.GradientStops.Add(new() { Color = tint, Offset = .72 });
            }
            Paint(Tint(null));
            var artwork = CatalogArtworkView(song.Artwork, width, shelf: true, palette: colors => Paint(Tint(colors.FirstOrDefault()))); artwork.Height = width; artwork.VerticalAlignment = VerticalAlignment.Top; artwork.CornerRadius = new(Ui.IsClay ? ClayVisuals.ArtRadius : 10, Ui.IsClay ? ClayVisuals.ArtRadius : 10, 0, 0); artwork.Tag = "home-artwork"; layers.Children.Add(artwork);
            copy.Padding = new(18, 0, 50, 20); copy.VerticalAlignment = VerticalAlignment.Bottom;
            layers.Children.Add(new Border { Height = 190, Background = shade, VerticalAlignment = VerticalAlignment.Bottom, Child = copy, Tag = "home-artwork" });
            layers.Children.Add(playBadge);
            content.Children.Add(surface);
        }
        else
        {
            var artwork = CatalogArtworkView(song.Artwork, width, shelf: true); artwork.Height = width; artwork.Tag = "home-artwork"; artwork.CornerRadius = new(Ui.IsClay ? ClayVisuals.ArtRadius : 8);
            var artworkHost = new Grid { Width = width, Height = width };
            artworkHost.Children.Add(artwork);
            artworkHost.Children.Add(playBadge);
            copy.Padding = new(0, 10, 30, 2);
            content.RowDefinitions.Add(new() { Height = GridLength.Auto }); content.RowDefinitions.Add(new() { Height = GridLength.Auto });
            content.Children.Add(artworkHost); Grid.SetRow(copy, 1); content.Children.Add(copy);
        }
        var play = Ui.Button(song.Title, () => _ = model.RunAsync(() => model.PlayAsync(song, collection, listening)), "Reproducir " + song.Title);
        HomeCardChrome(play);
        Border? clayHighlight = null;
        if (Ui.IsClay)
        {
            play.Padding = new(0);
            play.Content = ClayVisuals.WrapWithHighlight(content, new(ClayVisuals.ContainerRadius), new(10), out clayHighlight);
        }
        else
        {
            play.Content = content;
        }
        card.Children.Add(play);
        if (Ui.IsClay)
        {
            ClayVisuals.AttachSiblingShadow(card, play, (float)ClayVisuals.ContainerRadius, isChrome: false, blurRadius: 20f, offsetY: 7f);
            ClayVisuals.AttachPressed(play, clayHighlight);
        }
        ToolTipService.SetToolTip(play, song.Title + "\n" + song.Artist);
        AutomationProperties.SetAutomationId(play, song.Key);
        var menu = Ui.IconButton("more", "Opciones de " + song.Title, () => { }, 32); menu.HorizontalAlignment = HorizontalAlignment.Right; menu.VerticalAlignment = VerticalAlignment.Bottom; menu.Margin = featured ? new(0, 0, 18, 24) : new(0, 0, Ui.IsClay ? 8 : 4, Ui.IsClay ? ClayVisuals.ArtRadius : 12); if (featured) { menu.Background = Ui.Brush("#00000066"); menu.Foreground = Ui.Brush("#FFFFFF"); Ui.Tint((FrameworkElement)menu.Content, menu.Foreground); }
        AutomationProperties.SetAutomationId(menu, "options:" + song.Key);
        RoutedEventHandler open = (_, _) => SongMenu(song, listening).ShowAt(menu); menu.Click += open; Ui.OnRelease(menu, () => menu.Click -= open); card.Children.Add(menu);
        bool cardHovered = false, playHovered = false, playFocused = play.FocusState != FocusState.Unfocused;
        bool? lastVisible = null;
        bool lastPlayHovered = false;
        void PaintPlayBadge()
        {
            var palette = Ui.IsClay ? ClayVisuals.EffectivePalette(false) : Ui.P;
            playBadge.CornerRadius = new(badgeSize / 2);
            playBadge.Background = Ui.Brush(playHovered ? palette.AccentHover : palette.Accent);
            Ui.Tint(playIcon, Ui.Brush(palette.OnAccent));
        }
        Appearance.SetStyle(playBadge, PaintPlayBadge);
        MotionUi.EnsureVisual(playBadge, MotionUi.GetOrCreate(playBadge));
        void UpdatePlayBadge(bool instant = false)
        {
            bool visible = cardHovered || playFocused || model.Current?.Key == song.Key;
            if (lastVisible != visible)
            {
                lastVisible = visible;
                MotionUi.SetOpacity(playBadge, visible ? 1f : 0f, durationMs: instant ? 0 : 160, requireRich: false);
            }
            if (lastPlayHovered != playHovered)
            {
                lastPlayHovered = playHovered;
                PaintPlayBadge();
            }
        }
        UpdatePlayBadge(instant: true);
        PointerEventHandler cardEntered = (_, _) => { cardHovered = true; UpdatePlayBadge(); };
        PointerEventHandler cardExited = (_, _) => { cardHovered = false; playHovered = false; UpdatePlayBadge(); };
        PointerEventHandler playEntered = (_, _) => { playHovered = true; UpdatePlayBadge(); };
        PointerEventHandler playExited = (_, _) => { playHovered = false; UpdatePlayBadge(); };
        RoutedEventHandler gotFocus = (_, _) => { playFocused = true; UpdatePlayBadge(); };
        RoutedEventHandler lostFocus = (_, _) => { playFocused = false; UpdatePlayBadge(); };
        System.ComponentModel.PropertyChangedEventHandler currentChanged = (_, args) => { if (args.PropertyName == nameof(model.Current)) UpdatePlayBadge(); };
        RoutedEventHandler cardLoaded = (_, _) =>
        {
            model.PropertyChanged -= currentChanged;
            model.PropertyChanged += currentChanged;
            playFocused = play.FocusState != FocusState.Unfocused;
            UpdatePlayBadge(instant: true);
        };
        RoutedEventHandler cardUnloaded = (_, _) =>
        {
            model.PropertyChanged -= currentChanged;
            cardHovered = false;
            playHovered = false;
            playFocused = false;
            UpdatePlayBadge(instant: true);
        };
        card.PointerEntered += cardEntered;
        card.PointerExited += cardExited;
        card.PointerCanceled += cardExited;
        play.PointerEntered += playEntered;
        play.PointerExited += playExited;
        play.PointerCanceled += playExited;
        play.GotFocus += gotFocus;
        play.LostFocus += lostFocus;
        card.Loaded += cardLoaded;
        card.Unloaded += cardUnloaded;
        if (card.IsLoaded) model.PropertyChanged += currentChanged;
        Ui.OnRelease(card, () =>
        {
            model.PropertyChanged -= currentChanged;
            card.PointerEntered -= cardEntered;
            card.PointerExited -= cardExited;
            card.PointerCanceled -= cardExited;
            play.PointerEntered -= playEntered;
            play.PointerExited -= playExited;
            play.PointerCanceled -= playExited;
            play.GotFocus -= gotFocus;
            play.LostFocus -= lostFocus;
            card.Loaded -= cardLoaded;
            card.Unloaded -= cardUnloaded;
        });
        return card;
    }

    private FrameworkElement HomeCollectionCard(string title, string subtitle, string? artwork, Action action, bool favorite = false, string? key = null)
    {
        var card = new StackPanel { Width = 180, Spacing = 3, Padding = new(0, 0, 0, 2) };
        var art = CatalogArtworkView(artwork, 180, favorite: favorite, shelf: true); art.CornerRadius = new(Ui.IsClay ? ClayVisuals.ArtRadius : 8); art.Margin = new(0, 0, 0, 7); card.Children.Add(art);
        card.Children.Add(CatalogTruncatedText(title, 14, true)); card.Children.Add(CatalogTruncatedText(subtitle, 12));
        var button = Ui.Button(title, () => { MotionUi.CaptureFlight(root, art, art.CornerRadius); action(); });
        HomeCardChrome(button);
        AutomationProperties.SetAutomationId(button, key ?? title);
        ToolTipService.SetToolTip(button, title);
        if (!Ui.IsClay) { button.Content = card; return button; }
        button.Padding = new(0);
        button.Content = ClayVisuals.WrapWithHighlight(card, new(ClayVisuals.ContainerRadius), new(10), out var clayHighlight);
        var wrapped = ClayVisuals.WrapCardWithShadow(button, (float)ClayVisuals.ContainerRadius, isChrome: false, blurRadius: 20f, offsetY: 7f);
        ClayVisuals.AttachPressed(button, clayHighlight);
        return wrapped;
    }

    private FrameworkElement HomeRecapCard(RecapPeriod period, RecapSummary? summary)
    {
        const double width = 280;
        const double height = 350;
        bool seen = model.IsRecapSeen(period.Id);
        string subject = RecapRules.FormatPeriodReadySubject(period.Id, I18n.CurrentLocale);
        string headline = I18n.T("recap.homeCard.readyYear", ("year", subject));
        string subtitle = I18n.T("recap.homeCard.subtitle", ("minutes", RecapRules.FormatMinutes(period.ListenedMs, I18n.CurrentLocale)));
        string ctaText = I18n.T(seen ? "recap.homeCard.revisit" : "recap.homeCard.view");

        var bgGradient = new LinearGradientBrush { StartPoint = new(0, 0), EndPoint = new(1, 1) };
        bgGradient.GradientStops.Add(new() { Color = Ui.Brush("#167A69").Color, Offset = 0 });
        bgGradient.GradientStops.Add(new() { Color = Ui.Brush("#0B262E").Color, Offset = 0.55 });
        bgGradient.GradientStops.Add(new() { Color = Ui.Brush("#5528A3").Color, Offset = 1 });

        var surface = new Border
        {
            Width = width,
            Height = height,
            CornerRadius = new(Ui.IsClay ? ClayVisuals.ArtRadius : 10),
            Background = bgGradient,
            BorderThickness = new(Ui.IsClay ? 0 : 1.5),
            BorderBrush = Ui.IsClay ? null : Ui.Brush(seen ? "#8CB2FF5C" : "#6CF5BA"),
            Tag = "home-artwork",
        };

        var layers = new Grid();
        surface.Child = layers;

        // Concentric acoustic arcs in the upper artwork area.
        var artClip = new Grid { Height = width, VerticalAlignment = VerticalAlignment.Top };
        var arcOuter = new global::Microsoft.UI.Xaml.Shapes.Ellipse
        {
            Width = 244, Height = 244,
            Stroke = Ui.Brush("#D5C4FF"),
            StrokeThickness = 1,
            Opacity = seen ? 0.10 : 0.16,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            Margin = new(0, -12, 0, 0),
            IsHitTestVisible = false,
        };
        var arcInner = new global::Microsoft.UI.Xaml.Shapes.Ellipse
        {
            Width = 184, Height = 184,
            Stroke = Ui.Brush("#6CF5BA"),
            StrokeThickness = 1.5,
            Opacity = seen ? 0.14 : 0.24,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            Margin = new(0, -12, 0, 0),
            IsHitTestVisible = false,
        };
        artClip.Children.Add(arcOuter);
        artClip.Children.Add(arcInner);

        if (!seen)
        {
            var dot = new global::Microsoft.UI.Xaml.Shapes.Ellipse
            {
                Width = 12, Height = 12,
                Fill = Ui.Brush("#6CF5BA"),
                Stroke = Ui.Brush("#0B262E"),
                StrokeThickness = 2,
                HorizontalAlignment = HorizontalAlignment.Right,
                VerticalAlignment = VerticalAlignment.Top,
                Margin = new(0, 12, 12, 0),
                IsHitTestVisible = false,
            };
            artClip.Children.Add(dot);
        }

        // Centered 2x2 cover mosaic.
        var mosaicGrid = new Grid { ColumnSpacing = 7, RowSpacing = 7 };
        mosaicGrid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        mosaicGrid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        mosaicGrid.RowDefinitions.Add(new() { Height = new(1, GridUnitType.Star) });
        mosaicGrid.RowDefinitions.Add(new() { Height = new(1, GridUnitType.Star) });

        string[] covers = RecapRules.CollectCoverUrls(summary, 4);
        for (int i = 0; i < 4; i++)
        {
            string? src = covers.Length > 0 ? covers[i % covers.Length] : null;
            var tile = CatalogArtworkView(src, 88);
            tile.CornerRadius = new(9);
            Grid.SetColumn(tile, i % 2);
            Grid.SetRow(tile, i / 2);
            mosaicGrid.Children.Add(tile);
        }

        var mosaicFrame = new Border
        {
            Width = 196,
            Height = 196,
            Padding = new(7),
            CornerRadius = new(18),
            Background = Ui.Brush("#0B2429"),
            BorderBrush = Ui.Brush("#6CF5BA99"),
            BorderThickness = new(1.5),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            Margin = new(0, 0, 0, 14),
            Child = mosaicGrid,
            Tag = "home-artwork",
        };
        artClip.Children.Add(mosaicFrame);
        layers.Children.Add(artClip);

        // Lower caption & CTA band.
        var bandShade = new LinearGradientBrush { StartPoint = new(0, 0), EndPoint = new(0, 1) };
        bandShade.GradientStops.Add(new() { Color = Ui.Brush("#0A202400").Color, Offset = 0 });
        bandShade.GradientStops.Add(new() { Color = Ui.Brush("#0A2024EB").Color, Offset = 0.42 });
        bandShade.GradientStops.Add(new() { Color = Ui.Brush("#0A2024FF").Color, Offset = 1 });

        var copyStack = new StackPanel { Spacing = 3, VerticalAlignment = VerticalAlignment.Bottom };
        var titleBlock = new TextBlock
        {
            Text = headline,
            FontFamily = Ui.FontForSize(16),
            FontSize = 16,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            Foreground = Ui.Brush("#FFFFFF"),
            TextWrapping = TextWrapping.Wrap,
            MaxLines = 2,
            LineHeight = 20,
            TextTrimming = TextTrimming.CharacterEllipsis,
        };
        var subBlock = new TextBlock
        {
            Text = subtitle,
            FontFamily = Ui.FontForSize(12),
            FontSize = 12,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            Foreground = Ui.Brush("#C5E6DC"),
            TextTrimming = TextTrimming.CharacterEllipsis,
        };
        copyStack.Children.Add(titleBlock);
        copyStack.Children.Add(subBlock);

        var ctaPill = new Border
        {
            MinHeight = 32,
            CornerRadius = new(16),
            Padding = new(12, 6, 12, 6),
            VerticalAlignment = VerticalAlignment.Bottom,
            Background = Ui.Brush(seen ? "#FFFFFF14" : "#6CF5BA"),
            BorderBrush = seen ? Ui.Brush("#FFFFFF61") : null,
            BorderThickness = new(seen ? 1.5 : 0),
            Tag = "home-artwork",
            Child = new TextBlock
            {
                Text = ctaText,
                FontFamily = Ui.FontForSize(12.5),
                FontSize = 12.5,
                FontWeight = Microsoft.UI.Text.FontWeights.Bold,
                Foreground = Ui.Brush(seen ? "#FFFFFF" : "#062216"),
                VerticalAlignment = VerticalAlignment.Center,
            },
        };

        var bandRow = new Grid { ColumnSpacing = 10, VerticalAlignment = VerticalAlignment.Bottom };
        bandRow.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        bandRow.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        bandRow.Children.Add(copyStack);
        Grid.SetColumn(ctaPill, 1);
        bandRow.Children.Add(ctaPill);

        var band = new Border
        {
            Height = 154,
            VerticalAlignment = VerticalAlignment.Bottom,
            Padding = new(14, 26, 14, 14),
            Background = bandShade,
            Child = bandRow,
            Tag = "home-artwork",
        };
        layers.Children.Add(band);

        var button = Ui.Button(headline, () => _ = OpenRecapAsync(period.Id), I18n.T("recap.homeCard.aria", ("title", headline)));
        HomeCardChrome(button);
        AutomationProperties.SetAutomationId(button, "recap-home-card");
        ToolTipService.SetToolTip(button, $"{headline}\n{subtitle}");
        if (!Ui.IsClay) { button.Content = surface; return button; }
        button.Padding = new(0);
        button.Content = ClayVisuals.WrapWithHighlight(surface, new(ClayVisuals.ContainerRadius), new(10), out var clayHighlight);
        var wrapped = ClayVisuals.WrapCardWithShadow(button, (float)ClayVisuals.ContainerRadius, isChrome: false, blurRadius: 20f, offsetY: 7f);
        ClayVisuals.AttachPressed(button, clayHighlight);
        return wrapped;
    }
}
