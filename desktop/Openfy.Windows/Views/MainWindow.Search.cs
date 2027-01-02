using System.Globalization;
using System.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;
using Openfy.Windows.Services;
using Openfy.Windows.ViewModels;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    private readonly Grid searchSurface = new() { Visibility = Visibility.Collapsed, Padding = new(36, 0, 36, 0), RowSpacing = 12 };
    private readonly Dictionary<string, Button> searchTabs = [];
    private readonly Dictionary<string, double> searchOffsets = new() { ["all"] = 0, ["song"] = 0, ["artist"] = 0, ["album"] = 0, ["video"] = 0 };
    private readonly StackPanel searchOverview = new() { Spacing = 24, Padding = new(0, 0, 0, Ui.IsMinimal ? 32 : ActivePlayerInset) };
    private readonly StackPanel searchCategoryStatus = new() { Spacing = 10, Margin = new(0, 16, 0, 12) };
    private ScrollViewer searchOverviewScroll = null!;
    private ListView searchSongRows = null!;
    private GridView searchArtistCards = null!, searchAlbumCards = null!, searchVideoCards = null!;
    private string searchCategory = "all", searchOverviewKey = "";
    private int renderedSearchRevision = -1;
    private bool restoringSearchOffset;
    private MotionSelectionPill? searchSelectionPill;

    private void BuildSearchSurface(Grid main)
    {
        searchSurface.RowDefinitions.Add(new() { Height = GridLength.Auto }); searchSurface.RowDefinitions.Add(new() { Height = new(1, GridUnitType.Star) });
        var tabs = Ui.Row(); tabs.Spacing = 8; AutomationProperties.SetName(tabs, I18n.T("search.categoriesLabel"));
        var categories = new[]
        {
            ("all", I18n.T("search.catAll")),
            ("song", I18n.T("search.songs")),
            ("artist", I18n.T("search.artists")),
            ("album", I18n.T("search.albums")),
            ("video", I18n.T("search.videos")),
        };
        foreach (var (key, label) in categories) {
            var button = Ui.Button(label, () => SelectSearchCategory(key)); searchTabs[key] = button;
            StateBrushes.Register(button, TrackHeadingStateKeys);
            button.Padding = new(14, 8, 14, 8); tabs.Children.Add(button);
            KeyEventHandler tabKeyDown = (_, args) => {
                int index = Array.FindIndex(categories, item => item.Item1 == key);
                int count = categories.Length;
                int next = args.Key switch { global::Windows.System.VirtualKey.Left => (index + count - 1) % count, global::Windows.System.VirtualKey.Right => (index + 1) % count, global::Windows.System.VirtualKey.Home => 0, global::Windows.System.VirtualKey.End => count - 1, _ => -1 };
                if (next < 0) return; args.Handled = true; SelectSearchCategory(categories[next].Item1); searchTabs[categories[next].Item1].Focus(FocusState.Keyboard);
            };
            button.KeyDown += tabKeyDown;
            Ui.OnRelease(button, () => button.KeyDown -= tabKeyDown);
        }
        FrameworkElement tabsHost = Ui.IsMinimal
            ? MotionSelectionPill.Wrap(tabs, out searchSelectionPill, ArtistThemes.Color(Ui.P.Accent), cornerRadius: 0f, underlineHeight: 2f)
            : MotionSelectionPill.Wrap(tabs, out searchSelectionPill, ArtistThemes.Color(Ui.P.ChipSelected), cornerRadius: Ui.IsClay ? 22f : 20f);
        searchSurface.Children.Add(tabsHost);
        Action searchMotionChanged = () => { if (model.Page == "search") UpdateSearchSurface(); };
        MotionUi.Changed += searchMotionChanged;
        searchOverviewScroll = new() { Content = searchOverview, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
        if (Ui.IsMinimal) searchOverviewScroll.Margin = new(0);
        else KeepAbovePlayer(searchOverview, searchOverviewScroll);
        searchSongRows = new ListView { SelectionMode = ListViewSelectionMode.None, IsItemClickEnabled = true, HorizontalContentAlignment = HorizontalAlignment.Stretch, Padding = new(0, 0, 0, Ui.IsMinimal ? 32 : Ui.IsClay ? ActivePlayerInset : 0) };
        searchSongRows.Resources["ListViewItemBackgroundPointerOver"] = Ui.Brush("#00000000");
        searchSongRows.Resources["ListViewItemBackgroundPressed"] = Ui.Brush("#00000000");
        searchSongRows.Resources["ListViewItemBackgroundSelected"] = Ui.Brush("#00000000");
        searchSongRows.Resources["ListViewItemBackgroundSelectedPointerOver"] = Ui.Brush("#00000000");
        searchSongRows.Resources["ListViewItemBackgroundSelectedPressed"] = Ui.Brush("#00000000");
        searchSongRows.ItemContainerStyle = (Style)XamlReader.Load($$"""
            <Style xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TargetType="ListViewItem"><Setter Property="Padding" Value="0"/><Setter Property="Margin" Value="0"/><Setter Property="MinHeight" Value="64"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Background" Value="Transparent"/><Setter Property="CornerRadius" Value="{{(Ui.IsMinimal ? 0 : 8)}}"/></Style>
            """);
        searchSongRows.ItemTemplate = SearchHostTemplate();
        global::Windows.Foundation.TypedEventHandler<ListViewBase, ContainerContentChangingEventArgs> prepareSearchSong = PrepareSearchSong;
        ItemClickEventHandler searchSongClick = (_, args) => { if (args.ClickedItem is SongRow clicked) OpenResult(() => model.PlayOrToggleAsync(clicked, model.Songs.ToArray(), new("song"))); };
        searchSongRows.ContainerContentChanging += prepareSearchSong;
        searchSongRows.ItemClick += searchSongClick;
        searchSongRows.Header = SearchSongHeading();
        AutomationProperties.SetName(searchSongRows, "Canciones de YouTube Music");
        searchArtistCards = SearchCards("artist"); searchAlbumCards = SearchCards("album"); searchVideoCards = SearchCards("video");
        foreach (var results in new ListViewBase[] { searchSongRows, searchArtistCards, searchAlbumCards, searchVideoCards })
        {
            if (Ui.IsClay) results.Padding = new(0, 0, 0, ActivePlayerInset);
            else results.Margin = new(0, 0, 0, Ui.IsMinimal ? 32 : PlayerInset);
        }
        foreach (var element in new FrameworkElement[] { searchOverviewScroll, searchSongRows, searchArtistCards, searchAlbumCards, searchVideoCards }) { Grid.SetRow(element, 1); searchSurface.Children.Add(element); }
        EventHandler<ScrollViewerViewChangedEventArgs> overviewScrolled = (_, _) => { if (!restoringSearchOffset && model.Page == "search" && searchCategory == "all") searchOffsets["all"] = searchOverviewScroll.VerticalOffset; };
        SizeChangedEventHandler surfaceSized = (_, _) => QueueSearchMore();
        searchOverviewScroll.ViewChanged += overviewScrolled;
        searchSurface.SizeChanged += surfaceSized;
        detach.Add(() => {
            MotionUi.Changed -= searchMotionChanged;
            searchSongRows.ContainerContentChanging -= prepareSearchSong;
            searchSongRows.ItemClick -= searchSongClick;
            searchOverviewScroll.ViewChanged -= overviewScrolled;
            searchSurface.SizeChanged -= surfaceSized;
            searchSelectionPill?.Dispose();
            searchSelectionPill = null;
        });
        Grid.SetRow(searchSurface, 2); main.Children.Add(searchSurface);
    }
    private static DataTemplate SearchHostTemplate() => (DataTemplate)XamlReader.Load("""
        <DataTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"><ContentControl HorizontalContentAlignment="Stretch" IsTabStop="False"/></DataTemplate>
        """);
    private GridView SearchCards(string kind)
    {
        bool isVideo = kind == "video";
        var cards = new GridView { SelectionMode = ListViewSelectionMode.None, HorizontalContentAlignment = HorizontalAlignment.Stretch, Padding = new(0), ItemTemplate = SearchHostTemplate() };
        if (isVideo)
        {
            cards.ItemContainerStyle = (Style)XamlReader.Load("""
                <Style xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TargetType="GridViewItem"><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="VerticalContentAlignment" Value="Top"/><Setter Property="Padding" Value="0"/><Setter Property="Margin" Value="0"/></Style>
                """);
        }
        ScrollViewer.SetHorizontalScrollBarVisibility(cards, ScrollBarVisibility.Disabled);
        cards.ItemsPanel = (ItemsPanelTemplate)XamlReader.Load(isVideo
            ? """<ItemsPanelTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"><ItemsWrapGrid Orientation="Horizontal" ItemWidth="240" ItemHeight="225"/></ItemsPanelTemplate>"""
            : """<ItemsPanelTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"><ItemsWrapGrid Orientation="Horizontal" ItemWidth="165" ItemHeight="235"/></ItemsPanelTemplate>""");
        global::Windows.Foundation.TypedEventHandler<ListViewBase, ContainerContentChangingEventArgs> cardsChanging = (_, args) => {
            if (args.ItemContainer.ContentTemplateRoot is not ContentControl host) return;
            Ui.ReleaseTree(host); host.Content = null;
            if (!args.InRecycleQueue) host.Content = args.Item switch
            {
                YouTubeArtist artist => SearchArtistCard(artist),
                YouTubeAlbum album => SearchAlbumCard(album),
                YouTubeVideo video => VideoCard(video, () => model.Videos.ToArray(), Math.Max(0, args.ItemIndex), new("song")),
                _ => null
            };
        };
        SizeChangedEventHandler cardsSized = (_, _) => {
            if (Ui.Find<ItemsWrapGrid>(cards) is { } panel)
            {
                if (isVideo)
                {
                    int columns = Math.Max(1, (int)(cards.ActualWidth / 220));
                    double itemWidth = Math.Max(180, cards.ActualWidth / columns);
                    double thumbWidth = Math.Max(120, itemWidth - (Ui.IsClay ? 32 : 16));
                    panel.ItemWidth = itemWidth;
                    panel.ItemHeight = Math.Ceiling(thumbWidth * 9.0 / 16.0) + (Ui.IsClay ? 104 : 86);
                }
                else
                {
                    int columns = Math.Max(1, (int)(cards.ActualWidth / 165));
                    panel.ItemWidth = Math.Max(145, cards.ActualWidth / columns);
                    panel.ItemHeight = panel.ItemWidth + 70;
                }
            }
            QueueSearchMore();
        };
        cards.ContainerContentChanging += cardsChanging;
        cards.SizeChanged += cardsSized;
        Ui.OnRelease(cards, () => { cards.ContainerContentChanging -= cardsChanging; cards.SizeChanged -= cardsSized; cards.ItemsSource = null; });
        ObserveSearchScroll(cards, kind); return cards;
    }
    private FrameworkElement SearchArtistCard(YouTubeArtist artist) => CatalogCard(artist.Name, "Artista", artist.Artwork, () => OpenResult(() => model.ArtistAsync(artist.Id)), true);
    private FrameworkElement SearchAlbumCard(YouTubeAlbum album) => CatalogCard(album.Title, string.Join(" · ", new[] { string.Join(", ", album.Artists.Select(artist => artist.Name)), album.Year?.ToString() }.Where(text => !string.IsNullOrEmpty(text))), album.Artwork, () => OpenResult(() => model.AlbumAsync(album.Id)));
    private void OpenResult(Func<Task> open)
    {
        if (model.Page == "search") model.RecordSearch(model.Query);
        _ = model.RunAsync(open);
    }

    private static bool IsVideoThumbnailUrl(string url) =>
        Uri.TryCreate(url, UriKind.Absolute, out var uri)
        && uri.Scheme == Uri.UriSchemeHttps
        && (uri.Host.Equals("ytimg.com", StringComparison.OrdinalIgnoreCase)
            || uri.Host.EndsWith(".ytimg.com", StringComparison.OrdinalIgnoreCase));

    private static string FormatVideoDuration(double? duration)
    {
        if (duration is not > 0 || !double.IsFinite(duration.Value)) return "";
        var span = TimeSpan.FromSeconds(Math.Floor(duration.Value));
        return span.TotalHours >= 1 ? span.ToString(@"h\:mm\:ss") : span.ToString(@"m\:ss");
    }

    private Border VideoThumbnailView(string? url, double initialWidth, double initialHeight, double radius)
    {
        var box = new Grid();
        var placeholder = Ui.Icon("music", 30);
        placeholder.HorizontalAlignment = HorizontalAlignment.Center;
        placeholder.VerticalAlignment = VerticalAlignment.Center;
        placeholder.Opacity = .55;
        box.Children.Add(placeholder);

        var fallbackBg = ThemeStartup.Light
            ? Ui.Gradient(Ui.P.Raised, Ui.P.Tile)
            : Ui.Gradient("#28483E", "#151B23");
        var border = new Border
        {
            Width = initialWidth,
            Height = initialHeight,
            CornerRadius = new CornerRadius(radius),
            Background = fallbackBg,
            Child = box,
        };
        if (string.IsNullOrWhiteSpace(url)) return border;

        bool released = false;
        Ui.OnRelease(border, () => released = true);
        var image = new Image { Stretch = Stretch.UniformToFill };
        box.Children.Add(image);

        // /api/artwork/remote squares ytimg.com thumbnails for album covers; keep 16:9 video frames direct.
        if (IsVideoThumbnailUrl(url))
        {
            if (MotionUi.RichMotion)
            {
                var att = MotionUi.GetOrCreate(image);
                var visual = MotionUi.EnsureVisual(image, att);
                visual.StopAnimation("Opacity");
                visual.Opacity = 0f;
            }
            RoutedEventHandler opened = (_, _) =>
            {
                placeholder.Visibility = Visibility.Collapsed;
                if (!released && MotionUi.RichMotion) MotionUi.SetOpacity(image, 1f, durationMs: 160, requireRich: true);
            };
            ExceptionRoutedEventHandler failed = (_, _) =>
            {
                if (released) return;
                if (MotionUi.GetAttachment(image) != null) MotionUi.SetOpacity(image, 1f, durationMs: 0, requireRich: false);
                _ = LoadViaArtworkServiceAsync();
            };
            image.ImageOpened += opened;
            image.ImageFailed += failed;
            Ui.OnRelease(image, () => { image.ImageOpened -= opened; image.ImageFailed -= failed; });
            image.Source = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage
            {
                UriSource = new Uri(url),
                DecodePixelWidth = ArtworkRequest(Math.Max(240, double.IsFinite(initialWidth) ? initialWidth : 320)),
            };
        }
        else
        {
            RoutedEventHandler opened = (_, _) => placeholder.Visibility = Visibility.Collapsed;
            ExceptionRoutedEventHandler failed = (_, _) => placeholder.Visibility = Visibility.Visible;
            image.ImageOpened += opened;
            image.ImageFailed += failed;
            Ui.OnRelease(image, () => { image.ImageOpened -= opened; image.ImageFailed -= failed; });
            _ = LoadViaArtworkServiceAsync();
        }

        async Task LoadViaArtworkServiceAsync()
        {
            double w = double.IsFinite(border.Width) && border.Width > 0 ? border.Width : border.ActualWidth > 0 ? border.ActualWidth : 320;
            double h = double.IsFinite(border.Height) && border.Height > 0 ? border.Height : border.ActualHeight > 0 ? border.ActualHeight : 180;
            try
            {
                var result = await model.Artwork.GetAsync(url, ArtworkRequest(Math.Max(w, h)));
                if (released) return;
                Ui.Cover(image, result.Path, w, h, result.Width, result.Height);
                placeholder.Visibility = Visibility.Collapsed;
            }
            catch { if (!released) placeholder.Visibility = Visibility.Visible; }
        }

        return border;
    }

    private FrameworkElement VideoCard(YouTubeVideo video, Func<IReadOnlyList<YouTubeVideo>> visibleList, int fallbackIndex, ListeningContext? context, double fixedWidth = double.NaN)
    {
        bool responsive = double.IsNaN(fixedWidth);
        bool clay = Ui.IsClay;
        bool tinted = ArtistSurfacePage;
        double pad = clay ? 10 : 8;
        double thumbInitialWidth = responsive ? 240 : Math.Max(120, fixedWidth - pad * 2);
        double thumbInitialHeight = Math.Round(thumbInitialWidth * 9.0 / 16.0);
        double thumbRadius = clay ? Math.Max(6, ClayVisuals.ArtRadius) : 9;

        var artwork = VideoThumbnailView(video.Artwork, double.NaN, thumbInitialHeight, thumbRadius);
        artwork.HorizontalAlignment = HorizontalAlignment.Stretch;
        artwork.BorderBrush = Ui.Brush(tinted ? "#FFFFFF14" : ThemePalette.WithAlpha(Ui.P.Overlay, 0x14));
        artwork.BorderThickness = new(1);

        var thumbContainer = new Grid();
        thumbContainer.Children.Add(artwork);

        var scrimBrush = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Scrim, 0xC8));
        var onScrimBrush = Ui.Brush(ThemePalette.Classic.TextStrong);
        var playIcon = Ui.Icon("play", 18);
        playIcon.HorizontalAlignment = HorizontalAlignment.Center;
        playIcon.VerticalAlignment = VerticalAlignment.Center;
        var playBadge = new Border
        {
            Width = 42,
            Height = 42,
            CornerRadius = new(21),
            Background = scrimBrush,
            BorderBrush = Ui.Brush(ThemePalette.WithAlpha(ThemePalette.Classic.TextStrong, 0x38)),
            BorderThickness = new(1),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            IsHitTestVisible = false,
            Child = playIcon,
        };
        thumbContainer.Children.Add(playBadge);

        string durationText = FormatVideoDuration(video.Duration);
        if (durationText.Length > 0)
        {
            var durationLabel = Ui.Text(durationText, 11, bold: true);
            durationLabel.Foreground = onScrimBrush;
            durationLabel.IsTextScaleFactorEnabled = true;
            Microsoft.UI.Xaml.Documents.Typography.SetNumeralAlignment(durationLabel, FontNumeralAlignment.Tabular);
            var durationPill = new Border
            {
                Background = scrimBrush,
                CornerRadius = new(5),
                Padding = new(6, 2, 6, 2),
                Margin = new(0, 0, 8, 8),
                HorizontalAlignment = HorizontalAlignment.Right,
                VerticalAlignment = VerticalAlignment.Bottom,
                IsHitTestVisible = false,
                Child = durationLabel,
            };
            thumbContainer.Children.Add(durationPill);
        }

        var panel = new StackPanel { Spacing = 8 };
        panel.Children.Add(thumbContainer);

        var meta = new StackPanel { Spacing = 3 };
        var heading = Ui.Text(video.Title, 13.5, bold: true);
        heading.MaxLines = 2;
        heading.TextWrapping = TextWrapping.Wrap;
        heading.TextTrimming = TextTrimming.CharacterEllipsis;
        meta.Children.Add(heading);

        string artistsText = string.Join(", ", video.Artists.Where(a => !string.IsNullOrWhiteSpace(a)));
        string detailText = string.Join(" · ", new[] { artistsText, video.Views }.Where(part => !string.IsNullOrWhiteSpace(part)));
        var detail = CatalogTruncatedText(detailText, 12);
        if (detailText.Length > 0) meta.Children.Add(detail);
        panel.Children.Add(meta);

        void Activate()
        {
            var visible = visibleList();
            int index = -1;
            for (int i = 0; i < visible.Count; i++)
            {
                if (visible[i].VideoId == video.VideoId) { index = i; break; }
            }
            int start = index >= 0 ? index : Math.Clamp(fallbackIndex, 0, Math.Max(0, visible.Count - 1));
            OpenResult(() => model.PlayVideosAsync(visible, start, context));
        }

        string accessibleLabel = I18n.T("catalog.playVideo", ("title", video.Title));
        var button = Ui.Button(video.Title, Activate, accessibleLabel);
        Ui.PrepareVideoOnIntent(button, model, () => video.VideoId);
        button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        button.VerticalAlignment = VerticalAlignment.Top;
        if (responsive) button.HorizontalAlignment = HorizontalAlignment.Stretch;
        else button.Width = fixedWidth;
        ToolTipService.SetToolTip(button, video.Title);
        MotionUi.AttachTactile(button, TactileKind.Card);

        bool hovered = false, focused = false;
        bool IsPlayingVideo() => model.Current?.Entry is { Source: "youtube", Song: { } currentSong } && currentSong.VideoId == video.VideoId;

        void PaintPlayState(bool instant = false)
        {
            bool playing = IsPlayingVideo();
            var palette = clay ? ClayVisuals.EffectivePalette(tinted) : tinted ? ThemePalette.Classic : Ui.P;
            playBadge.Background = playing ? Ui.Brush(palette.Accent) : scrimBrush;
            playBadge.BorderBrush = playing ? Ui.Brush(ThemePalette.WithAlpha(palette.Accent, 0x00)) : Ui.Brush(ThemePalette.WithAlpha(ThemePalette.Classic.TextStrong, 0x38));
            Ui.Tint(playIcon, playing ? Ui.Brush(palette.OnAccent) : onScrimBrush);
            MotionUi.SetOpacity(playBadge, playing || hovered || focused ? 1f : 0f, durationMs: instant ? 0 : 150, requireRich: false);
            heading.Foreground = playing
                ? Ui.Brush(palette.Accent)
                : Ui.Brush(tinted && !clay ? ThemePalette.Classic.Text : palette.Text);
            detail.Foreground = Ui.Brush(tinted && !clay ? ArtistSecondaryText : palette.TextMuted);
            AutomationProperties.SetItemStatus(button, playing ? I18n.T("player.nowPlaying") : "");
        }

        PointerEventHandler entered = (_, _) => { hovered = true; PaintPlayState(); };
        PointerEventHandler exited = (_, _) => { hovered = false; PaintPlayState(); };
        RoutedEventHandler gotFocus = (_, _) => { focused = true; PaintPlayState(); };
        RoutedEventHandler lostFocus = (_, _) => { focused = false; PaintPlayState(); };
        System.ComponentModel.PropertyChangedEventHandler currentChanged = (_, args) =>
        {
            if (args.PropertyName == nameof(model.Current)) PaintPlayState();
        };
        button.PointerEntered += entered;
        button.PointerExited += exited;
        button.PointerCanceled += exited;
        button.PointerCaptureLost += exited;
        button.GotFocus += gotFocus;
        button.LostFocus += lostFocus;
        model.PropertyChanged += currentChanged;
        Ui.OnRelease(button, () =>
        {
            button.PointerEntered -= entered;
            button.PointerExited -= exited;
            button.PointerCanceled -= exited;
            button.PointerCaptureLost -= exited;
            button.GotFocus -= gotFocus;
            button.LostFocus -= lostFocus;
            model.PropertyChanged -= currentChanged;
        });

        if (responsive)
        {
            SizeChangedEventHandler resize = (_, args) =>
            {
                double innerWidth = Math.Max(120, args.NewSize.Width - pad * 2);
                artwork.Height = Math.Round(innerWidth * 9.0 / 16.0);
            };
            button.SizeChanged += resize;
            Ui.OnRelease(button, () => button.SizeChanged -= resize);
        }

        if (!clay)
        {
            button.Content = panel;
            button.Padding = new Thickness(pad);
            button.CornerRadius = new CornerRadius(tinted ? 12 : 9);
            button.Background = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x00));
            button.BorderThickness = new Thickness(0);
            if (tinted)
            {
                StyleArtistCatalogButton(button);
                button.Resources["ButtonBackgroundPointerOver"] = Ui.Brush("#FFFFFF10");
                button.Resources["ButtonBackgroundPressed"] = Ui.Brush("#FFFFFF1A");
            }
            PaintPlayState(instant: true);
            return button;
        }

        if (tinted)
        {
            var clayHl = StyleClayArtistCard(button, panel, ClayVisuals.ContainerRadius, padding: pad, useSurface: true);
            RegisterClayTintRepaint(button, () => PaintPlayState(instant: true));
            var wrappedTinted = ClayVisuals.WrapCardWithShadow(button, (float)ClayVisuals.ContainerRadius, isChrome: false, tinted: true, blurRadius: 18f, offsetY: 6f);
            ClayVisuals.AttachPressed(button, clayHl, tinted: true);
            PaintPlayState(instant: true);
            return wrappedTinted;
        }

        button.Padding = new(0);
        ClayVisuals.StyleButton(button, tinted: false, radius: ClayVisuals.ContainerRadius);
        button.Content = ClayVisuals.WrapWithHighlight(panel, new(ClayVisuals.ContainerRadius), new(pad), out var clayHighlight, tinted: false);
        button.Margin = new(6, 4, 6, 10);
        var wrapped = ClayVisuals.WrapCardWithShadow(button, (float)ClayVisuals.ContainerRadius, isChrome: false, tinted: false, blurRadius: 18f, offsetY: 6f);
        ClayVisuals.AttachPressed(button, clayHighlight, tinted: false);
        PaintPlayState(instant: true);
        return wrapped;
    }
    private void PrepareSearchSong(ListViewBase sender, ContainerContentChangingEventArgs args)
    {
        if (args.ItemContainer.ContentTemplateRoot is not ContentControl host) return;
        Ui.ReleaseTree(host); host.Content = null;
        if (!args.InRecycleQueue && args.Item is SongRow song) host.Content = SearchSongRow(song, false, args.ItemIndex + 1);
    }
    private FrameworkElement SearchSongHeading()
    {
        var row = new Grid
        {
            Height = 38,
            ColumnSpacing = 12,
            Padding = new(12, 0, 12, 0),
            Margin = new(0, 0, 0, 4),
            BorderBrush = Ui.IsMinimal ? frameEdge : Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x0D)),
            BorderThickness = new(0, 0, 0, 1),
        };
        foreach (var width in new[] { new GridLength(28), new GridLength(44), new GridLength(2, GridUnitType.Star), new GridLength(1, GridUnitType.Star), new GridLength(52), new GridLength(36), new GridLength(36) }) row.ColumnDefinitions.Add(new() { Width = width });
        foreach (var (column, label) in new[] { (0, "#"), (2, "Título"), (3, "Álbum"), (4, "Duración") }) { var text = Ui.Muted(label, 12); text.VerticalAlignment = VerticalAlignment.Center; if (column == 4) text.HorizontalAlignment = HorizontalAlignment.Right; Grid.SetColumn(text, column); row.Children.Add(text); }
        SizeChangedEventHandler sized = (_, args) => { row.ColumnDefinitions[0].Width = new(args.NewSize.Width < 500 ? 0 : 28); row.ColumnDefinitions[3].Width = args.NewSize.Width < 650 ? new(0) : new(1, GridUnitType.Star); foreach (var text in row.Children.OfType<FrameworkElement>()) if (Grid.GetColumn(text) is 0 or 3) text.Visibility = Grid.GetColumn(text) == 0 ? args.NewSize.Width < 500 ? Visibility.Collapsed : Visibility.Visible : args.NewSize.Width < 650 ? Visibility.Collapsed : Visibility.Visible; };
        row.SizeChanged += sized;
        Ui.OnRelease(row, () => row.SizeChanged -= sized);
        return row;
    }
    private static bool IsWithinElement(DependencyObject? source, DependencyObject stopAt, Func<DependencyObject, bool> predicate)
    {
        var current = source;
        while (current != null && !ReferenceEquals(current, stopAt))
        {
            if (predicate(current)) return true;
            current = VisualTreeHelper.GetParent(current);
        }
        return false;
    }
    private FrameworkElement SearchSongRow(SongRow song, bool compact = true, int number = 0)
    {
        var rowBg = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x00));
        var row = new Grid
        {
            ColumnSpacing = 12,
            Padding = Ui.IsMinimal ? new(12, 6, 12, 6) : new(12, 8, 12, 8),
            MinHeight = 64,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            Background = rowBg,
            CornerRadius = new(Ui.IsMinimal ? 0 : 8),
        };
        if (Ui.IsMinimal)
        {
            row.BorderBrush = frameEdge;
            MinimalVisuals.Hairline(row, px => row.BorderThickness = new(0, 0, 0, px));
        }
        var widths = compact
            ? new[] { new GridLength(44), new GridLength(1, GridUnitType.Star), new GridLength(52), GridLength.Auto, GridLength.Auto }
            : new[] { new GridLength(28), new GridLength(44), new GridLength(2, GridUnitType.Star), new GridLength(1, GridUnitType.Star), new GridLength(52), new GridLength(36), new GridLength(36) };
        foreach (var width in widths) row.ColumnDefinitions.Add(new() { Width = width });

        var activeBar = new Border
        {
            Width = Ui.IsMinimal ? 2 : 3,
            Height = 32,
            CornerRadius = new(Ui.IsMinimal ? 0 : 1.5),
            HorizontalAlignment = HorizontalAlignment.Left,
            VerticalAlignment = VerticalAlignment.Center,
            Margin = new(-10, 0, 0, 0),
            Visibility = Visibility.Collapsed,
            IsHitTestVisible = false,
        };
        AutomationProperties.SetAccessibilityView(activeBar, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);
        Grid.SetColumnSpan(activeBar, widths.Length);
        row.Children.Add(activeBar);

        Grid? indexSlot = null;
        TextBlock? indexText = null;
        FontIcon? activeIcon = null;
        Border? activeEq = null;
        if (!compact)
        {
            indexSlot = new Grid { VerticalAlignment = VerticalAlignment.Center };
            indexText = Ui.Muted(number.ToString(), 12);
            indexText.VerticalAlignment = VerticalAlignment.Center;
            activeIcon = new FontIcon
            {
                Glyph = "\uE768",
                FontSize = 12,
                HorizontalAlignment = HorizontalAlignment.Left,
                VerticalAlignment = VerticalAlignment.Center,
                Visibility = Visibility.Collapsed,
            };
            AutomationProperties.SetAccessibilityView(activeIcon, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);
            activeEq = new Border
            {
                Width = 14,
                Height = 14,
                HorizontalAlignment = HorizontalAlignment.Left,
                VerticalAlignment = VerticalAlignment.Center,
                Visibility = Visibility.Collapsed,
            };
            AutomationProperties.SetAccessibilityView(activeEq, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);
            indexSlot.Children.Add(indexText);
            indexSlot.Children.Add(activeIcon);
            indexSlot.Children.Add(activeEq);
            Grid.SetColumn(indexSlot, 0);
            row.Children.Add(indexSlot);
        }

        Action play = () => OpenResult(() => model.PlayOrToggleAsync(song, model.Songs.ToArray(), new("song")));
        double artRadius = Ui.IsClay ? ClayVisuals.ArtRadius : 5;
        var playIcon = Ui.Icon("play", 18);
        var pauseIcon = Ui.Icon("pause", 18);
        Ui.Tint(playIcon, Ui.Brush("#FFFFFF"));
        Ui.Tint(pauseIcon, Ui.Brush("#FFFFFF"));
        playIcon.HorizontalAlignment = pauseIcon.HorizontalAlignment = HorizontalAlignment.Center;
        playIcon.VerticalAlignment = pauseIcon.VerticalAlignment = VerticalAlignment.Center;
        pauseIcon.Visibility = Visibility.Collapsed;
        var playGlyphHost = new Grid { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        playGlyphHost.Children.Add(playIcon);
        playGlyphHost.Children.Add(pauseIcon);
        var playOverlay = new Border
        {
            Background = Ui.Brush("#000000B3"),
            CornerRadius = new(artRadius),
            IsHitTestVisible = false,
            Child = playGlyphHost,
        };
        Border? coverActiveOverlay = null;
        Border? coverActiveEq = null;
        FontIcon? coverActiveIcon = null;
        if (compact)
        {
            coverActiveEq = new Border
            {
                Width = 14,
                Height = 14,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
                Visibility = Visibility.Collapsed,
            };
            coverActiveIcon = new FontIcon
            {
                Glyph = "\uE768",
                FontSize = 13,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
                Visibility = Visibility.Collapsed,
            };
            var activeHost = new Grid { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
            activeHost.Children.Add(coverActiveEq);
            activeHost.Children.Add(coverActiveIcon);
            coverActiveOverlay = new Border
            {
                Background = Ui.Brush("#00000099"),
                CornerRadius = new(artRadius),
                IsHitTestVisible = false,
                Visibility = Visibility.Collapsed,
                Child = activeHost,
            };
            AutomationProperties.SetAccessibilityView(coverActiveOverlay, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);
        }
        var artworkBox = new Grid { Width = 44, Height = 44 };
        artworkBox.Children.Add(CatalogArtworkView(song.Artwork, 44));
        if (coverActiveOverlay != null) artworkBox.Children.Add(coverActiveOverlay);
        artworkBox.Children.Add(playOverlay);
        var artwork = Ui.Button("", play, "Reproducir " + song.Title);
        artwork.Content = artworkBox;
        artwork.Padding = new(0);
        artwork.Width = artwork.Height = 44;
        artwork.Background = Ui.Brush("#00000000");
        foreach (var key in new[] { "ButtonBackgroundPointerOver", "ButtonBackgroundPressed", "ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed" })
            artwork.Resources[key] = Ui.Brush("#00000000");
        ClayVisuals.SetPill(artwork, artRadius);
        artwork.BorderThickness = new(0);
        Grid.SetColumn(artwork, compact ? 0 : 1);
        row.Children.Add(artwork);

        var titleText = CatalogTruncatedText(song.Title, 14, true);
        var copy = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 3 };
        var title = Ui.Button(song.Title, play);
        title.Content = titleText;
        title.MinHeight = 24;
        title.Padding = new(0);
        title.Background = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x00));
        title.BorderThickness = new(0);
        title.HorizontalContentAlignment = HorizontalAlignment.Left;
        title.HorizontalAlignment = HorizontalAlignment.Left;
        foreach (var key in new[] { "ButtonBackgroundPointerOver", "ButtonBackgroundPressed", "ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed" }) title.Resources[key] = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x00));

        var downloadIndicator = new ContentControl
        {
            VerticalAlignment = VerticalAlignment.Center,
            IsTabStop = false,
            Visibility = Visibility.Collapsed,
        };
        PrepareDownloadIndicator(downloadIndicator, song);

        var titleLine = new Grid { ColumnSpacing = 8, HorizontalAlignment = HorizontalAlignment.Left };
        titleLine.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        titleLine.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        Grid.SetColumn(title, 0);
        Grid.SetColumn(downloadIndicator, 1);
        titleLine.Children.Add(title);
        titleLine.Children.Add(downloadIndicator);
        copy.Children.Add(titleLine);

        var artist = NewArtistLink(12, Ui.P.TextMuted);
        artist.Set(song.Artist, ArtistTarget(song));
        copy.Children.Add(artist);
        Grid.SetColumn(copy, compact ? 1 : 2);
        row.Children.Add(copy);

        TrackLink? album = null;
        if (!compact)
        {
            album = NewAlbumLink(12, Ui.P.TextMuted);
            album.Set(song.Album, AlbumTarget(song));
            album.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(album, 3);
            row.Children.Add(album);
            SizeChangedEventHandler rowSized = (_, args) =>
            {
                bool small = args.NewSize.Width < 650;
                album.Visibility = small ? Visibility.Collapsed : Visibility.Visible;
                row.ColumnDefinitions[3].Width = small ? new(0) : new(1, GridUnitType.Star);
                bool narrow = args.NewSize.Width < 500;
                if (indexSlot != null) indexSlot.Visibility = narrow ? Visibility.Collapsed : Visibility.Visible;
                row.ColumnDefinitions[0].Width = new(narrow ? 0 : 28);
            };
            row.SizeChanged += rowSized;
            Ui.OnRelease(row, () => row.SizeChanged -= rowSized);
        }

        var length = Ui.Muted(song.Length, 12);
        length.VerticalAlignment = VerticalAlignment.Center;
        length.HorizontalAlignment = HorizontalAlignment.Right;
        Grid.SetColumn(length, compact ? 2 : 4);
        row.Children.Add(length);

        var favorite = Ui.IconButton("heart", "Marcar favorito: " + song.Title, () => { }, 36);
        ToolTipService.SetToolTip(favorite, "Favorito");
        void PaintFavorite()
        {
            bool fav = model.Library.IsFavorite(song.Entry);
            Ui.SetActive(favorite, fav, Ui.IsClay ? ClayVisuals.EffectivePalette(false) : null);
            string label = (fav ? "Quitar de favoritos: " : "Añadir a favoritos: ") + song.Title;
            AutomationProperties.SetName(favorite, label);
            ToolTipService.SetToolTip(favorite, label);
        }
        PaintFavorite();
        RoutedEventHandler favoriteClick = (_, _) => _ = model.RunAsync(async () => { await model.FavoriteAsync(song); PaintFavorite(); });
        System.ComponentModel.PropertyChangedEventHandler favoriteChanged = (_, args) => { if (args.PropertyName == nameof(model.Library)) PaintFavorite(); };
        favorite.Click += favoriteClick;
        model.PropertyChanged += favoriteChanged;
        Ui.OnRelease(favorite, () => { favorite.Click -= favoriteClick; model.PropertyChanged -= favoriteChanged; });
        Grid.SetColumn(favorite, compact ? 3 : 5);
        row.Children.Add(favorite);

        var options = Ui.IconButton("more", "Opciones de " + song.Title, () => SongMenu(song, new("song")).ShowAt(row));
        Grid.SetColumn(options, compact ? 4 : 6);
        row.Children.Add(options);

        bool rowHovered = false, artworkHovered = false, rowFocused = false, artworkFocused = false, rowPressed = false;
        bool IsCurrent() => model.Current?.Key == song.Key;
        void PaintRowState(bool instant = false)
        {
            bool current = IsCurrent();
            bool activeHover = rowHovered || artworkHovered;
            bool showPlay = activeHover || rowFocused || artworkFocused;
            string accentHex = Ui.IsClay ? ClayVisuals.EffectivePalette(false).Accent : Ui.P.Accent;
            var accentColor = ArtistThemes.Color(accentHex);

            if (Ui.IsMinimal)
            {
                rowBg.Color = rowPressed ? frameSurfacePressed.Color : activeHover ? frameSurfaceHover.Color : Microsoft.UI.Colors.Transparent;
            }
            else if (Ui.IsClay)
            {
                rowBg.Color = rowPressed
                    ? ArtistThemes.Color(ThemePalette.WithAlpha(Ui.P.Overlay, 0x20))
                    : activeHover
                        ? ArtistThemes.Color(ThemePalette.WithAlpha(Ui.P.Overlay, 0x14))
                        : current
                            ? ArtistThemes.Color(ThemePalette.WithAlpha(accentHex, 0x1A))
                            : Microsoft.UI.Colors.Transparent;
            }
            else
            {
                rowBg.Color = rowPressed
                    ? ArtistThemes.Color(ThemePalette.WithAlpha(current ? accentHex : Ui.P.Overlay, current ? (byte)0x2C : (byte)0x22))
                    : activeHover
                        ? ArtistThemes.Color(ThemePalette.WithAlpha(current ? accentHex : Ui.P.Overlay, current ? (byte)0x22 : (byte)0x16))
                        : current
                            ? ArtistThemes.Color(ThemePalette.WithAlpha(accentHex, 0x14))
                            : Microsoft.UI.Colors.Transparent;
            }

            activeBar.Background = Ui.Brush(accentHex);
            activeBar.Visibility = current && (Ui.IsClay || Ui.IsMinimal) ? Visibility.Visible : Visibility.Collapsed;

            titleText.Foreground = Ui.Brush(current ? accentHex : Ui.P.Text);
            if (Ui.IsMinimal)
                titleText.FontWeight = current ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal;
            bool playing = current && model.Playing;
            playIcon.Visibility = playing ? Visibility.Collapsed : Visibility.Visible;
            pauseIcon.Visibility = playing ? Visibility.Visible : Visibility.Collapsed;
            AutomationProperties.SetName(artwork, (playing ? "Pausar " : "Reproducir ") + song.Title);
            AutomationProperties.SetItemStatus(row, current ? I18n.T("player.nowPlaying") : "");

            if (indexText != null && activeIcon != null && activeEq != null)
            {
                indexText.Visibility = current ? Visibility.Collapsed : Visibility.Visible;
                if (Ui.IsMinimal)
                {
                    activeIcon.Visibility = Visibility.Collapsed;
                    activeEq.Visibility = current ? Visibility.Visible : Visibility.Collapsed;
                    if (current && activeEq.Child == null)
                    {
                        var eqGlyph = Ui.Icon("equalizer", 14);
                        Ui.Tint(eqGlyph, Ui.Brush(accentHex));
                        activeEq.Child = eqGlyph;
                    }
                    else if (activeEq.Child is FrameworkElement eqGlyph) Ui.Tint(eqGlyph, Ui.Brush(accentHex));
                }
                else
                {
                    bool useAnimatedEq = current && MotionUi.RichMotion;
                    activeIcon.Foreground = Ui.Brush(accentHex);
                    activeIcon.Visibility = current && !useAnimatedEq ? Visibility.Visible : Visibility.Collapsed;
                    activeEq.Visibility = useAnimatedEq ? Visibility.Visible : Visibility.Collapsed;
                    MotionUi.UpdateEqualizer(activeEq, useAnimatedEq, model.Playing, accentColor);
                }
            }
            if (coverActiveOverlay != null && coverActiveEq != null && coverActiveIcon != null)
            {
                bool showActiveCover = current && !showPlay;
                coverActiveOverlay.Visibility = showActiveCover ? Visibility.Visible : Visibility.Collapsed;
                bool useEq = showActiveCover && !Ui.IsMinimal && MotionUi.RichMotion;
                coverActiveIcon.Foreground = Ui.Brush(accentHex);
                coverActiveIcon.Visibility = showActiveCover && !useEq ? Visibility.Visible : Visibility.Collapsed;
                coverActiveEq.Visibility = useEq ? Visibility.Visible : Visibility.Collapsed;
                MotionUi.UpdateEqualizer(coverActiveEq, useEq, model.Playing, accentColor);
            }

            MotionUi.SetOpacity(playOverlay, showPlay ? 1f : 0f, durationMs: instant ? 0 : 140, requireRich: false);
            MotionUi.SetScale(playGlyphHost, !showPlay ? (MotionUi.RichMotion ? 0.86f : 1f) : artworkHovered ? 1.12f : 1f, durationMs: instant ? 0 : 140, requireRich: true);
        }
        PaintRowState(instant: true);

        bool IsSecondaryControl(DependencyObject? source) => IsWithinElement(source, row, element =>
            ReferenceEquals(element, favorite)
            || ReferenceEquals(element, options)
            || (ReferenceEquals(element, artist) && artist.IsHitTestVisible)
            || (album != null && ReferenceEquals(element, album) && album.IsHitTestVisible));

        PointerEventHandler rowEntered = (_, _) => { rowHovered = true; PaintRowState(); };
        PointerEventHandler rowExited = (_, _) => { rowHovered = false; rowPressed = false; PaintRowState(); };
        PointerEventHandler rowDown = (_, args) =>
        {
            if (args.Pointer.PointerDeviceType == Microsoft.UI.Input.PointerDeviceType.Mouse && !args.GetCurrentPoint(row).Properties.IsLeftButtonPressed) return;
            if (IsSecondaryControl(args.OriginalSource as DependencyObject)) return;
            rowPressed = true;
            PaintRowState();
        };
        PointerEventHandler rowUp = (_, _) => { if (rowPressed) { rowPressed = false; PaintRowState(); } };
        PointerEventHandler artEntered = (_, _) => { artworkHovered = true; PaintRowState(); };
        PointerEventHandler artExited = (_, _) => { artworkHovered = false; PaintRowState(); };
        RoutedEventHandler rowGotFocus = (_, _) => { rowFocused = true; PaintRowState(); };
        RoutedEventHandler rowLostFocus = (_, _) => { rowFocused = false; PaintRowState(); };
        RoutedEventHandler artGotFocus = (_, _) => { artworkFocused = true; PaintRowState(); };
        RoutedEventHandler artLostFocus = (_, _) => { artworkFocused = false; PaintRowState(); };
        TappedEventHandler? rowTapped = null;
        if (compact)
        {
            rowTapped = (_, args) =>
            {
                if (IsWithinElement(args.OriginalSource as DependencyObject, row, element => element is Microsoft.UI.Xaml.Controls.Primitives.ButtonBase)) return;
                play();
            };
            row.Tapped += rowTapped;
        }
        System.ComponentModel.PropertyChangedEventHandler playbackChanged = (_, args) =>
        {
            if (args.PropertyName is nameof(model.Current) or nameof(model.Playing)) PaintRowState();
        };
        Action motionChanged = () => PaintRowState(instant: true);

        row.PointerEntered += rowEntered; row.PointerExited += rowExited;
        row.PointerCanceled += rowExited; row.PointerCaptureLost += rowExited;
        row.AddHandler(UIElement.PointerPressedEvent, rowDown, true);
        row.AddHandler(UIElement.PointerReleasedEvent, rowUp, true);
        row.GotFocus += rowGotFocus; row.LostFocus += rowLostFocus;
        artwork.PointerEntered += artEntered; artwork.PointerExited += artExited;
        artwork.PointerCanceled += artExited; artwork.PointerCaptureLost += artExited;
        artwork.GotFocus += artGotFocus; artwork.LostFocus += artLostFocus;
        model.PropertyChanged += playbackChanged;
        MotionUi.Changed += motionChanged;
        Ui.OnRelease(row, () =>
        {
            row.PointerEntered -= rowEntered; row.PointerExited -= rowExited;
            row.PointerCanceled -= rowExited; row.PointerCaptureLost -= rowExited;
            row.RemoveHandler(UIElement.PointerPressedEvent, rowDown);
            row.RemoveHandler(UIElement.PointerReleasedEvent, rowUp);
            row.GotFocus -= rowGotFocus; row.LostFocus -= rowLostFocus;
            if (rowTapped != null) row.Tapped -= rowTapped;
            model.PropertyChanged -= playbackChanged;
            MotionUi.Changed -= motionChanged;
            if (activeEq != null) MotionUi.UpdateEqualizer(activeEq, false, false, default);
            if (coverActiveEq != null) MotionUi.UpdateEqualizer(coverActiveEq, false, false, default);
        });
        Ui.OnRelease(artwork, () =>
        {
            artwork.PointerEntered -= artEntered; artwork.PointerExited -= artExited;
            artwork.PointerCanceled -= artExited; artwork.PointerCaptureLost -= artExited;
            artwork.GotFocus -= artGotFocus; artwork.LostFocus -= artLostFocus;
        });

        row.ContextFlyout = SongMenu(song, new("song"));
        return row;
    }
    private void ObserveSearchScroll(ListViewBase view, string kind)
    {
        ScrollViewer? observed = null;
        EventHandler<ScrollViewerViewChangedEventArgs> scrollChanged = (_, _) => { if (model.Page != "search" || searchCategory != kind || restoringSearchOffset) return; searchOffsets[kind] = observed!.VerticalOffset; QueueSearchMore(); };
        void Attach() {
            view.ApplyTemplate();
            var scroll = Ui.Find<ScrollViewer>(view); if (scroll == null || ReferenceEquals(scroll, observed)) return;
            if (observed != null) observed.ViewChanged -= scrollChanged;
            observed = scroll;
            scroll.ViewChanged += scrollChanged;
            QueueSearchMore();
        }
        RoutedEventHandler loaded = (_, _) => Attach();
        SizeChangedEventHandler sized = (_, _) => Attach();
        view.Loaded += loaded; view.SizeChanged += sized;
        Ui.OnRelease(view, () => {
            view.Loaded -= loaded; view.SizeChanged -= sized;
            if (observed != null) { observed.ViewChanged -= scrollChanged; observed = null; }
        });
    }
    private ScrollViewer? ActiveSearchScroll() => searchCategory switch { "all" => searchOverviewScroll, "song" => Ui.Find<ScrollViewer>(searchSongRows), "artist" => Ui.Find<ScrollViewer>(searchArtistCards), "album" => Ui.Find<ScrollViewer>(searchAlbumCards), _ => Ui.Find<ScrollViewer>(searchVideoCards) };
    private void SelectSearchCategory(string category)
    {
        if (searchCategory == category) return;
        if (category == "video") _ = model.PrepareVideoAsync();
        if (ActiveSearchScroll() is { } scroll) searchOffsets[searchCategory] = scroll.VerticalOffset;
        searchCategory = category; UpdateSearchSurface(); RestoreSearchOffset();
    }
    private void RestoreSearchOffset()
    {
        restoringSearchOffset = true;
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () => {
            searchSurface.UpdateLayout(); ActiveSearchScroll()?.ChangeView(null, searchOffsets[searchCategory], null, true); restoringSearchOffset = false; QueueSearchMore();
        });
    }
    private void QueueSearchMore() => DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () => {
        if (model.Page != "search" || searchCategory == "all" || restoringSearchOffset || !model.SearchHasMore(searchCategory)) return;
        var state = model.SearchState(searchCategory);
        if (state.Loading || !state.Started || state.Error.Length > 0) return;
        if (ActiveSearchScroll() is { ViewportHeight: > 0 } scroll && scroll.ScrollableHeight - scroll.VerticalOffset <= 280) _ = model.LoadSearchSectionAsync(searchCategory);
    });
    private void UpdateSearchSurface()
    {
        if (SocialPageOpen) { pageScroll.Visibility = searchSurface.Visibility = Visibility.Collapsed; return; }
        bool visible = model.Page == "search"; searchSurface.Visibility = visible ? Visibility.Visible : Visibility.Collapsed; pageScroll.Visibility = visible ? Visibility.Collapsed : Visibility.Visible;
        if (!visible) return;
        if (renderedSearchRevision != model.SearchRevision) {
            renderedSearchRevision = model.SearchRevision; foreach (var key in searchOffsets.Keys.ToArray()) searchOffsets[key] = 0;
            if (model.Query.Trim().Length == 0) searchCategory = "all"; searchOverviewKey = ""; RestoreSearchOffset();
        }
        if (!ReferenceEquals(searchSongRows.ItemsSource, model.Songs)) searchSongRows.ItemsSource = model.Songs;
        if (!ReferenceEquals(searchArtistCards.ItemsSource, model.Artists)) searchArtistCards.ItemsSource = model.Artists;
        if (!ReferenceEquals(searchAlbumCards.ItemsSource, model.Albums)) searchAlbumCards.ItemsSource = model.Albums;
        if (!ReferenceEquals(searchVideoCards.ItemsSource, model.Videos)) searchVideoCards.ItemsSource = model.Videos;
        bool empty = model.Query.Trim().Length < 2;
        var chipBg = ArtistThemes.Color(Ui.P.ChipSelected);
        var chipFg = ArtistThemes.Color(Ui.P.OnChipSelected);
        var transparentColor = ArtistThemes.Color(ThemePalette.WithAlpha(Ui.P.Overlay, 0x00));
        searchSelectionPill?.SetColor(Ui.IsMinimal ? ArtistThemes.Color(Ui.P.Accent) : chipBg);
        Button? selectedTab = null;
        foreach (var pair in searchTabs) {
            bool selected = pair.Key == searchCategory;
            if (selected) selectedTab = pair.Value;
            if (Ui.IsMinimal)
            {
                MinimalVisuals.Tab(pair.Value, selected, showStaticUnderline: !(searchSelectionPill?.IsActive == true));
                pair.Value.IsTabStop = selected;
                AutomationProperties.SetHelpText(pair.Value, selected ? "Seleccionado" : "");
                continue;
            }
            bool pillCovers = selected && searchSelectionPill?.IsActive == true;
            if (Ui.IsClay)
            {
                pair.Value.Background = new SolidColorBrush(selected ? (pillCovers ? transparentColor : chipBg) : ArtistThemes.Color(Ui.P.Surface));
                pair.Value.BorderBrush = Ui.Brush(selected ? Ui.P.ChipSelected : Ui.P.GlassBorder);
                pair.Value.Foreground = Ui.Brush(selected ? Ui.P.OnChipSelected : Ui.P.Text);
                pair.Value.FontWeight = selected ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal;
                ClayVisuals.StyleFocus(pair.Value);
            }
            else
            {
                pair.Value.Background = Ui.Brush(selected && !pillCovers ? Ui.P.ChipSelected : ThemePalette.WithAlpha(Ui.P.Overlay, 0x08));
                pair.Value.Foreground = Ui.Brush(selected ? Ui.P.OnChipSelected : Ui.P.Text);
            }
            if (StateBrushes.Of(pair.Value) is { } tabStates)
            {
                if (selected)
                {
                    tabStates.Set(pillCovers ? transparentColor : chipBg, "ButtonBackgroundPointerOver", "ButtonBackgroundPressed")
                        .Set(chipFg, "ButtonForegroundPointerOver", "ButtonForegroundPressed");
                }
                else if (Ui.IsClay)
                {
                    tabStates.Set(ArtistThemes.Color(Ui.P.Raised), "ButtonBackgroundPointerOver")
                        .Set(ClayVisuals.PressedColor(Ui.P.Surface), "ButtonBackgroundPressed")
                        .Set(ArtistThemes.Color(Ui.P.TextStrong), "ButtonForegroundPointerOver", "ButtonForegroundPressed");
                }
                else
                    tabStates.Reset(TrackHeadingStateKeys);
            }
            pair.Value.IsTabStop = selected;
            AutomationProperties.SetHelpText(pair.Value, selected ? "Seleccionado" : "");
        }
        searchSelectionPill?.Select(selectedTab);
        searchOverviewScroll.Visibility = empty || searchCategory == "all" ? Visibility.Visible : Visibility.Collapsed;
        searchSongRows.Visibility = !empty && searchCategory == "song" ? Visibility.Visible : Visibility.Collapsed;
        searchArtistCards.Visibility = !empty && searchCategory == "artist" ? Visibility.Visible : Visibility.Collapsed;
        searchAlbumCards.Visibility = !empty && searchCategory == "album" ? Visibility.Visible : Visibility.Collapsed;
        searchVideoCards.Visibility = !empty && searchCategory == "video" ? Visibility.Visible : Visibility.Collapsed;
        if (empty || searchCategory == "all") BuildSearchOverview(empty);
        else {
            searchSongRows.Footer = searchArtistCards.Footer = searchAlbumCards.Footer = searchVideoCards.Footer = null;
            BuildSearchStatus(searchCategoryStatus, searchCategory, true);
            if (searchCategory == "song") searchSongRows.Footer = searchCategoryStatus;
            else if (searchCategory == "artist") searchArtistCards.Footer = searchCategoryStatus;
            else if (searchCategory == "album") searchAlbumCards.Footer = searchCategoryStatus;
            else searchVideoCards.Footer = searchCategoryStatus;
        }
        QueueSearchMore();
    }
    private void BuildSearchStatus(StackPanel panel, string kind, bool end = false)
    {
        ClearCatalogPanel(panel); var state = model.SearchState(kind);
        var label = kind switch { "song" => "canciones", "video" => "vídeos", "artist" => "artistas", _ => "álbumes" };
        int count = kind switch { "song" => model.Songs.Count, "video" => model.Videos.Count, "artist" => model.Artists.Count, _ => model.Albums.Count };
        if (state.Loading || !state.Started) panel.Children.Add(Ui.Muted((count > 0 ? "Cargando más " : "Buscando ") + label + "…"));
        else if (state.Error.Length > 0) {
            var message = Ui.Muted(state.Error); AutomationProperties.SetLiveSetting(message, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite); panel.Children.Add(message);
            panel.Children.Add(Ui.Button(state.Expired ? "Actualizar búsqueda" : "Reintentar carga", async () => { bool refresh = state.Expired; await model.LoadSearchSectionAsync(kind, refresh || count == 0); if (refresh && state.Error.Length == 0) { searchOffsets[kind] = 0; RestoreSearchOffset(); } }));
        } else if (count == 0) panel.Children.Add(Ui.Muted("No hay " + label + " que coincidan. Prueba con otro título o artista."));
        else if (end && !model.SearchHasMore(kind)) panel.Children.Add(Ui.Muted("No hay más " + label + " para esta búsqueda."));
    }
    private void BuildRecentSearches()
    {
        var list = new StackPanel { Spacing = 2 };
        list.Children.Add(CatalogSectionHeading(I18n.T("search.recentTitle"), I18n.T("search.clearRecent"), model.ClearRecentSearches));
        foreach (var term in model.RecentSearches)
        {
            var row = new Grid { ColumnSpacing = 8 };
            row.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
            var content = new Grid { ColumnSpacing = 12 };
            content.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
            content.ColumnDefinitions.Add(new());
            content.Children.Add(Ui.Icon("search", 18));
            var label = CatalogTruncatedText(term, 14); label.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(label, 1); content.Children.Add(label);
            var pick = Ui.Button(term, () => ChooseSuggestion(term), I18n.T("search.suggestionItem", ("term", term)));
            pick.Content = content; pick.HorizontalAlignment = HorizontalAlignment.Stretch; pick.HorizontalContentAlignment = HorizontalAlignment.Left;
            row.Children.Add(pick);
            var remove = Ui.IconButton("close", I18n.T("search.removeRecent", ("term", term)), () => model.RemoveRecentSearch(term));
            Grid.SetColumn(remove, 1); row.Children.Add(remove);
            list.Children.Add(row);
        }
        searchOverview.Children.Add(list);
        Appearance.Apply(searchOverview);
    }
    private void BuildSearchOverview(bool empty)
    {
        string key = $"{model.SearchRevision}:{empty}:{(empty && model.Query.Trim().Length == 0 ? string.Join('\n', model.RecentSearches) : "")}:{model.Songs.Count}:{model.Videos.Count}:{model.Artists.Count}:{model.Albums.Count}:" + string.Join(";", new[] { "song", "video", "artist", "album" }.Select(kind => $"{model.SearchState(kind).Started}:{model.SearchState(kind).Loading}:{model.SearchState(kind).Error}"));
        if (searchOverviewKey == key) return; searchOverviewKey = key; ClearCatalogPanel(searchOverview);
        if (empty && model.Query.Trim().Length == 0 && model.RecentSearches.Count > 0) { BuildRecentSearches(); return; }
        if (empty) { searchOverview.Children.Add(CatalogEmptyState("search", "¿Qué quieres escuchar?", I18n.T("search.minChars"))); return; }
        var featured = new StackPanel { Spacing = 12 }; featured.Children.Add(CatalogSectionHeading("Resultado más relevante"));
        if (!model.SearchSettled) featured.Children.Add(Ui.Muted("Buscando coincidencias…"));
        else {
            static string Normalize(string text) => string.Concat(text.Trim().Normalize(NormalizationForm.FormD).Where(c => CharUnicodeInfo.GetUnicodeCategory(c) != UnicodeCategory.NonSpacingMark)).ToLowerInvariant();
            string needle = Normalize(model.Query);
            var artist = model.Artists.FirstOrDefault(item => Normalize(item.Name) == needle);
            var song = model.Songs.FirstOrDefault(item => Normalize(item.Title) == needle);
            var album = model.Albums.FirstOrDefault(item => Normalize(item.Title) == needle);
            FrameworkElement? result = artist != null ? SearchFeatured(artist: artist) : song != null ? SearchFeatured(song: song) : album != null ? SearchFeatured(album: album)
                : model.Songs.FirstOrDefault() is { } firstSong ? SearchFeatured(song: firstSong) : model.Artists.FirstOrDefault() is { } firstArtist ? SearchFeatured(artist: firstArtist) : model.Albums.FirstOrDefault() is { } firstAlbum ? SearchFeatured(album: firstAlbum) : null;
            if (result != null) featured.Children.Add(result);
            else featured.Children.Add(Ui.Muted("No hay coincidencias disponibles. Prueba con otra búsqueda."));
        }
        var songs = new StackPanel { Spacing = 4 }; songs.Children.Add(CatalogSectionHeading("Canciones", "Ver todas", () => SelectSearchCategory("song")));
        foreach (var song in model.Songs.Take(4)) songs.Children.Add(SearchSongRow(song));
        var songStatus = new StackPanel(); BuildSearchStatus(songStatus, "song"); songs.Children.Add(songStatus);
        var top = new Grid { ColumnSpacing = 24, RowSpacing = 24 };
        top.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) }); top.ColumnDefinitions.Add(new() { Width = new(2, GridUnitType.Star) }); top.RowDefinitions.Add(new() { Height = GridLength.Auto }); top.RowDefinitions.Add(new() { Height = GridLength.Auto }); top.Children.Add(featured); top.Children.Add(songs);
        SizeChangedEventHandler topSized = (_, args) => { bool wide = args.NewSize.Width >= 800; Grid.SetColumn(songs, wide ? 1 : 0); Grid.SetRow(songs, wide ? 0 : 1); Grid.SetColumnSpan(featured, wide ? 1 : 2); Grid.SetColumnSpan(songs, wide ? 1 : 2); };
        top.SizeChanged += topSized;
        Ui.OnRelease(top, () => top.SizeChanged -= topSized);
        searchOverview.Children.Add(top);
        var previewVideos = model.Videos.Take(6).ToArray();
        if (previewVideos.Length > 0 || model.SearchState("video").Loading || !model.SearchState("video").Started || model.SearchState("video").Error.Length > 0)
        {
            var videoRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12 };
            for (int i = 0; i < previewVideos.Length; i++)
                videoRow.Children.Add(VideoCard(previewVideos[i], () => model.Videos.ToArray(), i, new("song"), fixedWidth: 236));
            var videoSection = new StackPanel { Spacing = 12 };
            videoSection.Children.Add(CatalogSectionHeading(I18n.T("search.videos"), I18n.T("search.seeAll"), () => SelectSearchCategory("video")));
            videoSection.Children.Add(new ScrollViewer { Content = videoRow, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled });
            var videoStatus = new StackPanel(); BuildSearchStatus(videoStatus, "video"); videoSection.Children.Add(videoStatus);
            searchOverview.Children.Add(videoSection);
        }
        foreach (var kind in new[] { "artist", "album" }) {
            var cards = kind == "artist" ? model.Artists.Take(6).Select(SearchArtistCard) : model.Albums.Take(6).Select(SearchAlbumCard);
            var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12 }; foreach (var card in cards) { card.Width = 165; row.Children.Add(card); }
            var section = new StackPanel { Spacing = 12 }; section.Children.Add(CatalogSectionHeading(kind == "artist" ? "Artistas" : "Álbumes", "Ver todos", () => SelectSearchCategory(kind)));
            section.Children.Add(new ScrollViewer { Content = row, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled });
            var status = new StackPanel(); BuildSearchStatus(status, kind); section.Children.Add(status); searchOverview.Children.Add(section);
        }
        Appearance.Apply(searchOverview);
    }
}
