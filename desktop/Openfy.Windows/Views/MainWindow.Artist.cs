using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Openfy.Core;
using Openfy.Windows.Services;
using Openfy.Windows.ViewModels;
using global::Windows.Networking.Connectivity;
using Color = global::Windows.UI.Color;

namespace Openfy.Windows.Views;

/// <summary>
/// Editorial YouTube Music artist profile (docs/superpowers/specs/2026-11-19-artist-identity-design.md;
/// web twin: app/pages/music/artist/[id].vue). Deep artist-tinted dark surface, centred editorial hero
/// strictly inside the content column (never invading the sidebar), clipped 1:1 scroll container with
/// subtle inner parallax (zero scroll leak behind the topbar or tracks), compact left Latest Release +
/// 2–3 column Apple-Music-style Top Songs grid, and single-row horizontal shelves for discography and
/// similar artists.
/// </summary>
public sealed partial class MainWindow
{
    // Until the artwork is sampled, start from deep obsidian charcoal so there is never a washed-out flash.
    private static readonly ArtistThemeColors PendingArtistTheme = new("#1c1e21", "#18191b", "#101012", "#2c2e31", true);
    private const string ArtistSecondaryText = "#D4D4DC";
    private static readonly Dictionary<string, (string? Url, long RetryAt)> ArtistMotionKnown = [];
    private readonly HashSet<string> artistMotionPending = [];
    private readonly Dictionary<string, double> artistShelfOffsets = [];
    private readonly LinearGradientBrush artistWashBrush = new() { StartPoint = new(0, 0), EndPoint = new(0, 1) };
    private readonly LinearGradientBrush localArtistWash = new() { StartPoint = new(0, 0), EndPoint = new(0, 1) };
    private LinearGradientBrush? artistHeroFade;
    private ArtistThemeColors? paintedArtistTheme;
    private readonly List<Action<ArtistThemeColors>> artistRepaints = [];
    private Border? pageWash;
    private Grid? shellBody;
    private readonly Canvas artistMediaLayer = new() { IsHitTestVisible = false, Visibility = Visibility.Collapsed };
    private readonly RectangleGeometry artistMediaClip = new();
    private Grid? artistMedia;
    private StackPanel? pagePanel;
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? albumHeaderTimer;
    private ArtistThemeColors? artistTheme;
    private string? artistThemeKey, artistVideoKey;
    private string? artistVideoUrl;
    private ArtistMotionEntry? artistMotionEntry;
    private FrameworkElement? artistHeroStage, artistHeroTitle, artistSidebarBleed;
    private LoopingVideo? artistVideo;
    private Action<double, bool>? layoutLatestRelease;
    private Action<double>? layoutArtistOverview;
    private bool artistSongsExpanded, artistAlbumsExpanded, artistSinglesExpanded, artistVideosExpanded;

    private bool ArtistSurfacePage => model.Page is "artist" or "localartist";
    private string? ArtistThemeKey => model.Page == "artist" ? model.PageContext?.Id : model.Page == "localartist" && model.PageContext?.Id is { } name ? "local:" + name : null;
    internal bool ArtistVideoVisible => artistVideo?.Visible == true;
    internal ArtistThemeColors? CurrentArtistTheme => ArtistSurfacePage ? artistTheme : null;

    private void AttachPageWash(Grid body, Grid main, StackPanel page)
    {
        shellBody = body;
        pagePanel = page;
        foreach (double offset in new[] { 0, ArtistTheme.BaseEnd, ArtistTheme.SecondaryPosition, 1 })
            artistWashBrush.GradientStops.Add(new() { Offset = offset });
        for (int i = 0; i < 7; i++) localArtistWash.GradientStops.Add(new() { Offset = i / 6.0, Color = ArtistThemes.Color("#101012") });
        pageWash = new Border { IsHitTestVisible = false, Opacity = 0, Background = artistWashBrush };
        Grid.SetColumnSpan(pageWash, 2);
        body.Children.Insert(0, pageWash);

        // Span both columns behind the frosted Liquid Glass sidebar so the hero softly diffuses through it like Apple Music,
        // while keeping the primary artwork centred strictly inside the content column (zero face slicing).
        Grid.SetColumnSpan(artistMediaLayer, 2);
        artistMediaLayer.Clip = artistMediaClip;
        body.Children.Insert(1, artistMediaLayer);

        SizeChangedEventHandler mediaLayerSized = (_, _) => LayoutArtistMedia();
        artistMediaLayer.SizeChanged += mediaLayerSized;
        EventHandler<ScrollViewerViewChangedEventArgs> pageScrolled = (_, _) => UpdatePageWash();
        pageScroll.ViewChanged += pageScrolled;
        SizeChangedEventHandler pageScrolledSized = (_, _) => { LayoutPageInsets(); UpdatePageWash(); };
        pageScroll.SizeChanged += pageScrolledSized;
        SizeChangedEventHandler pageSized = (_, _) => UpdatePageWash();
        page.SizeChanged += pageSized;
        global::Windows.Foundation.TypedEventHandler<object, WindowVisibilityChangedEventArgs> visibilityChanged = (_, _) => { SyncArtistVideo(); SyncAlbumVideo(); };
        VisibilityChanged += visibilityChanged;
        global::Windows.Foundation.TypedEventHandler<Microsoft.UI.Windowing.AppWindow, Microsoft.UI.Windowing.AppWindowChangedEventArgs> appWindowChanged = (_, _) => SyncAlbumVideo();
        AppWindow.Changed += appWindowChanged;
        NetworkStatusChangedEventHandler networkChanged = _ => DispatcherQueue.TryEnqueue(() => {
            networkCost = null; SyncArtistVideo(); SyncAlbumVideo();
        });
        NetworkInformation.NetworkStatusChanged += networkChanged;
        albumHeaderTimer = DispatcherQueue.CreateTimer();
        albumHeaderTimer.Interval = TimeSpan.FromMilliseconds(200);
        global::Windows.Foundation.TypedEventHandler<Microsoft.UI.Dispatching.DispatcherQueueTimer, object> albumHeaderTick = (_, _) => { UpdateAlbumTint(); SyncAlbumVideo(); };
        albumHeaderTimer.Tick += albumHeaderTick;
        model.AlbumPresentationChanged += AlbumPresentationChanged;
        model.SettingsChanged += SettingsChanged;
        WindowsIntegration.AnimationsEnabledChanged += AnimationsChanged;
        Ui.OnRelease(page, () => {
            model.SettingsChanged -= SettingsChanged;
            WindowsIntegration.AnimationsEnabledChanged -= AnimationsChanged;
        });
        detach.Add(() => {
            artistMediaLayer.SizeChanged -= mediaLayerSized;
            pageScroll.ViewChanged -= pageScrolled;
            pageScroll.SizeChanged -= pageScrolledSized;
            page.SizeChanged -= pageSized;
            VisibilityChanged -= visibilityChanged;
            AppWindow.Changed -= appWindowChanged;
            albumHeaderTimer.Tick -= albumHeaderTick;
            NetworkInformation.NetworkStatusChanged -= networkChanged;
            model.AlbumPresentationChanged -= AlbumPresentationChanged;
            albumHeaderTimer?.Stop();
            albumHeaderTimer = null;
            artistVideo?.Release();
            ReleaseAlbumVideo();
            albumCover = null;
            if (frameTintAnimating) EndFrameTint();
        });

        void RefreshAppearanceSettings()
            => DispatcherQueue.TryEnqueue(() => { if (released) return; UpdateAlbumTint(); UpdateFrameTint(); UpdateTopBarGlassColors(); UpdatePageWash(); SyncArtistVideo(); SyncAlbumVideo(); UpdatePlaybackTransparency(); });
        void SettingsChanged() => RefreshAppearanceSettings();
        void AnimationsChanged() => RefreshAppearanceSettings();
    }

    private void AlbumPresentationChanged()
    {
        refreshAlbumDescription?.Invoke();
        UpdateAlbumTint();
        SyncAlbumVideo();
    }

    /// <summary>Runs before every catalog build: forgets the previous page's surfaces and keeps the video only for the same artist.</summary>
    private void SyncArtistSurface()
    {
        string? key = ArtistSurfacePage ? ArtistThemeKey : null;
        artistRepaints.Clear(); artistHeroFade = null; artistHeroStage = null; artistHeroTitle = null; artistSidebarBleed = null; layoutArtistOverview = null;
        if (key != artistThemeKey) {
            ReleaseArtistVideo();
            artistThemeKey = key;
            artistTheme = ArtistThemes.Cached(key);
            artistSongsExpanded = artistAlbumsExpanded = artistSinglesExpanded = artistVideosExpanded = false;
            artistShelfOffsets.Clear();
        }
        LayoutPageInsets();
        ApplyPageTrackStyle();
        UpdateFrameTint();
        UpdatePageWash();
        if (ArtistSurfacePage) PaintArtist(theme => UpdateTopBarGlassColors(theme));
        else UpdateTopBarScrollState(false);
        UpdateTopBar();
    }

    private void PaintArtist(Action<ArtistThemeColors> repaint) { artistRepaints.Add(repaint); repaint(artistTheme ?? PendingArtistTheme); }

    private async Task LoadArtistThemeAsync(string? key, string? url, string? fallback = null)
    {
        var theme = await ArtistThemes.LoadAsync(model.Artwork, url, key);
        if (!string.IsNullOrWhiteSpace(fallback) && fallback != url && ArtistThemes.Cached(key) == null)
            theme = await ArtistThemes.LoadAsync(model.Artwork, fallback);
        if (key == null || key != artistThemeKey) return;
        artistTheme = theme;
        foreach (var repaint in artistRepaints.ToArray()) repaint(theme);
        artistTrackSurface.Color = ArtistThemes.Color(theme.Surface);
        UpdateTopBarGlassColors(theme);
        StateBrushes.Refresh();
        UpdateFrameTint();
        UpdatePageWash();
    }

    private void UpdatePageWash()
    {
        if (pageWash == null || pagePanel == null) return;
        LayoutArtistMedia();
        bool visible = ArtistSurfacePage && artistTheme != null && pageScroll.Visibility == Visibility.Visible;
        Ui.SetOpacity(pageWash, visible ? 1 : 0, PageEffects ? 240 : 0);
        if (AlbumSurfacePage) SyncAlbumVideo();
        SyncArtistVideo();
        UpdateArtistTopBarOnScroll();
        if (!visible) return;
        if (model.Page == "artist")
        {
            if (pageWash.Background != artistWashBrush) pageWash.Background = artistWashBrush;
            UpdateArtistBackdrop(artistTheme!, height: pageWash.ActualHeight);
            return;
        }
        if (pageWash.Background != localArtistWash) pageWash.Background = localArtistWash;
        double offset = pageScroll.VerticalOffset, viewport = Math.Max(1, pageScroll.ViewportHeight), height = Math.Max(1, pageWash.ActualHeight);
        double top = Math.Max(0, height - viewport);
        try { top = Math.Clamp(pageScroll.TransformToVisual(pageWash).TransformPoint(new(0, 0)).Y, 0, height); } catch (ArgumentException) { }

        double Position(FrameworkElement element) { try { return element.TransformToVisual(pagePanel).TransformPoint(new(0, 0)).Y; } catch (ArgumentException) { return double.NaN; } }
        double end = Math.Max(1, pagePanel.ActualHeight - pagePanel.Padding.Bottom);
        double heroEnd = artistHeroStage is { } hero ? Position(hero) + hero.ActualHeight : 0;
        if (!double.IsFinite(heroEnd)) heroEnd = 0;
        double spread = Math.Max(1, (end - heroEnd) * .65);
        var theme = artistTheme!;
        var baseColor = ArtistThemes.Color(theme.Base);
        var deepColor = ArtistThemes.Color(theme.Deep);
        var appColor = ArtistThemes.Color(Ui.IsClay ? ClayVisuals.EffectivePalette(true).Bg : ThemeStartup.Light ? ThemePalette.Classic.Bg : NeutralFrame.Background);

        var stops = localArtistWash.GradientStops;
        stops[0].Offset = 0; stops[0].Color = ArtistColorAt(offset);
        for (int i = 1; i < 7; i++) {
            double along = (i - 1) / 5.0;
            stops[i].Offset = Math.Clamp((top + along * viewport) / height, 0, 1);
            stops[i].Color = ArtistColorAt(offset + along * viewport);
        }

        Color ArtistColorAt(double y)
        {
            var color = ArtistThemes.Mix(baseColor, deepColor, (y - heroEnd) / spread);
            double fade = Math.Max(48, Math.Min(240, (end - heroEnd) * .2));
            return ArtistThemes.Mix(color, appColor, (y - (end - fade)) / fade);
        }
    }

    private void UpdateArtistBackdrop(ArtistThemeColors theme, double height)
    {
        var stops = artistWashBrush.GradientStops;
        if (paintedArtistTheme != theme)
        {
            paintedArtistTheme = theme;
            stops[0].Color = stops[1].Color = ArtistThemes.Color(theme.Base);
            stops[2].Color = ArtistThemes.Color(theme.Secondary);
            stops[3].Color = ArtistThemes.Color(theme.Deep);
        }

        // The artwork scrolls separately. Match its lower edge to the fixed gradient, even
        // in short windows where the header extends beyond the secondary stop.
        if (artistHeroFade == null || artistMedia == null || height <= 0) return;
        double offset = pageScroll.VerticalOffset;
        double heroHeight = artistMedia.Height;
        if (!double.IsFinite(heroHeight) || heroHeight <= offset) return;
        var fade = artistHeroFade.GradientStops;
        for (int i = 0; i < fade.Count; i++)
        {
            var stop = fade[i];
            double y = (heroHeight * stop.Offset - offset) / height;
            var color = y <= ArtistTheme.BaseEnd ? stops[0].Color
                : y <= ArtistTheme.SecondaryPosition
                    ? ArtistThemes.Mix(stops[1].Color, stops[2].Color, (y - ArtistTheme.BaseEnd) / (ArtistTheme.SecondaryPosition - ArtistTheme.BaseEnd))
                    : ArtistThemes.Mix(stops[2].Color, stops[3].Color, (y - ArtistTheme.SecondaryPosition) / (1 - ArtistTheme.SecondaryPosition));
            if (i < 2) color = ArtistThemes.Mix(color, Color.FromArgb(255, 0, 0, 0), .24);
            color.A = stop.Color.A;
            if (stop.Color != color) stop.Color = color;
        }
    }

    private void UpdateArtistTopBarOnScroll()
    {
        if (model.Page != "artist" || pageScroll.Visibility != Visibility.Visible || artistHeroStage is not { IsLoaded: true })
        {
            UpdateTopBarScrollState(false);
            return;
        }
        bool scrolled = false;
        if (artistHeroTitle is { IsLoaded: true } title)
        {
            try
            {
                double titleBottom = title.TransformToVisual(artistMediaLayer).TransformPoint(new(0, title.ActualHeight)).Y;
                scrolled = titleBottom < 78;
            }
            catch (ArgumentException) { scrolled = pageScroll.VerticalOffset > 220; }
        }
        else
        {
            scrolled = pageScroll.VerticalOffset > 220;
        }
        UpdateTopBarScrollState(scrolled);
    }

    private void LayoutArtistMedia()
    {
        if (artistMedia == null || artistHeroStage is not { IsLoaded: true } stage || !ArtistSurfacePage)
        {
            artistMediaLayer.Visibility = Visibility.Collapsed;
            return;
        }
        artistMediaLayer.Visibility = Visibility.Visible;
        double width = artistMediaLayer.ActualWidth, height = artistMediaLayer.ActualHeight;
        if (width <= 0 || height <= 0) return;
        double viewportTop = 0;
        try { viewportTop = pageScroll.TransformToVisual(artistMediaLayer).TransformPoint(new(0, 0)).Y; }
        catch (ArgumentException) { return; }
        double stageTopInPage = 0;
        if (pagePanel != null)
        {
            try { stageTopInPage = stage.TransformToVisual(pagePanel).TransformPoint(new(0, 0)).Y; }
            catch (ArgumentException) { }
        }
        double bleed = Math.Max(0, viewportTop + stageTopInPage);
        double heroHeight = Math.Max(1, stage.ActualHeight + bleed);
        artistMediaClip.Rect = new(0, 0, width, height);
        artistMedia.Width = width;
        artistMedia.Height = heroHeight;
        artistMedia.Clip = new RectangleGeometry { Rect = new(0, 0, width, heroHeight) };
        Canvas.SetTop(artistMedia, 0);
    }

    private void BuildArtistCatalog()
    {
        // Artist pages use the editorial Top Songs grid / inline expanded list directly in the page scroll flow (no nested trackScroll).
        trackSection.Visibility = Visibility.Collapsed;
        string? key = ArtistThemeKey;
        catalog.Children.Add(ArtistHero(key));

        var latest = model.Albums.Select(album => (Album: album, Kind: "Álbum"))
            .Concat(model.Singles.Select(album => (Album: album, Kind: "Single / EP")))
            .Aggregate<(YouTubeAlbum Album, string Kind), (YouTubeAlbum Album, string Kind)?>(null, (best, item) =>
                best is null || (item.Album.Year ?? 0) > (best.Value.Album.Year ?? 0) ? item : best);

        catalog.Children.Add(BuildArtistOverview(latest));
        LayoutArtistReleases();

        if (model.Albums.Count > 0 || model.MoreAlbumsAvailable)
            catalogTail.Children.Add(ArtistReleaseShelf("Álbumes", model.Albums, singles: false));
        if (model.Singles.Count > 0 || model.MoreSinglesAvailable)
            catalogTail.Children.Add(ArtistReleaseShelf("Singles y EPs", model.Singles, singles: true));
        if (model.Videos.Count > 0)
            catalogTail.Children.Add(ArtistVideoShelf());
        if (model.SimilarArtists.Count > 0)
            catalogTail.Children.Add(ArtistSimilarShelf("Fans también escuchan", model.SimilarArtists));

        _ = string.IsNullOrWhiteSpace(model.CatalogBanner) ? LoadArtistThemeAsync(key, model.CatalogArtwork)
            : LoadArtistThemeAsync(key, model.CatalogBanner, model.CatalogArtwork);
    }

    private FrameworkElement ArtistHero(string? key)
    {
        bool banner = !string.IsNullOrWhiteSpace(model.CatalogBanner);
        var layers = new Grid { Height = 480 };
        var stage = new Border { Child = layers };
        var media = new Grid();
        var parallaxBox = new Grid();
        media.Children.Add(parallaxBox);
        artistHeroStage = stage;
        artistMedia = media;
        artistMediaLayer.Children.Add(media);

        // Outer clipped media box tracks page scroll 1:1 (zero leak behind topbar or track list);
        // only the inner artwork/video shifts slightly downward inside the clip for smooth parallax.
        ElementCompositionPreview.SetIsTranslationEnabled(media, true);
        ElementCompositionPreview.SetIsTranslationEnabled(parallaxBox, true);
        var mediaVisual = ElementCompositionPreview.GetElementVisual(media);
        var innerVisual = ElementCompositionPreview.GetElementVisual(parallaxBox);
        var scrollProps = ElementCompositionPreview.GetScrollViewerManipulationPropertySet(pageScroll);
        var compositor = mediaVisual.Compositor;
        ExpressionAnimation? followScroll = null, innerParallax = null, overscroll = null, center = null;
        void ApplyParallax()
        {
            mediaVisual.StopAnimation("Translation.Y");
            innerVisual.StopAnimation("Translation.Y");
            innerVisual.StopAnimation("Scale");
            innerVisual.StopAnimation("CenterPoint");
            followScroll?.Dispose(); followScroll = null;
            innerParallax?.Dispose(); innerParallax = null;
            overscroll?.Dispose(); overscroll = null;
            center?.Dispose(); center = null;

            followScroll = compositor.CreateExpressionAnimation("Min(0f, scroll.Translation.Y)");
            followScroll.SetReferenceParameter("scroll", scrollProps);
            mediaVisual.StartAnimation("Translation.Y", followScroll);

            if (MotionUi.RichMotion)
            {
                innerParallax = compositor.CreateExpressionAnimation("scroll.Translation.Y < 0 ? -scroll.Translation.Y * 0.35f : 0f");
                innerParallax.SetReferenceParameter("scroll", scrollProps);
                innerVisual.StartAnimation("Translation.Y", innerParallax);

                center = compositor.CreateExpressionAnimation("Vector3(this.Target.Size.X * 0.5f, 0f, 0f)");
                innerVisual.StartAnimation("CenterPoint", center);
                overscroll = compositor.CreateExpressionAnimation(
                    "Vector3(Clamp(1f + Max(0f, scroll.Translation.Y) * 0.0005f, 1f, 1.06f), Clamp(1f + Max(0f, scroll.Translation.Y) * 0.0005f, 1f, 1.06f), 1f)");
                overscroll.SetReferenceParameter("scroll", scrollProps);
                innerVisual.StartAnimation("Scale", overscroll);
            }
            else
            {
                innerVisual.Properties.InsertVector3("Translation", System.Numerics.Vector3.Zero);
                innerVisual.Scale = System.Numerics.Vector3.One;
            }
        }
        ApplyParallax();
        Action motionChanged = () => DispatcherQueue.TryEnqueue(() => { if (artistMedia == media) ApplyParallax(); });
        MotionUi.Changed += motionChanged;
        RoutedEventHandler stageLoaded = (_, _) => UpdatePageWash();
        stage.Loaded += stageLoaded;

        bool portraitShown = !banner;
        int portraitGeneration = 0;
        CompositionScopedBatch? portraitBatch = null;
        global::Windows.Foundation.TypedEventHandler<object, CompositionBatchCompletedEventArgs>? portraitBatchCompleted = null;
        void CancelPortraitBatch()
        {
            if (portraitBatch == null) return;
            if (portraitBatchCompleted != null) portraitBatch.Completed -= portraitBatchCompleted;
            portraitBatchCompleted = null;
            portraitBatch.Dispose();
            portraitBatch = null;
        }
        Ui.OnRelease(stage, () => {
            portraitGeneration++;
            CancelPortraitBatch();
            stage.Loaded -= stageLoaded;
            MotionUi.Changed -= motionChanged;
            mediaVisual.StopAnimation("Translation.Y");
            innerVisual.StopAnimation("Translation.Y");
            innerVisual.StopAnimation("Scale");
            innerVisual.StopAnimation("CenterPoint");
            followScroll?.Dispose(); followScroll = null;
            innerParallax?.Dispose(); innerParallax = null;
            overscroll?.Dispose(); overscroll = null;
            center?.Dispose(); center = null;
            Ui.ReleaseTree(media);
            artistMediaLayer.Children.Remove(media);
            artistMedia = null;
            artistMediaLayer.Visibility = Visibility.Collapsed;
        });

        AutomationProperties.SetName(stage, model.Heading);
        // Subtle radial glow behind portrait-only headers so they remain editorial without a banner.
        var portraitGlow = new Border { IsHitTestVisible = false, Visibility = Visibility.Collapsed };
        var portraitGlowBrush = new RadialGradientBrush { Center = new(0.5, 0.28), GradientOrigin = new(0.5, 0.28), RadiusX = 0.65, RadiusY = 0.78 };
        portraitGlowBrush.GradientStops.Add(new() { Offset = 0 });
        portraitGlowBrush.GradientStops.Add(new() { Offset = 1 });
        portraitGlow.Background = portraitGlowBrush;
        PaintArtist(theme => {
            var surface = ArtistThemes.Color(theme.Surface);
            var baseCol = ArtistThemes.Color(theme.Base);
            portraitGlowBrush.GradientStops[0].Color = Color.FromArgb(0xB8, surface.R, surface.G, surface.B);
            portraitGlowBrush.GradientStops[1].Color = Color.FromArgb(0x00, baseCol.R, baseCol.G, baseCol.B);
        });
        media.Children.Add(portraitGlow);

        // Centred editorial stack: optional circular portrait -> display artist name -> symmetric [i] (▶) [🔀] controls.
        var contentStack = new StackPanel
        {
            Spacing = 18,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Bottom,
            MaxWidth = 820,
        };
        var portrait = CatalogArtworkView(model.CatalogArtwork, 184, round: true);
        Appearance.SetStyle(portrait, () => portrait.CornerRadius = new(1000));
        portrait.HorizontalAlignment = HorizontalAlignment.Center;
        if (!banner) MotionUi.TryPlayFlight(root, flightOverlay, portrait, new CornerRadius(1000));
        contentStack.Children.Add(portrait);

        var name = Ui.Heading(model.Heading, 58);
        name.Foreground = Ui.Brush("#FFFFFF");
        name.FontWeight = Microsoft.UI.Text.FontWeights.ExtraBold;
        name.CharacterSpacing = -35;
        name.MaxLines = 2;
        name.TextTrimming = TextTrimming.CharacterEllipsis;
        name.TextAlignment = TextAlignment.Center;
        name.HorizontalAlignment = HorizontalAlignment.Center;
        name.Tag = "display";
        artistHeroTitle = name;
        contentStack.Children.Add(name);

        // Symmetric 3-slot action row so the white Play disc stays dead-centre even when there is no biography.
        var actions = new Grid { HorizontalAlignment = HorizontalAlignment.Center, ColumnSpacing = 20 };
        actions.ColumnDefinitions.Add(new() { Width = new(44) });
        actions.ColumnDefinitions.Add(new() { Width = new(56) });
        actions.ColumnDefinitions.Add(new() { Width = new(44) });

        if (!string.IsNullOrWhiteSpace(model.Description))
        {
            string artistName = model.Heading, description = model.Description, artwork = model.CatalogArtwork ?? model.CatalogBanner ?? "";
            var info = new Button
            {
                Width = 44, Height = 44, CornerRadius = new(22), Padding = new(0),
                HorizontalContentAlignment = HorizontalAlignment.Center, VerticalContentAlignment = VerticalAlignment.Center,
                Content = Ui.Icon("info", 20),
            };
            MotionUi.AttachTactile(info, TactileKind.Button);
            ArtistLiquidGlass(info, size: 44);
            AutomationProperties.SetName(info, $"Acerca de {artistName}");
            ToolTipService.SetToolTip(info, "Acerca de");
            RoutedEventHandler show = (_, _) => _ = model.RunAsync(() => ShowArtistAboutAsync(info, artistName, artwork, description));
            info.Click += show;
            Ui.OnRelease(info, () => info.Click -= show);
            var infoControl = Ui.IsClay ? ClayVisuals.WrapCardWithShadow(info, (float)ClayVisuals.PillRadius, tinted: true, blurRadius: 12, offsetY: 5) : (FrameworkElement)info;
            Grid.SetColumn(infoControl, 0);
            actions.Children.Add(infoControl);
        }

        var play = ArtistPlayButton(() => { if (model.Songs.Count > 0) _ = model.RunAsync(() => model.PlayAsync(model.Songs[0], model.Songs.ToArray(), model.PageContext)); });
        AutomationProperties.SetName(play, "Reproducir " + model.Heading);
        play.IsEnabled = model.Songs.Count > 0;
        var playControl = Ui.IsClay ? ClayVisuals.WrapCardWithShadow(play, (float)ClayVisuals.PillRadius, tinted: true, blurRadius: 12, offsetY: 5) : (FrameworkElement)play;
        Grid.SetColumn(playControl, 1);
        actions.Children.Add(playControl);

        var shuffle = Ui.Button("Aleatorio", () => _ = model.RunAsync(() => model.PlayCollectionAsync(model.Songs.ToArray(), true, model.PageContext)), "Reproducir en orden aleatorio");
        var shuffleIcon = Ui.Icon("shuffle", 20); Ui.Tint(shuffleIcon, Ui.Brush("#FFFFFF"));
        shuffle.Content = shuffleIcon;
        shuffle.Width = 44; shuffle.Height = 44; shuffle.MinWidth = 44; shuffle.MinHeight = 44; shuffle.CornerRadius = new(22); shuffle.Padding = new(0);
        shuffle.HorizontalContentAlignment = HorizontalAlignment.Center; shuffle.VerticalContentAlignment = VerticalAlignment.Center;
        ToolTipService.SetToolTip(shuffle, "Aleatorio");
        shuffle.IsEnabled = model.Songs.Count > 1;
        if (Ui.IsClay)
        {
            void PaintShuffle()
            {
                ClayVisuals.StyleButton(shuffle, tinted: true);
                Ui.Tint(shuffleIcon, shuffle.Foreground);
            }
            PaintShuffle();
            RegisterClayTintRepaint(shuffle, PaintShuffle);
            var molded = ClayVisuals.WrapCardWithShadow(shuffle, (float)ClayVisuals.PillRadius, tinted: true, blurRadius: 12, offsetY: 5);
            Grid.SetColumn(molded, 2);
            actions.Children.Add(molded);
        }
        else
        {
            ArtistLiquidGlass(shuffle, size: 44);
            Grid.SetColumn(shuffle, 2);
            actions.Children.Add(shuffle);
        }

        contentStack.Children.Add(actions);

        bool hasImage = false;
        bool imagePending = banner;
        bool hasVideo = false;
        var topScrim = new Border { IsHitTestVisible = false };
        var bottomFade = new Border { IsHitTestVisible = false };

        var heroContentHost = new Grid { HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Stretch };
        var sidebarBleedFrame = new Canvas { HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Stretch, IsHitTestVisible = false };
        artistSidebarBleed = sidebarBleedFrame;
        parallaxBox.Children.Add(sidebarBleedFrame);
        parallaxBox.Children.Add(heroContentHost);

        double SidebarWidth()
        {
            double w = shellBody?.ColumnDefinitions.Count > 0 ? shellBody.ColumnDefinitions[0].ActualWidth : 0;
            return w > 0 ? w : (root.ActualWidth > 0 && root.ActualWidth < 1100 ? 210 : 244);
        }

        void LayoutHeroBoxes()
        {
            double width = media.ActualWidth, height = media.ActualHeight;
            if (width <= 0 || height <= 0) return;
            double sideW = Math.Clamp(SidebarWidth(), 0, Math.Max(0, width - 1));
            double contentW = Math.Max(1, width - sideW);
            sidebarBleedFrame.Visibility = PlaybackGlassEnabled ? Visibility.Visible : Visibility.Collapsed;
            sidebarBleedFrame.Width = sideW;
            sidebarBleedFrame.Height = height;
            sidebarBleedFrame.Clip = new RectangleGeometry { Rect = new(0, 0, sideW, height) };
            heroContentHost.Width = contentW;
            heroContentHost.Height = height;
            heroContentHost.Margin = new(sideW, 0, 0, 0);
            heroContentHost.Clip = new RectangleGeometry { Rect = new(0, 0, contentW, height) };
        }
        SizeChangedEventHandler boxesSized = (_, _) => LayoutHeroBoxes();
        media.SizeChanged += boxesSized;
        Ui.OnRelease(media, () => media.SizeChanged -= boxesSized);

        if (banner)
        {
            // Cover-fit by hand keeping the upper 22% centred strictly in the content column,
            // with a seamless horizontally mirrored continuation behind the frosted Liquid Glass sidebar.
            var bleedImage = new Image { Stretch = Stretch.Fill, RenderTransformOrigin = new(0.5, 0.5), RenderTransform = new ScaleTransform { ScaleX = -1 } };
            sidebarBleedFrame.Children.Add(bleedImage);
            var image = new Image { Stretch = Stretch.Fill };
            var frame = new Canvas(); frame.Children.Add(image); heroContentHost.Children.Add(frame);
            double sourceWidth = 0, sourceHeight = 0;
            void Place()
            {
                LayoutHeroBoxes();
                double width = media.ActualWidth, height = media.ActualHeight;
                if (width <= 0 || height <= 0 || sourceWidth <= 0) return;
                double sideW = Math.Clamp(SidebarWidth(), 0, Math.Max(0, width - 1));
                double contentW = Math.Max(1, width - sideW);
                double scale = Math.Max(contentW / sourceWidth, height / sourceHeight);
                double imgW = sourceWidth * scale, imgH = sourceHeight * scale;
                double top = (height - imgH) * .22;
                double heroLeft = (contentW - imgW) / 2;

                image.Width = imgW; image.Height = imgH;
                Canvas.SetLeft(image, heroLeft);
                Canvas.SetTop(image, top);

                // Mirror across x = sideW so pixels meeting the sidebar border match the left edge of the hero with zero seam.
                double visibleStartU = Math.Max(0, -heroLeft);
                double bleedLeft = Math.Clamp(sideW - (imgW - visibleStartU), Math.Min(0, sideW - imgW), 0);
                bleedImage.Width = imgW; bleedImage.Height = imgH;
                Canvas.SetLeft(bleedImage, bleedLeft);
                Canvas.SetTop(bleedImage, top);
            }
            SizeChangedEventHandler place = (_, _) => Place(); media.SizeChanged += place; Ui.OnRelease(media, () => media.SizeChanged -= place);
            bool released = false;
            RoutedEventHandler bannerOpened = (_, _) => { imagePending = false; hasImage = true; UpdateMedia(); };
            ExceptionRoutedEventHandler bannerFailed = (_, _) => { imagePending = false; hasImage = false; UpdateMedia(); };
            image.ImageOpened += bannerOpened;
            image.ImageFailed += bannerFailed;
            Ui.OnRelease(image, () => { released = true; image.ImageOpened -= bannerOpened; image.ImageFailed -= bannerFailed; });
            async Task Load()
            {
                try
                {
                    var result = await model.Artwork.GetAsync(model.CatalogBanner!, 2048); if (released) return;
                    sourceWidth = Math.Max(1, result.Width); sourceHeight = Math.Max(1, result.Height); Place();
                    double targetW = Math.Max(media.ActualWidth - SidebarWidth(), 1100);
                    double targetH = Math.Max(media.ActualHeight, 480);
                    bool alreadyDecoded = Ui.Cover(image, result.Path, targetW, targetH, result.Width, result.Height);
                    Ui.Cover(bleedImage, result.Path, targetW, targetH, result.Width, result.Height);
                    // Cached BitmapImage instances do not re-fire ImageOpened; mark hasImage immediately so scrims always render.
                    if (alreadyDecoded || (image.Source is BitmapImage bmp && bmp.PixelWidth > 0))
                    {
                        imagePending = false;
                        hasImage = true;
                        UpdateMedia();
                    }
                }
                catch { if (!released) { imagePending = false; UpdateMedia(); } }
            }
            _ = Load();
        }

        // Dedicated top protective vignette so topbar search/buttons stay crisp over bright white banners.
        var topBrush = new LinearGradientBrush { StartPoint = new(0, 0), EndPoint = new(0, 1) };
        topBrush.GradientStops.Add(new() { Offset = 0.00, Color = Color.FromArgb(0xA6, 0, 0, 0) });
        topBrush.GradientStops.Add(new() { Offset = 0.18, Color = Color.FromArgb(0x46, 0, 0, 0) });
        topBrush.GradientStops.Add(new() { Offset = 0.36, Color = Color.FromArgb(0x00, 0, 0, 0) });
        topScrim.Background = topBrush;

        var bottomBrush = new LinearGradientBrush { StartPoint = new(0, 0), EndPoint = new(0, 1) };
        foreach (var (offset, alpha) in new[] { (.34, 0x00), (.56, 0x52), (.76, 0xC8), (.90, 0xF5), (1.0, 0xFF) })
            bottomBrush.GradientStops.Add(new() { Offset = offset, Color = Color.FromArgb((byte)alpha, 0, 0, 0) });
        artistHeroFade = bottomBrush;
        bottomFade.Background = bottomBrush;

        AttachArtistVideo(heroContentHost, key, visible => { hasVideo = visible; UpdateMedia(); });
        media.Children.Add(topScrim);
        media.Children.Add(bottomFade);
        layers.Children.Add(contentStack);

        void UpdateMedia()
        {
            bool hasMedia = hasImage || hasVideo;
            topScrim.Visibility = bottomFade.Visibility = hasMedia ? Visibility.Visible : Visibility.Collapsed;
            bool showPortrait = !hasMedia && !imagePending;
            portraitGlow.Visibility = showPortrait ? Visibility.Visible : Visibility.Collapsed;
            if (banner)
            {
                sidebarBleedFrame.Visibility = hasMedia && PlaybackGlassEnabled ? Visibility.Visible : Visibility.Collapsed;
                portrait.Visibility = showPortrait ? Visibility.Visible : Visibility.Collapsed;
                return;
            }
            if (showPortrait == portraitShown) return;
            portraitShown = showPortrait;
            int own = ++portraitGeneration;
            CancelPortraitBatch();
            var portraitVisual = ElementCompositionPreview.GetElementVisual(portrait);
            if (!PageEffects)
            {
                portraitVisual.StopAnimation("Opacity");
                portrait.Opacity = showPortrait ? 1 : 0;
                portrait.Visibility = showPortrait ? Visibility.Visible : Visibility.Collapsed;
                return;
            }
            var comp = portraitVisual.Compositor;
            if (showPortrait)
            {
                bool wasCollapsed = portrait.Visibility == Visibility.Collapsed;
                portrait.Visibility = Visibility.Visible;
                portrait.Opacity = 1;
                var anim = comp.CreateScalarKeyFrameAnimation();
                if (wasCollapsed) anim.InsertKeyFrame(0f, 0f);
                anim.InsertKeyFrame(1f, 1f, comp.CreateCubicBezierEasingFunction(new(0f, 0f), new(0.2f, 1f)));
                anim.Duration = TimeSpan.FromMilliseconds(240);
                var batch = portraitBatch = comp.CreateScopedBatch(CompositionBatchTypes.Animation);
                portraitBatchCompleted = (_, _) => {
                    CancelPortraitBatch();
                    if (own != portraitGeneration) return;
                    portraitVisual.StopAnimation("Opacity");
                    portrait.Opacity = 1;
                };
                batch.Completed += portraitBatchCompleted;
                portraitVisual.StartAnimation("Opacity", anim);
                batch.End();
            }
            else
            {
                var anim = comp.CreateScalarKeyFrameAnimation();
                anim.InsertKeyFrame(1f, 0f, comp.CreateCubicBezierEasingFunction(new(0.4f, 0f), new(1f, 1f)));
                anim.Duration = TimeSpan.FromMilliseconds(240);
                var batch = portraitBatch = comp.CreateScopedBatch(CompositionBatchTypes.Animation);
                portraitBatchCompleted = (_, _) => {
                    CancelPortraitBatch();
                    if (own != portraitGeneration) return;
                    portraitVisual.StopAnimation("Opacity");
                    portrait.Opacity = 0;
                    portrait.Visibility = Visibility.Collapsed;
                };
                batch.Completed += portraitBatchCompleted;
                portraitVisual.StartAnimation("Opacity", anim);
                batch.End();
            }
        }
        UpdateMedia();

        // Tall cinematic hero proportional to viewport height so Latest Release & Top Songs peek cleanly above the fold.
        SizeChangedEventHandler scale = (_, args) => {
            double inset = pagePanel?.Padding.Left ?? 36, top = pagePanel?.Padding.Top ?? 18;
            if (stage.Margin.Left != -inset || stage.Margin.Top != -top) stage.Margin = new(-inset, -top, -inset, 0);
            contentStack.Margin = new(inset, 16, inset, 26);
            double viewportH = pageScroll.ActualHeight > 0 ? pageScroll.ActualHeight : 800;
            double heroViewportH = Ui.IsClay ? Math.Max(400, viewportH - 82) : viewportH;
            bool portraitOnly = !hasImage && !hasVideo && !imagePending;
            double baseHeroHeight = portraitOnly
                ? Math.Clamp(heroViewportH * .42, 320, 410)
                : Math.Clamp(heroViewportH * .56, 400, 560);
            layers.Height = baseHeroHeight + (Ui.IsClay ? 82 : 0);
            name.FontSize = Math.Clamp(args.NewSize.Width * .055, 38, 66);
            portrait.Width = portrait.Height = args.NewSize.Width < 700 ? 144 : 184;
            LayoutArtistMedia();
            UpdateMedia();
            UpdateArtistTopBarOnScroll();
        };
        stage.SizeChanged += scale;
        Ui.OnRelease(stage, () => stage.SizeChanged -= scale);
        return stage;
    }

    private FrameworkElement BuildArtistOverview((YouTubeAlbum Album, string Kind)? latest)
    {
        var overview = new Grid { Margin = new(0, 22, 0, 8) };
        AutomationProperties.SetAutomationId(overview, "ArtistOverviewGrid");
        overview.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        overview.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        overview.RowDefinitions.Add(new() { Height = GridLength.Auto });
        overview.RowDefinitions.Add(new() { Height = GridLength.Auto });

        FrameworkElement? latestHost = null;
        Action<bool>? layoutLatestCard = null;
        if (latest is { } release)
        {
            latestHost = BuildArtistLatestCard(release.Album, release.Kind, out layoutLatestCard);
            overview.Children.Add(latestHost);
        }

        var songsHost = BuildArtistTopSongsSection(out var layoutSongs);
        overview.Children.Add(songsHost);

        layoutArtistOverview = availableWidth =>
        {
            bool hasLatest = latestHost != null;
            bool wide = hasLatest && availableWidth >= 760;
            double leftWidth = wide ? Math.Clamp(availableWidth * .28, 256, 308) : 0;
            overview.ColumnSpacing = wide ? 32 : 0;
            overview.RowSpacing = hasLatest && !wide ? 24 : 0;
            overview.ColumnDefinitions[0].Width = wide ? new(leftWidth) : new(0);
            overview.ColumnDefinitions[1].Width = new(1, GridUnitType.Star);

            if (latestHost != null)
            {
                Grid.SetRow(latestHost, 0);
                Grid.SetColumn(latestHost, wide ? 0 : 1);
                layoutLatestCard?.Invoke(wide);
            }
            Grid.SetRow(songsHost, hasLatest && !wide ? 1 : 0);
            Grid.SetColumn(songsHost, 1);

            double songsWidth = wide ? Math.Max(260, availableWidth - leftWidth - 32) : Math.Max(260, availableWidth);
            layoutSongs(songsWidth);
        };

        return overview;
    }

    private FrameworkElement BuildArtistLatestCard(YouTubeAlbum album, string kind, out Action<bool> layoutCard)
    {
        var section = new StackPanel { Spacing = 12 };
        var heading = Ui.Heading("Último lanzamiento", 21);
        heading.Foreground = Ui.Brush("#FFFFFF");
        heading.CharacterSpacing = -20;
        heading.Height = 36;
        heading.VerticalAlignment = VerticalAlignment.Center;
        section.Children.Add(heading);

        var row = new Grid { ColumnSpacing = 14 };
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });

        var cover = CatalogArtworkView(album.Artwork, 112);
        cover.CornerRadius = new(Ui.IsClay ? ClayVisuals.ContainerRadius - 12 : 10);
        AutomationProperties.SetAutomationId(cover, "ArtistLatestReleaseCover");
        row.Children.Add(cover);

        var copy = new StackPanel { Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
        if (album.Year is > 0 and var year)
        {
            var yearText = Ui.Text(year.ToString(), 12, true);
            yearText.Foreground = Ui.Brush(ArtistSecondaryText);
            copy.Children.Add(yearText);
        }
        var title = Ui.Text(album.Title, 15.5, true);
        title.Foreground = Ui.Brush("#FFFFFF");
        title.MaxLines = 2;
        title.TextTrimming = TextTrimming.CharacterEllipsis;
        copy.Children.Add(title);
        var kindText = Ui.Text(kind, 13);
        kindText.Foreground = Ui.Brush(ArtistSecondaryText);
        copy.Children.Add(kindText);
        Grid.SetColumn(copy, 1);
        row.Children.Add(copy);

        var chevron = Ui.Icon("forward", 18);
        Ui.Tint(chevron, Ui.Brush("#FFFFFF80"));
        chevron.VerticalAlignment = VerticalAlignment.Center;
        chevron.Visibility = Visibility.Collapsed;
        Grid.SetColumn(chevron, 2);
        row.Children.Add(chevron);

        var button = Ui.Button(album.Title, () => _ = model.RunAsync(() => model.AlbumAsync(album.Id)), "Abrir " + album.Title);
        if (Ui.IsClay)
        {
            var hl = StyleClayArtistCard(button, row, ClayVisuals.ContainerRadius, padding: 12, useSurface: false);
            MotionUi.AttachTactile(button, TactileKind.Card);
            var wrapped = ClayVisuals.WrapCardWithShadow(button, (float)ClayVisuals.ContainerRadius, isChrome: false, tinted: true, blurRadius: 20f, offsetY: 7f);
            ClayVisuals.AttachPressed(button, hl, tinted: true);
            section.Children.Add(wrapped);
        }
        else
        {
            button.Content = row;
            button.Padding = new(12);
            button.CornerRadius = new(14);
            button.Background = Ui.Brush("#FFFFFF0A");
            button.BorderBrush = Ui.Brush("#FFFFFF14");
            button.BorderThickness = new(1);
            button.HorizontalAlignment = HorizontalAlignment.Stretch;
            button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            button.Resources["ButtonBackgroundPointerOver"] = Ui.Brush("#FFFFFF16");
            button.Resources["ButtonBackgroundPressed"] = Ui.Brush("#FFFFFF1E");
            button.Resources["ButtonBorderBrushPointerOver"] = Ui.Brush("#FFFFFF24");
            button.Resources["ButtonBorderBrushPressed"] = Ui.Brush("#FFFFFF2C");
            ArtistFocus(button);
            MotionUi.AttachTactile(button, TactileKind.Card);
            section.Children.Add(button);
        }

        layoutCard = wide =>
        {
            cover.Width = cover.Height = wide ? 112 : 72;
            cover.CornerRadius = new(Ui.IsClay ? ClayVisuals.ContainerRadius - 12 : (wide ? 10 : 8));
            chevron.Visibility = wide ? Visibility.Collapsed : Visibility.Visible;
        };
        return section;
    }

    private FrameworkElement BuildArtistTopSongsSection(out Action<double> layoutSongs)
    {
        var section = new StackPanel { Spacing = 12 };
        var songs = model.Songs.ToArray();
        bool canExpand = artistSongsExpanded || model.MoreSongsAvailable || songs.Length > 6;

        var header = new Grid { ColumnSpacing = 12, MinHeight = 36 };
        header.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new() { Width = GridLength.Auto });

        void ToggleSongs()
        {
            if (artistSongsExpanded)
            {
                artistSongsExpanded = false;
                BuildCatalog();
                return;
            }
            artistSongsExpanded = true;
            if (model.MoreSongsAvailable) _ = model.RunAsync(model.MoreAsync);
            else BuildCatalog();
        }

        if (canExpand)
        {
            var titleBtn = ArtistShelfTitleButton(artistSongsExpanded ? "Canciones" : "Canciones populares", artistSongsExpanded, ToggleSongs);
            header.Children.Add(titleBtn);
            var sideAction = Ui.Button(artistSongsExpanded ? "Mostrar menos" : "Ver todas las canciones", ToggleSongs);
            sideAction.FontSize = 13;
            sideAction.Background = Ui.Brush("#00000000");
            sideAction.BorderThickness = new(0);
            StyleArtistCatalogButton(sideAction);
            Grid.SetColumn(sideAction, 1);
            header.Children.Add(sideAction);
        }
        else
        {
            var titleText = Ui.Heading("Canciones populares", 21);
            titleText.Foreground = Ui.Brush("#FFFFFF");
            titleText.CharacterSpacing = -20;
            titleText.VerticalAlignment = VerticalAlignment.Center;
            header.Children.Add(titleText);
        }
        section.Children.Add(header);

        if (songs.Length == 0)
        {
            section.Children.Add(CatalogEmptyState("music", "Este artista todavía no tiene canciones disponibles.", "Vuelve a buscarlo más tarde para actualizar su perfil."));
            layoutSongs = _ => { };
            return section;
        }

        var gridHost = new Grid();
        section.Children.Add(gridHost);
        int lastColumns = -1;

        void Populate(int columns)
        {
            if (columns == lastColumns) return;
            lastColumns = columns;
            ClearCatalogPanel(gridHost);
            gridHost.ColumnDefinitions.Clear();
            gridHost.RowDefinitions.Clear();
            gridHost.ColumnSpacing = columns > 1 ? 24 : 0;
            gridHost.RowSpacing = 0;

            int limit = artistSongsExpanded ? songs.Length : columns == 3 ? 9 : columns == 2 ? 6 : 5;
            var shown = songs.Take(limit).ToArray();
            int rows = artistSongsExpanded || columns <= 1
                ? shown.Length
                : Math.Max(1, Math.Min(3, (int)Math.Ceiling((double)shown.Length / columns)));

            for (int c = 0; c < columns; c++) gridHost.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            for (int r = 0; r < rows; r++) gridHost.RowDefinitions.Add(new() { Height = GridLength.Auto });

            for (int i = 0; i < shown.Length; i++)
            {
                int col = columns <= 1 || artistSongsExpanded ? 0 : i / rows;
                int row = columns <= 1 || artistSongsExpanded ? i : i % rows;
                var cell = ArtistSongCell(shown[i], songs, i, showNumber: artistSongsExpanded, topBorder: row > 0 || (columns > 1 && !artistSongsExpanded));
                Grid.SetColumn(cell, col);
                Grid.SetRow(cell, row);
                gridHost.Children.Add(cell);
            }
            Appearance.Apply(gridHost);
        }

        if (artistSongsExpanded && model.MoreSongsAvailable)
        {
            var more = Ui.Button("Cargar más canciones", () => _ = model.RunAsync(model.MoreAsync));
            more.HorizontalAlignment = HorizontalAlignment.Center;
            more.Margin = new(0, 12, 0, 0);
            ArtistGlass(more);
            section.Children.Add(more);
        }

        layoutSongs = width =>
        {
            int cols = artistSongsExpanded ? 1 : width >= 740 && songs.Length >= 7 ? 3 : width >= 430 && songs.Length >= 2 ? 2 : 1;
            Populate(cols);
        };

        return section;
    }

    private FrameworkElement ArtistSongCell(SongRow song, SongRow[] collection, int index, bool showNumber, bool topBorder)
    {
        var outer = new Border
        {
            BorderBrush = Ui.Brush(topBorder ? "#FFFFFF14" : "#00000000"),
            BorderThickness = new(0, 1, 0, 0),
        };
        var row = new Grid { ColumnSpacing = 12, Padding = new(6, 7, 4, 7), CornerRadius = new(9) };
        if (showNumber) row.ColumnDefinitions.Add(new() { Width = new(24) });
        row.ColumnDefinitions.Add(new() { Width = new(44) });
        row.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });

        int col = 0;
        TextBlock? num = null;
        FontIcon? activeIcon = null;
        Border? activeEq = null;
        if (showNumber)
        {
            var indexSlot = new Grid { VerticalAlignment = VerticalAlignment.Center };
            num = Ui.Text((index + 1).ToString(), 12);
            num.Foreground = Ui.Brush(ArtistSecondaryText);
            num.VerticalAlignment = VerticalAlignment.Center;
            num.HorizontalAlignment = HorizontalAlignment.Right;
            activeIcon = new FontIcon
            {
                Glyph = "\uE768",
                FontSize = 12,
                HorizontalAlignment = HorizontalAlignment.Right,
                VerticalAlignment = VerticalAlignment.Center,
                Visibility = Visibility.Collapsed,
            };
            AutomationProperties.SetAccessibilityView(activeIcon, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);
            activeEq = new Border
            {
                Width = 14,
                Height = 14,
                HorizontalAlignment = HorizontalAlignment.Right,
                VerticalAlignment = VerticalAlignment.Center,
                Visibility = Visibility.Collapsed,
            };
            AutomationProperties.SetAccessibilityView(activeEq, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);
            indexSlot.Children.Add(num);
            indexSlot.Children.Add(activeIcon);
            indexSlot.Children.Add(activeEq);
            Grid.SetColumn(indexSlot, col++);
            row.Children.Add(indexSlot);
        }

        var cover = CatalogArtworkView(song.Artwork, 44);
        cover.CornerRadius = new(6);
        var coverPlayIcon = Ui.Icon("play", 17);
        var coverPauseIcon = Ui.Icon("pause", 17);
        Ui.Tint(coverPlayIcon, Ui.Brush("#FFFFFF"));
        Ui.Tint(coverPauseIcon, Ui.Brush("#FFFFFF"));
        coverPlayIcon.HorizontalAlignment = coverPauseIcon.HorizontalAlignment = HorizontalAlignment.Center;
        coverPlayIcon.VerticalAlignment = coverPauseIcon.VerticalAlignment = VerticalAlignment.Center;
        coverPauseIcon.Visibility = Visibility.Collapsed;
        var coverGlyphs = new Grid { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        coverGlyphs.Children.Add(coverPlayIcon);
        coverGlyphs.Children.Add(coverPauseIcon);
        var coverPlayOverlay = new Border
        {
            Background = Ui.Brush("#000000B3"),
            CornerRadius = new(6),
            IsHitTestVisible = false,
            Child = coverGlyphs,
        };
        Border? coverActiveOverlay = null;
        Border? coverActiveEq = null;
        FontIcon? coverActiveIcon = null;
        if (!showNumber)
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
                CornerRadius = new(6),
                IsHitTestVisible = false,
                Visibility = Visibility.Collapsed,
                Child = activeHost,
            };
            AutomationProperties.SetAccessibilityView(coverActiveOverlay, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);
        }
        var coverHost = new Grid { Width = 44, Height = 44 };
        coverHost.Children.Add(cover);
        if (coverActiveOverlay != null) coverHost.Children.Add(coverActiveOverlay);
        coverHost.Children.Add(coverPlayOverlay);
        Grid.SetColumn(coverHost, col++);
        row.Children.Add(coverHost);

        var copy = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        var title = CatalogTruncatedText(song.Title, 14, true);
        title.Foreground = Ui.Brush("#FFFFFF");
        var downloadIndicator = new ContentControl
        {
            VerticalAlignment = VerticalAlignment.Center,
            IsTabStop = false,
            Visibility = Visibility.Collapsed,
        };
        PrepareDownloadIndicator(downloadIndicator, song);
        var titleLine = new Grid { ColumnSpacing = 6, HorizontalAlignment = HorizontalAlignment.Left };
        titleLine.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        titleLine.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        Grid.SetColumn(title, 0);
        Grid.SetColumn(downloadIndicator, 1);
        titleLine.Children.Add(title);
        titleLine.Children.Add(downloadIndicator);
        copy.Children.Add(titleLine);

        // Editorial metadata: album + duration (never repeating the page's own artist name when sole artist).
        string albumPart = !string.IsNullOrWhiteSpace(song.Album) ? song.Album : "";
        string artistPart = !string.Equals(song.Artist.Trim(), model.Heading.Trim(), StringComparison.OrdinalIgnoreCase) ? song.Artist : "";
        string primaryMeta = albumPart.Length > 0 ? albumPart : artistPart.Length > 0 ? artistPart : song.Artist;
        string durationPart = !string.IsNullOrWhiteSpace(song.Length) && song.Length != "—" ? song.Length : "";
        string subtitle = string.Join(" · ", new[] { primaryMeta, durationPart }.Where(part => part.Length > 0));
        var sub = CatalogTruncatedText(subtitle, 12);
        sub.Foreground = Ui.Brush(ArtistSecondaryText);
        copy.Children.Add(sub);

        var playHit = new Button
        {
            Content = copy,
            Background = Ui.Brush("#00000000"),
            BorderThickness = new(0),
            Padding = new(0),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch,
        };
        playHit.Resources["ButtonBackgroundPointerOver"] = Ui.Brush("#00000000");
        playHit.Resources["ButtonBackgroundPressed"] = Ui.Brush("#00000000");
        AutomationProperties.SetName(playHit, "Reproducir " + song.Title);
        ArtistFocus(playHit);
        RoutedEventHandler playClick = (_, _) => _ = model.RunAsync(() => model.PlayOrToggleAsync(song, collection, model.PageContext));
        playHit.Click += playClick;
        Ui.OnRelease(playHit, () => playHit.Click -= playClick);
        Grid.SetColumn(playHit, col++);
        row.Children.Add(playHit);

        var fav = Ui.IconButton("heart", "Marcar favorito: " + song.Title, () => { }, 32);
        var more = Ui.IconButton("more", "Opciones de " + song.Title, () => { }, 32);
        void TintFav()
        {
            bool active = model.Library.IsFavorite(song.Entry);
            var clayPalette = Ui.IsClay ? ClayVisuals.EffectivePalette(true) : null;
            Ui.SetActive(fav, active, clayPalette);
            var activeHex = clayPalette != null ? clayPalette.Accent : Ui.P.Accent;
            if (fav.Content is FrameworkElement icon) Ui.Tint(icon, active ? Ui.Brush(activeHex) : Ui.Brush(ArtistSecondaryText));
            string favLabel = (active ? "Quitar de favoritos: " : "Añadir a favoritos: ") + song.Title;
            AutomationProperties.SetName(fav, favLabel);
            ToolTipService.SetToolTip(fav, favLabel);
        }
        TintFav();
        if (Ui.IsClay) RegisterClayTintRepaint(fav, TintFav);
        if (more.Content is FrameworkElement moreIcon) Ui.Tint(moreIcon, Ui.Brush(ArtistSecondaryText));
        RoutedEventHandler favClick = (_, _) => _ = model.RunAsync(async () => { await model.FavoriteAsync(song); TintFav(); });
        System.ComponentModel.PropertyChangedEventHandler favLibraryChanged = (_, args) => { if (args.PropertyName == nameof(model.Library)) TintFav(); };
        RoutedEventHandler moreClick = (_, _) => SongMenu(song, model.PageContext).ShowAt(more);
        fav.Click += favClick; model.PropertyChanged += favLibraryChanged; more.Click += moreClick;
        Ui.OnRelease(fav, () => { fav.Click -= favClick; model.PropertyChanged -= favLibraryChanged; });
        Ui.OnRelease(more, () => more.Click -= moreClick);
        ArtistFocus(fav); ArtistFocus(more);

        var tools = Ui.Row(fav, more);
        tools.Spacing = 2;
        tools.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(tools, col);
        row.Children.Add(tools);

        // Hover tint & click-to-play/pause on the cover too + right-click context menu on the whole row.
        var hoverBrush = new SolidColorBrush(Color.FromArgb(0, 0, 0, 0));
        row.Background = hoverBrush;
        Color surfaceColor = ArtistThemes.Color((artistTheme ?? PendingArtistTheme).Surface);
        bool hovered = false, coverHovered = false, rowFocused = false, playHitFocused = false;
        bool IsCurrent() => model.Current?.Key == song.Key;
        void UpdateRowVisuals(bool instant = false)
        {
            bool current = IsCurrent();
            bool playing = current && model.Playing;
            bool showHover = hovered || coverHovered || rowFocused || playHitFocused;
            string accentHex = Ui.IsClay ? ClayVisuals.EffectivePalette(true).Accent : Ui.P.Accent;
            var accentColor = ArtistThemes.Color(accentHex);

            hoverBrush.Color = hovered || coverHovered
                ? Color.FromArgb(0xCC, surfaceColor.R, surfaceColor.G, surfaceColor.B)
                : current
                    ? Color.FromArgb(0x70, surfaceColor.R, surfaceColor.G, surfaceColor.B)
                    : Color.FromArgb(0, 0, 0, 0);

            title.Foreground = Ui.Brush(current ? accentHex : "#FFFFFF");
            AutomationProperties.SetName(playHit, (playing ? "Pausar " : "Reproducir ") + song.Title);
            AutomationProperties.SetItemStatus(row, current ? I18n.T("player.nowPlaying") : "");

            coverPlayIcon.Visibility = playing ? Visibility.Collapsed : Visibility.Visible;
            coverPauseIcon.Visibility = playing ? Visibility.Visible : Visibility.Collapsed;

            if (num != null && activeIcon != null && activeEq != null)
            {
                num.Visibility = current ? Visibility.Collapsed : Visibility.Visible;
                bool useEq = current && MotionUi.RichMotion;
                activeIcon.Foreground = Ui.Brush(accentHex);
                activeIcon.Visibility = current && !useEq ? Visibility.Visible : Visibility.Collapsed;
                activeEq.Visibility = useEq ? Visibility.Visible : Visibility.Collapsed;
                MotionUi.UpdateEqualizer(activeEq, useEq, model.Playing, accentColor);
            }
            if (coverActiveOverlay != null && coverActiveEq != null && coverActiveIcon != null)
            {
                bool showActiveCover = current && !showHover;
                coverActiveOverlay.Visibility = showActiveCover ? Visibility.Visible : Visibility.Collapsed;
                bool useEq = showActiveCover && MotionUi.RichMotion;
                coverActiveIcon.Foreground = Ui.Brush(accentHex);
                coverActiveIcon.Visibility = showActiveCover && !useEq ? Visibility.Visible : Visibility.Collapsed;
                coverActiveEq.Visibility = useEq ? Visibility.Visible : Visibility.Collapsed;
                MotionUi.UpdateEqualizer(coverActiveEq, useEq, model.Playing, accentColor);
            }

            MotionUi.SetOpacity(coverPlayOverlay, showHover ? 1f : 0f, durationMs: instant ? 0 : 140, requireRich: false);
            MotionUi.SetScale(coverGlyphs, !showHover ? (MotionUi.RichMotion ? 0.86f : 1f) : coverHovered ? 1.12f : 1f, durationMs: instant ? 0 : 140, requireRich: true);
        }
        PaintArtist(theme => { surfaceColor = ArtistThemes.Color(theme.Surface); UpdateRowVisuals(instant: true); });
        if (Ui.IsClay) RegisterClayTintRepaint(row, () => UpdateRowVisuals(instant: true));
        UpdateRowVisuals(instant: true);
        PointerEventHandler enter = (_, _) => { hovered = true; UpdateRowVisuals(); };
        PointerEventHandler exit = (_, _) => { hovered = false; coverHovered = false; UpdateRowVisuals(); };
        PointerEventHandler coverEnter = (_, _) => { coverHovered = true; UpdateRowVisuals(); };
        PointerEventHandler coverExit = (_, _) => { coverHovered = false; UpdateRowVisuals(); };
        RoutedEventHandler rowGotFocus = (_, _) => { rowFocused = true; UpdateRowVisuals(); };
        RoutedEventHandler rowLostFocus = (_, _) => { rowFocused = false; UpdateRowVisuals(); };
        RoutedEventHandler playHitGotFocus = (_, _) => { playHitFocused = true; UpdateRowVisuals(); };
        RoutedEventHandler playHitLostFocus = (_, _) => { playHitFocused = false; UpdateRowVisuals(); };
        PointerEventHandler coverTap = (_, _) => _ = model.RunAsync(() => model.PlayOrToggleAsync(song, collection, model.PageContext));
        global::Windows.Foundation.TypedEventHandler<UIElement, ContextRequestedEventArgs> ctx = (_, args) => { SongMenu(song, model.PageContext).ShowAt(row); args.Handled = true; };
        System.ComponentModel.PropertyChangedEventHandler playbackChanged = (_, args) =>
        {
            if (args.PropertyName is nameof(model.Current) or nameof(model.Playing)) UpdateRowVisuals();
        };
        Action motionChanged = () => UpdateRowVisuals(instant: true);
        row.PointerEntered += enter; row.PointerExited += exit; row.PointerCanceled += exit; row.PointerCaptureLost += exit;
        row.GotFocus += rowGotFocus; row.LostFocus += rowLostFocus;
        row.ContextRequested += ctx;
        playHit.GotFocus += playHitGotFocus; playHit.LostFocus += playHitLostFocus;
        cover.PointerEntered += coverEnter; cover.PointerExited += coverExit; cover.PointerCanceled += coverExit; cover.PointerCaptureLost += coverExit;
        cover.PointerPressed += coverTap;
        model.PropertyChanged += playbackChanged;
        MotionUi.Changed += motionChanged;
        Ui.OnRelease(row, () =>
        {
            row.PointerEntered -= enter; row.PointerExited -= exit; row.PointerCanceled -= exit; row.PointerCaptureLost -= exit;
            row.GotFocus -= rowGotFocus; row.LostFocus -= rowLostFocus;
            row.ContextRequested -= ctx;
            cover.PointerEntered -= coverEnter; cover.PointerExited -= coverExit; cover.PointerCanceled -= coverExit; cover.PointerCaptureLost -= coverExit;
            cover.PointerPressed -= coverTap;
            model.PropertyChanged -= playbackChanged;
            MotionUi.Changed -= motionChanged;
            if (activeEq != null) MotionUi.UpdateEqualizer(activeEq, false, false, default);
            if (coverActiveEq != null) MotionUi.UpdateEqualizer(coverActiveEq, false, false, default);
        });
        Ui.OnRelease(playHit, () => { playHit.GotFocus -= playHitGotFocus; playHit.LostFocus -= playHitLostFocus; });

        outer.Child = row;
        return outer;
    }

    private Button ArtistShelfTitleButton(string title, bool expanded, Action onClick)
    {
        var label = Ui.Heading(title, 21);
        label.Foreground = Ui.Brush("#FFFFFF");
        label.CharacterSpacing = -20;
        var chevron = Ui.Icon(expanded ? "down" : "forward", 18);
        Ui.Tint(chevron, Ui.Brush("#FFFFFF99"));
        chevron.Margin = new(4, 2, 0, 0);
        var content = Ui.Row(label, chevron);
        content.Spacing = 4;
        var button = Ui.Button(title, onClick);
        button.Content = content;
        button.Padding = new(0, 2, 8, 2);
        button.MinHeight = 36;
        button.Background = Ui.Brush("#00000000");
        button.BorderThickness = new(0);
        button.HorizontalAlignment = HorizontalAlignment.Left;
        button.Resources["ButtonBackgroundPointerOver"] = Ui.Brush("#FFFFFF10");
        button.Resources["ButtonBackgroundPressed"] = Ui.Brush("#FFFFFF1A");
        ArtistFocus(button);
        return button;
    }

    private FrameworkElement ArtistReleaseShelf(string title, IEnumerable<YouTubeAlbum> source, bool singles)
    {
        var items = source.ToArray();
        bool expanded = singles ? artistSinglesExpanded : artistAlbumsExpanded;
        bool moreAvailable = singles ? model.MoreSinglesAvailable : model.MoreAlbumsAvailable;
        bool canExpand = expanded || moreAvailable || items.Length > 6;

        void Toggle()
        {
            if (singles) artistSinglesExpanded = !artistSinglesExpanded;
            else artistAlbumsExpanded = !artistAlbumsExpanded;
            bool nowExpanded = singles ? artistSinglesExpanded : artistAlbumsExpanded;
            if (nowExpanded && moreAvailable) _ = model.RunAsync(() => model.ReleasesAsync(singles));
            else BuildCatalog();
        }

        if (expanded)
        {
            var section = new StackPanel { Spacing = 14, Margin = new(0, 24, 0, 0) };
            var heading = new Grid { ColumnSpacing = 12, MinHeight = 36 };
            heading.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            heading.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
            heading.Children.Add(ArtistShelfTitleButton(title, true, Toggle));
            var collapse = Ui.Button("Mostrar menos", Toggle);
            collapse.FontSize = 13; collapse.Background = Ui.Brush("#00000000"); collapse.BorderThickness = new(0);
            StyleArtistCatalogButton(collapse);
            Grid.SetColumn(collapse, 1);
            heading.Children.Add(collapse);
            section.Children.Add(heading);

            var grid = CatalogResponsiveGrid(168, 16);
            foreach (var album in items) grid.Children.Add(ArtistReleaseCard(album, fixedWidth: double.NaN));
            section.Children.Add(grid);

            if (moreAvailable)
            {
                var more = Ui.Button("Ver más " + title.ToLowerInvariant(), () => _ = model.RunAsync(() => model.ReleasesAsync(singles)));
                more.HorizontalAlignment = HorizontalAlignment.Center;
                more.Margin = new(0, 8, 0, 0);
                ArtistGlass(more);
                section.Children.Add(more);
            }
            return section;
        }

        var cards = items.Select(album => ArtistReleaseCard(album, fixedWidth: 176)).ToArray();
        return ArtistHorizontalShelf(title, cards, canExpand ? Toggle : null);
    }

    private FrameworkElement ArtistVideoShelf()
    {
        string title = I18n.T("catalog.musicVideos");
        var items = model.Videos.ToArray();
        bool expanded = artistVideosExpanded;
        bool moreAvailable = model.MoreArtistVideosAvailable;
        bool canExpand = expanded || moreAvailable || items.Length > 4;

        void Toggle()
        {
            artistVideosExpanded = !artistVideosExpanded;
            if (artistVideosExpanded) _ = model.PrepareVideoAsync();
            if (artistVideosExpanded && moreAvailable)
            {
                BuildCatalog();
                _ = model.RunAsync(() => model.ArtistVideosAsync());
            }
            else
            {
                BuildCatalog();
            }
        }

        if (expanded)
        {
            var section = new StackPanel { Spacing = 14, Margin = new(0, 24, 0, 0) };
            AutomationProperties.SetName(section, title);
            var heading = new Grid { ColumnSpacing = 12, MinHeight = 36 };
            heading.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            heading.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
            heading.Children.Add(ArtistShelfTitleButton(title, true, Toggle));
            var collapse = Ui.Button("Mostrar menos", Toggle);
            collapse.FontSize = 13; collapse.Background = Ui.Brush("#00000000"); collapse.BorderThickness = new(0);
            StyleArtistCatalogButton(collapse);
            Grid.SetColumn(collapse, 1);
            heading.Children.Add(collapse);
            section.Children.Add(heading);

            var grid = CatalogResponsiveGrid(220, 16);
            for (int i = 0; i < items.Length; i++)
                grid.Children.Add(VideoCard(items[i], () => model.Videos.ToArray(), i, model.PageContext));
            section.Children.Add(grid);

            if (moreAvailable)
            {
                var more = Ui.Button("Ver más " + title.ToLowerInvariant(), () => _ = model.RunAsync(() => model.ArtistVideosAsync()));
                more.HorizontalAlignment = HorizontalAlignment.Center;
                more.Margin = new(0, 8, 0, 0);
                ArtistGlass(more);
                section.Children.Add(more);
            }
            return section;
        }

        var cards = items.Select((video, index) => VideoCard(video, () => model.Videos.ToArray(), index, model.PageContext, fixedWidth: 248)).ToArray();
        return ArtistHorizontalShelf(title, cards, canExpand ? Toggle : null, canExpand ? I18n.T("search.seeAll") : null);
    }

    private FrameworkElement ArtistSimilarShelf(string title, IEnumerable<YouTubeArtist> artists)
    {
        var cards = artists.Select(ArtistSimilarCard).ToArray();
        return ArtistHorizontalShelf(title, cards, onToggleExpand: null);
    }

    private FrameworkElement ArtistHorizontalShelf(string title, FrameworkElement[] cards, Action? onToggleExpand, string? seeAllLabel = null)
    {
        var section = new StackPanel { Spacing = 12, Margin = new(0, 24, 0, 0) };
        AutomationProperties.SetName(section, title);

        var heading = new Grid { ColumnSpacing = 12, MinHeight = 36 };
        heading.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        heading.ColumnDefinitions.Add(new() { Width = GridLength.Auto });

        if (onToggleExpand != null)
        {
            heading.Children.Add(ArtistShelfTitleButton(title, false, onToggleExpand));
        }
        else
        {
            var label = Ui.Heading(title, 21);
            label.Foreground = Ui.Brush("#FFFFFF");
            label.CharacterSpacing = -20;
            label.VerticalAlignment = VerticalAlignment.Center;
            heading.Children.Add(label);
        }

        var row = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 12,
            Padding = Ui.IsClay ? new(12, 8, 12, 18) : new(4)
        };
        foreach (var card in cards) row.Children.Add(card);

        var scroll = new ScrollViewer
        {
            Content = row,
            HorizontalScrollMode = ScrollMode.Enabled,
            VerticalScrollMode = ScrollMode.Disabled,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden,
            VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
            ZoomMode = ZoomMode.Disabled,
            IsTabStop = false,
            Margin = Ui.IsClay ? new(-12, -8, -12, -18) : new(-12, -4, -12, 0),
        };

        void Move(double direction) => scroll.ChangeView(Math.Clamp(scroll.HorizontalOffset + direction * Math.Max(220, scroll.ViewportWidth * .82), 0, scroll.ScrollableWidth), null, null, !MotionUi.BaseMotion);
        var previous = Ui.IconButton("back", "Anterior en " + title, () => Move(-1), 34);
        var next = Ui.IconButton("back", "Siguiente en " + title, () => Move(1), 34);
        ((FrameworkElement)next.Content).RenderTransformOrigin = new(.5, .5);
        ((FrameworkElement)next.Content).RenderTransform = new RotateTransform { Angle = 180 };
        foreach (var arrow in new[] { previous, next })
        {
            arrow.CornerRadius = new(17);
            if (Ui.IsClay)
            {
                void PaintArrow()
                {
                    var p = ClayVisuals.EffectivePalette(true);
                    arrow.Background = Ui.Brush(p.Raised);
                    arrow.BorderBrush = Ui.Brush(p.GlassBorder);
                    arrow.BorderThickness = new(1);
                    arrow.Resources["ButtonBackgroundPointerOver"] = Ui.Brush(p.Raised);
                    arrow.Resources["ButtonBackgroundPressed"] = new SolidColorBrush(ClayVisuals.PressedColor(p.Raised, tinted: true));
                    arrow.Resources["ButtonBorderBrushPointerOver"] = Ui.Brush(p.GlassBorder);
                    arrow.Resources["ButtonBorderBrushPressed"] = Ui.Brush(p.Focus);
                    if (arrow.Content is FrameworkElement icon) Ui.Tint(icon, Ui.Brush(p.Text));
                    ArtistFocus(arrow);
                }
                PaintArrow();
                RegisterClayTintRepaint(arrow, PaintArrow);
            }
            else
            {
                arrow.Background = Ui.Brush("#FFFFFF12");
                arrow.BorderBrush = Ui.Brush("#FFFFFF1C");
                arrow.BorderThickness = new(1);
                arrow.Resources["ButtonBackgroundPointerOver"] = Ui.Brush("#FFFFFF22");
                arrow.Resources["ButtonBackgroundPressed"] = Ui.Brush("#FFFFFF2E");
                if (arrow.Content is FrameworkElement icon) Ui.Tint(icon, Ui.Brush("#FFFFFF"));
                ArtistFocus(arrow);
            }
        }

        var tools = Ui.Row();
        tools.Spacing = 6;
        if (onToggleExpand != null && seeAllLabel != null)
        {
            var seeAll = Ui.Button(seeAllLabel, onToggleExpand);
            seeAll.FontSize = 13;
            seeAll.Background = Ui.Brush("#00000000");
            seeAll.BorderThickness = new(0);
            StyleArtistCatalogButton(seeAll);
            tools.Children.Add(seeAll);
        }
        tools.Children.Add(previous);
        tools.Children.Add(next);
        Grid.SetColumn(tools, 1);
        heading.Children.Add(tools);

        void Measure()
        {
            bool scrollable = scroll.ScrollableWidth > 2;
            previous.Visibility = next.Visibility = scrollable ? Visibility.Visible : Visibility.Collapsed;
            tools.Visibility = scrollable || (onToggleExpand != null && seeAllLabel != null) ? Visibility.Visible : Visibility.Collapsed;
            previous.IsEnabled = scroll.HorizontalOffset > 2;
            next.IsEnabled = scroll.HorizontalOffset < scroll.ScrollableWidth - 2;
        }
        EventHandler<ScrollViewerViewChangedEventArgs> changed = (_, _) => { artistShelfOffsets[title] = scroll.HorizontalOffset; Measure(); };
        SizeChangedEventHandler resized = (_, _) => Measure();
        RoutedEventHandler loaded = (_, _) => { scroll.ChangeView(artistShelfOffsets.GetValueOrDefault(title), null, null, true); Measure(); };
        KeyEventHandler keys = (_, args) => {
            if (args.Key is not (global::Windows.System.VirtualKey.Left or global::Windows.System.VirtualKey.Right or global::Windows.System.VirtualKey.Home or global::Windows.System.VirtualKey.End)) return;
            var buttons = row.Children.Select(c => c as Button ?? Ui.Find<Button>(c)).Where(b => b != null).Cast<Button>().ToArray();
            var focused = FocusManager.GetFocusedElement(root.XamlRoot) as Button;
            int index = Array.IndexOf(buttons, focused);
            if (index < 0) return;
            int target = args.Key == global::Windows.System.VirtualKey.Home ? 0 : args.Key == global::Windows.System.VirtualKey.End ? buttons.Length - 1 : Math.Clamp(index + (args.Key == global::Windows.System.VirtualKey.Right ? 1 : -1), 0, buttons.Length - 1);
            args.Handled = true;
            buttons[target].Focus(FocusState.Keyboard);
            buttons[target].StartBringIntoView(new BringIntoViewOptions { AnimationDesired = WindowsIntegration.AnimationsEnabled });
        };
        scroll.ViewChanged += changed; scroll.SizeChanged += resized; scroll.Loaded += loaded; scroll.KeyDown += keys;
        Ui.OnRelease(scroll, () => { artistShelfOffsets[title] = scroll.HorizontalOffset; scroll.ViewChanged -= changed; scroll.SizeChanged -= resized; scroll.Loaded -= loaded; scroll.KeyDown -= keys; });

        section.Children.Add(heading);
        section.Children.Add(scroll);
        return section;
    }

    private FrameworkElement ArtistReleaseCard(YouTubeAlbum album, double fixedWidth)
    {
        bool responsive = double.IsNaN(fixedWidth);
        bool clay = Ui.IsClay;
        var artwork = CatalogArtworkView(album.Artwork, responsive ? 160 : fixedWidth - (clay ? 20 : 16));
        artwork.CornerRadius = new(clay ? ClayVisuals.ContainerRadius - 10 : 10);
        artwork.BorderBrush = Ui.Brush("#FFFFFF14");
        artwork.BorderThickness = new(1);
        if (responsive) { artwork.Width = double.NaN; artwork.HorizontalAlignment = HorizontalAlignment.Stretch; }

        var panel = new StackPanel { Spacing = 6 };
        panel.Children.Add(artwork);
        var heading = Ui.Text(album.Title, 14, true);
        heading.Foreground = Ui.Brush("#FFFFFF");
        heading.MaxLines = 2;
        heading.TextTrimming = TextTrimming.CharacterEllipsis;
        panel.Children.Add(heading);
        var year = CatalogTruncatedText(album.Year?.ToString() ?? "Lanzamiento", 12.5);
        year.Foreground = Ui.Brush(ArtistSecondaryText);
        panel.Children.Add(year);

        var button = Ui.Button(album.Title, () => { MotionUi.CaptureFlight(root, artwork, artwork.CornerRadius); _ = model.RunAsync(() => model.AlbumAsync(album.Id)); });
        button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        button.VerticalAlignment = VerticalAlignment.Top;
        if (!responsive) button.Width = fixedWidth;
        else button.HorizontalAlignment = HorizontalAlignment.Stretch;
        ToolTipService.SetToolTip(button, album.Title);
        ArtistFocus(button);
        MotionUi.AttachTactile(button, TactileKind.Card);
        if (responsive)
        {
            SizeChangedEventHandler resize = (_, args) => artwork.Height = Math.Max(80, args.NewSize.Width - (clay ? 20 : 16));
            button.SizeChanged += resize;
            Ui.OnRelease(button, () => button.SizeChanged -= resize);
        }
        if (!clay)
        {
            button.Content = panel;
            button.Padding = new(8);
            button.CornerRadius = new(12);
            button.Background = Ui.Brush("#00000000");
            button.BorderThickness = new(0);
            button.Resources["ButtonBackgroundPointerOver"] = Ui.Brush("#FFFFFF10");
            button.Resources["ButtonBackgroundPressed"] = Ui.Brush("#FFFFFF1A");
            return button;
        }
        var hl = StyleClayArtistCard(button, panel, ClayVisuals.ContainerRadius, padding: 10, useSurface: true);
        var wrapped = ClayVisuals.WrapCardWithShadow(button, (float)ClayVisuals.ContainerRadius, isChrome: false, tinted: true, blurRadius: 18f, offsetY: 6f);
        ClayVisuals.AttachPressed(button, hl, tinted: true);
        return wrapped;
    }

    private Border StyleClayArtistCard(Button button, UIElement content, double radius, double padding, bool useSurface)
    {
        button.Padding = new(0);
        button.Content = ClayVisuals.WrapWithHighlight(content, new(radius), new(padding), out var hl, tinted: true);
        ClayVisuals.SetPill(button, radius);
        button.BorderThickness = new(1);
        button.HorizontalAlignment = HorizontalAlignment.Stretch;
        button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        void Paint()
        {
            var p = ClayVisuals.EffectivePalette(true);
            string baseHex = useSurface ? p.Surface : p.Raised;
            button.Background = Ui.Brush(baseHex);
            button.BorderBrush = Ui.Brush(p.GlassBorder);
            button.Resources["ButtonBackgroundPointerOver"] = Ui.Brush(p.Raised);
            button.Resources["ButtonBackgroundPressed"] = new SolidColorBrush(ClayVisuals.PressedColor(baseHex, tinted: true));
            button.Resources["ButtonBorderBrushPointerOver"] = Ui.Brush(p.GlassBorder);
            button.Resources["ButtonBorderBrushPressed"] = Ui.Brush(p.Focus);
            hl.BorderBrush = ClayVisuals.HighlightBorder(tinted: true);
            ArtistFocus(button);
        }
        Paint();
        RegisterClayTintRepaint(button, Paint);
        return hl;
    }

    private FrameworkElement ArtistSimilarCard(YouTubeArtist artist)
    {
        bool clay = Ui.IsClay;
        var artwork = CatalogArtworkView(artist.Artwork, clay ? 120 : 124, round: true);
        artwork.BorderBrush = Ui.Brush("#FFFFFF16");
        artwork.BorderThickness = new(1);
        artwork.HorizontalAlignment = HorizontalAlignment.Center;

        var panel = new StackPanel { Spacing = 10, HorizontalAlignment = HorizontalAlignment.Center };
        panel.Children.Add(artwork);
        var name = Ui.Text(artist.Name, 13.5, true);
        name.Foreground = Ui.Brush("#FFFFFF");
        name.TextAlignment = TextAlignment.Center;
        name.HorizontalAlignment = HorizontalAlignment.Center;
        name.MaxLines = 2;
        name.TextTrimming = TextTrimming.CharacterEllipsis;
        panel.Children.Add(name);

        var button = Ui.Button(artist.Name, () => { MotionUi.CaptureFlight(root, artwork, new CornerRadius(1000)); _ = model.RunAsync(() => model.ArtistAsync(artist.Id)); });
        button.Width = 140;
        button.HorizontalContentAlignment = HorizontalAlignment.Center;
        button.VerticalAlignment = VerticalAlignment.Top;
        ToolTipService.SetToolTip(button, artist.Name);
        ArtistFocus(button);
        MotionUi.AttachTactile(button, TactileKind.Card);
        if (!clay)
        {
            button.Content = panel;
            button.Padding = new(8);
            button.CornerRadius = new(12);
            button.Background = Ui.Brush("#00000000");
            button.BorderThickness = new(0);
            button.Resources["ButtonBackgroundPointerOver"] = Ui.Brush("#FFFFFF10");
            button.Resources["ButtonBackgroundPressed"] = Ui.Brush("#FFFFFF1A");
            return button;
        }
        var hl = StyleClayArtistCard(button, panel, ClayVisuals.ContainerRadius, padding: 10, useSurface: true);
        button.HorizontalContentAlignment = HorizontalAlignment.Center;
        var wrapped = ClayVisuals.WrapCardWithShadow(button, (float)ClayVisuals.ContainerRadius, isChrome: false, tinted: true, blurRadius: 18f, offsetY: 6f);
        ClayVisuals.AttachPressed(button, hl, tinted: true);
        return wrapped;
    }

    // Mirrors the web ArtistBiography dialog: a full-width hero (artwork || banner, cover-cropped at
    // object-position center 29 %) fading into the deep colour, the name over it, and a round close button.
    private async Task ShowArtistAboutAsync(Button source, string name, string artwork, string description)
    {
        const double DialogWidth = 540, HeroArtHeight = 300, HeroPlainHeight = 124;
        var theme = artistTheme ?? PendingArtistTheme;
        string deepHex = theme.Deep;
        var deep = Ui.Brush(deepHex);
        var deepColor = ArtistThemes.Color(deepHex);
        var transparentDeep = Color.FromArgb(0, deepColor.R, deepColor.G, deepColor.B);
        bool hasArt = !string.IsNullOrWhiteSpace(artwork);
        double heroHeight = hasArt ? HeroArtHeight : HeroPlainHeight;

        var heroBackground = new LinearGradientBrush { StartPoint = new(0, 0), EndPoint = new(0, 1) };
        heroBackground.GradientStops.Add(new() { Color = ArtistThemes.Color(theme.Base), Offset = 0 });
        heroBackground.GradientStops.Add(new() { Color = deepColor, Offset = 1 });
        var hero = new Grid { Height = heroHeight, Background = heroBackground,
            Clip = new RectangleGeometry { Rect = new(0, 0, DialogWidth, heroHeight) } };
        bool released = false;
        if (hasArt)
        {
            var image = new Image { Stretch = Stretch.Fill, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top };
            hero.Children.Add(image);
            var fade = new LinearGradientBrush { StartPoint = new(0, 0), EndPoint = new(0, 1) };
            fade.GradientStops.Add(new() { Color = transparentDeep, Offset = .2 });
            fade.GradientStops.Add(new() { Color = deepColor, Offset = 1 });
            hero.Children.Add(new Border { Background = fade, IsHitTestVisible = false });
            async Task LoadHero()
            {
                try
                {
                    var result = await model.Artwork.GetAsync(artwork, ArtworkRequest(DialogWidth));
                    if (released) return;
                    double sourceWidth = Math.Max(1, result.Width), sourceHeight = Math.Max(1, result.Height);
                    double scale = Math.Max(DialogWidth / sourceWidth, heroHeight / sourceHeight);
                    double width = sourceWidth * scale, height = sourceHeight * scale;
                    image.Width = width; image.Height = height;
                    image.Margin = new((DialogWidth - width) / 2, (heroHeight - height) * .29, 0, 0);
                    Ui.Cover(image, result.Path, width, height, result.Width, result.Height);
                }
                catch { /* Keeps the gradient hero, like the web placeholder. */ }
            }
            _ = LoadHero();
        }
        var title = Ui.Heading(name, 41);
        title.FontWeight = Microsoft.UI.Text.FontWeights.ExtraBold;
        title.CharacterSpacing = -45;
        title.LineHeight = 43;
        title.TextWrapping = TextWrapping.Wrap;
        title.VerticalAlignment = VerticalAlignment.Bottom;
        title.Margin = new(28, 0, 28, 12);
        title.Tag = "display";
        hero.Children.Add(title);

        var heading = Ui.Heading("Acerca de", 18);
        AutomationProperties.SetHeadingLevel(title, AutomationHeadingLevel.Level1);
        AutomationProperties.SetHeadingLevel(heading, AutomationHeadingLevel.Level2);
        var biography = Ui.Text(description, 15);
        biography.LineHeight = 25;
        biography.IsTextSelectionEnabled = true;
        foreach (var text in new[] { title, heading }) text.Foreground = frameWhite;
        biography.Foreground = Ui.Brush("#EDEDF0");
        var copy = new StackPanel { Spacing = 10, Padding = new(28, 18, 28, 32), Children = { heading, biography } };
        var content = new StackPanel { Width = DialogWidth, Children = { hero, copy } };
        var scroll = new ScrollViewer { Content = content, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto, MaxHeight = Math.Clamp(root.ActualHeight - 120, 160, 720) };

        var clayAboutPalette = Ui.IsClay ? ClayVisuals.EffectivePalette(true) : null;
        var close = new Button
        {
            Name = "CloseButton", Width = 44, Height = 44, CornerRadius = new(22), Padding = new(0), Margin = new(0, 8, 12, 0),
            HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top,
            HorizontalContentAlignment = HorizontalAlignment.Center, VerticalContentAlignment = VerticalAlignment.Center,
            Background = deep, BorderThickness = new(0), Foreground = clayAboutPalette != null ? Ui.Brush(clayAboutPalette.Text) : frameWhite,
            Content = new FontIcon { FontFamily = new("Segoe Fluent Icons"), Glyph = "", FontSize = 16 },
        };
        close.Resources["ButtonBackgroundPointerOver"] = Ui.Brush("#FFFFFF24");
        close.Resources["ButtonBackgroundPressed"] = Ui.Brush("#FFFFFF33");
        close.Resources["ButtonForegroundPointerOver"] = close.Foreground;
        close.Resources["ButtonForegroundPressed"] = close.Foreground;
        AutomationProperties.SetName(close, "Cerrar");
        ToolTipService.SetToolTip(close, "Cerrar");
        var layout = new Grid { Children = { scroll, close } };

        var dialog = new ContentDialog { XamlRoot = root.XamlRoot, RequestedTheme = ElementTheme.Dark, Content = layout };
        RoutedEventHandler hide = (_, _) => dialog.Hide();
        close.Click += hide;
        AutomationProperties.SetName(dialog, $"Acerca de {name}");
        dialog.Resources["ContentDialogBackground"] = deep;
        dialog.Resources["ContentDialogPadding"] = new Thickness(0);
        // WinUI lays a translucent layer over the content area; without it the copy matches the hero's deep fade.
        dialog.Resources["ContentDialogTopOverlay"] = Ui.Brush("#00000000");
        dialog.Resources["ContentDialogMaxWidth"] = DialogWidth + 2;
        dialog.Resources["ContentDialogMaxHeight"] = 760d;
        Appearance.SetStyle(dialog, () => {
            dialog.Background = deep;
            dialog.Foreground = frameWhite;
            dialog.CornerRadius = new(Ui.IsClay ? ClayVisuals.ContainerRadius : 16);
        });
        ClayVisuals.StyleDialog(dialog, tinted: true, explicitBackgroundHex: deepHex);
        Appearance.Apply(content);
        try { await dialog.ShowAsync(); }
        finally
        {
            released = true;
            close.Click -= hide;
            Ui.ReleaseTree(content);
            if (source.IsLoaded) source.Focus(FocusState.Programmatic);
        }
    }

    /// <summary>A white disc whose glyph takes the page's deep colour; green clashes with red or blue pages.</summary>
    private Button ArtistPlayButton(Action action, double size = 56, bool iconOnly = true)
    {
        if (Ui.IsClay)
        {
            if (!iconOnly)
            {
                var pill = Ui.PrimaryButton("Reproducir", action);
                void PaintPill()
                {
                    ClayVisuals.StyleButton(pill, tinted: true, accent: true);
                    SetCollectionButtonContent(pill, "play", "Reproducir");
                }
                PaintPill();
                RegisterClayTintRepaint(pill, PaintPill);
                return pill;
            }
            var disc = Ui.PlayButton(action, size);
            disc.Padding = new(0);
            void PaintDisc()
            {
                ClayVisuals.StyleTintedPlayDisc(disc, size > 50 ? 22 : 18);
            }
            PaintDisc();
            RegisterClayTintRepaint(disc, PaintDisc);
            return disc;
        }
        var play = Ui.PlayButton(action, size);
        var ink = new SolidColorBrush(ArtistThemes.Color(PendingArtistTheme.Deep));
        play.Background = Ui.Brush("#FFFFFF"); play.Foreground = ink;
        play.Resources["ButtonBackgroundPointerOver"] = Ui.Brush("#F4F4F5"); play.Resources["ButtonForegroundPointerOver"] = ink;
        play.Resources["ButtonBackgroundPressed"] = Ui.Brush("#E4E4E7"); play.Resources["ButtonForegroundPressed"] = ink;
        Ui.SetIcon(play, "play", size > 50 ? 28 : 22);
        ArtistFocus(play);
        PaintArtist(theme => { ink.Color = ArtistThemes.Color(theme.Deep); play.FocusVisualSecondaryBrush = ink; });
        return play;
    }

    private static void ArtistFocus(FrameworkElement control)
    {
        if (Ui.IsClay) { ClayVisuals.StyleFocus(control, tinted: true); return; }
        control.FocusVisualPrimaryBrush = Ui.Brush("#FFFFFF");
        control.FocusVisualSecondaryBrush = Ui.Brush("#101012");
        control.FocusVisualPrimaryThickness = new(2);
        control.FocusVisualSecondaryThickness = new(2);
    }

    private static void StyleArtistCatalogButton(Button button)
    {
        var secondary = Ui.Brush(ArtistSecondaryText);
        var white = Ui.Brush(ThemePalette.Classic.Text);
        button.Foreground = secondary;
        button.Resources["ButtonForeground"] = secondary;
        button.Resources["ButtonForegroundPointerOver"] = white;
        button.Resources["ButtonForegroundPressed"] = white;
        button.Resources["ButtonBackgroundPointerOver"] = Ui.Brush("#FFFFFF14");
        button.Resources["ButtonBackgroundPressed"] = Ui.Brush("#FFFFFF20");
        ArtistFocus(button);
    }

    // Liquid glass for the icon-only artist header buttons, matching .artist-glass-button on the web.
    private void ArtistLiquidGlass(Button button, double size = 48)
    {
        if (Ui.IsClay)
        {
            void Paint()
            {
                ClayVisuals.StyleButton(button, tinted: true);
                if (button.Content is FrameworkElement icon) Ui.Tint(icon, button.Foreground);
            }
            Paint();
            RegisterClayTintRepaint(button, Paint);
            return;
        }
        float radius = (float)(size / 2);
        var originalContent = button.Content;
        if (originalContent is UIElement content)
        {
            var host = new Grid { Width = size, Height = size, IsHitTestVisible = false };
            var specular = new Border { IsHitTestVisible = false };
            button.Content = null;
            host.Children.Add(content);
            host.Children.Add(specular);
            button.Content = host;
            MotionSpecular.Attach(button, specular, cornerRadius: radius, radius: (float)(size * 2), peakAlpha: 0x3C);
        }
        static LinearGradientBrush Sheen() => new()
        {
            StartPoint = new(0.2, 0), EndPoint = new(0.8, 1),
            GradientStops = { new GradientStop { Offset = 0 }, new GradientStop { Offset = .42 }, new GradientStop { Offset = .58 }, new GradientStop { Offset = 1 } },
        };
        var fill = Sheen(); var hover = Sheen(); var pressed = Sheen();
        var rim = new LinearGradientBrush
        {
            StartPoint = new(0.5, 0), EndPoint = new(0.5, 1),
            GradientStops = { new GradientStop { Offset = 0, Color = Color.FromArgb(0x73, 255, 255, 255) }, new GradientStop { Offset = 1, Color = Color.FromArgb(0x1A, 255, 255, 255) } },
        };
        button.Background = fill; button.Foreground = Ui.Brush("#FFFFFF");
        if (originalContent is FrameworkElement icon) Ui.Tint(icon, button.Foreground);
        button.BorderBrush = rim; button.BorderThickness = new(1);
        button.Resources["ButtonBackgroundPointerOver"] = hover;
        button.Resources["ButtonBackgroundPressed"] = pressed;
        button.Resources["ButtonBorderBrushPointerOver"] = rim;
        button.Resources["ButtonBorderBrushPressed"] = rim;
        button.Resources["ButtonForegroundPointerOver"] = button.Foreground;
        button.Resources["ButtonForegroundPressed"] = button.Foreground;
        ArtistFocus(button);
        PaintArtist(theme => {
            var deep = ArtistThemes.Mix(ArtistThemes.Color(theme.Deep), ArtistThemes.Color("#0C0D10"), .35);
            var white = ArtistThemes.Color("#FFFFFF");
            void Paint(LinearGradientBrush brush, double lift)
            {
                double[] sheen = [.28, .09, .05, .16];
                for (var i = 0; i < sheen.Length; i++)
                {
                    var color = ArtistThemes.Mix(deep, white, sheen[i] + lift);
                    color.A = 0xDE;
                    brush.GradientStops[i].Color = color;
                }
            }
            Paint(fill, 0); Paint(hover, .08); Paint(pressed, -.04);
        });
    }

    private void ArtistGlass(Button button)
    {
        if (Ui.IsClay)
        {
            ClayVisuals.StyleButton(button, tinted: true);
            return;
        }
        var fill = new SolidColorBrush();
        var hover = new SolidColorBrush();
        var pressed = new SolidColorBrush();
        button.Background = fill; button.Foreground = Ui.Brush("#FFFFFF"); button.BorderBrush = Ui.Brush("#FFFFFF38");
        button.Resources["ButtonBackgroundPointerOver"] = hover;
        button.Resources["ButtonBackgroundPressed"] = pressed;
        button.Resources["ButtonForegroundPointerOver"] = button.Foreground;
        button.Resources["ButtonForegroundPressed"] = button.Foreground;
        ArtistFocus(button);
        PaintArtist(theme => {
            var deep = ArtistThemes.Color(theme.Deep);
            var white = ArtistThemes.Color("#FFFFFF");
            fill.Color = ArtistThemes.Mix(deep, white, .12);
            hover.Color = ArtistThemes.Mix(deep, white, .18);
            pressed.Color = ArtistThemes.Mix(deep, white, .09);
        });
    }

    // Header video: Apple Music's editorial clip of the artist, resolved and cached by the backend (POST /api/motion/resolve).
    private bool ArtistMotionWanted => model.Settings.MotionArt && model.Settings.Effects && WindowsIntegration.AnimationsEnabled && !MeteredNetwork(requireUnrestricted: true);

    private static (bool Metered, bool Strict)? networkCost;
    private static bool MeteredNetwork(bool requireUnrestricted = false)
    {
        if (networkCost == null)
        {
            try {
                var cost = NetworkInformation.GetInternetConnectionProfile()?.GetConnectionCost();
                bool restricted = cost?.Roaming == true || cost?.OverDataLimit == true;
                networkCost = (restricted || cost?.NetworkCostType is NetworkCostType.Fixed or NetworkCostType.Variable,
                    restricted || cost?.NetworkCostType != NetworkCostType.Unrestricted);
            } catch { networkCost = (false, true); }
        }
        return requireUnrestricted ? networkCost.Value.Strict : networkCost.Value.Metered;
    }

    private void AttachArtistVideo(Grid layers, string? key, Action<bool> visibility)
    {
        if (key == null) return;
        var albums = model.Albums.Concat(model.Singles).Select(album => album.Title.Trim())
            .Where(title => title.Length > 0).Distinct(StringComparer.OrdinalIgnoreCase).Take(40).Order(StringComparer.OrdinalIgnoreCase).ToArray();
        if (albums.Length == 0) return;
        string motionKey = key + "\n" + string.Join('\u001f', albums);
        if (artistVideo == null || artistVideoKey != motionKey) {
            ReleaseArtistVideo();
            var video = new LoopingVideo(DispatcherQueue) { VerticalAnchor = .22 };
            video.Failed += () => {
                ArtistMotionKnown[motionKey] = (null, Environment.TickCount64 + 15 * 60_000);
                artistVideoUrl = null;
            };
            artistVideo = video; artistVideoKey = motionKey;
            artistMotionEntry = new(model.Heading.Trim(), albums, key.StartsWith("youtube:", StringComparison.Ordinal) ? key[8..] : key);
        }
        var currentVideo = artistVideo;
        var view = currentVideo.View;
        (view.Parent as Panel)?.Children.Remove(view);
        layers.Children.Add(view);
        currentVideo.VisibilityChanged += visibility;
        visibility(currentVideo.Visible);
        Ui.OnRelease(layers, () => { currentVideo.VisibilityChanged -= visibility; layers.Children.Remove(view); });
        SyncArtistVideo();
    }

    private void ReleaseArtistVideo()
    {
        artistVideo?.Release(); artistVideo = null; artistVideoKey = artistVideoUrl = null; artistMotionEntry = null;
    }

    private async Task ResolveArtistMotionAsync(string key, ArtistMotionEntry entry)
    {
        const long maxWait = 30L * 24 * 3_600_000;
        try {
            var result = await model.Api.SendAsync<MotionArtResult>("api/motion/resolve", HttpMethod.Post, new { entry });
            string? url = result.Status == "ready" && !string.IsNullOrWhiteSpace(result.Url) ? result.Url : null;
            long wait = result.RetryAfterMs > 0 ? result.RetryAfterMs : result.Status == "none" ? maxWait : 15 * 60_000;
            ArtistMotionKnown[key] = (url, Environment.TickCount64 + (url != null ? 3_600_000 : Math.Clamp(wait, 1000, maxWait)));
        } catch (Exception error) {
            long wait = error.Data["RetryAfterMs"] is long retry ? Math.Clamp(retry, 1000, maxWait) : 15 * 60_000;
            ArtistMotionKnown[key] = (null, Environment.TickCount64 + wait);
        } finally { artistMotionPending.Remove(key); }
        if (artistVideoKey == key) SyncArtistVideo();
    }

    /// <summary>The header video runs only on its page, in a visible window, while the header is on screen.</summary>
    private void SyncArtistVideo()
    {
        if (artistVideo is not { } video || artistVideoKey is not { } key) return;
        bool onScreen = model.Page == "artist" && Visible && AppWindow.IsVisible && pageScroll.Visibility == Visibility.Visible
            && artistHeroStage is { } stage && pageScroll.VerticalOffset < Math.Max(1, stage.ActualHeight);
        if (!ArtistMotionWanted) {
            if (artistVideoUrl != null) { video.Hide(); artistVideoUrl = null; }
            return;
        }
        if (!onScreen) { video.Pause(); return; }
        if (artistVideoUrl != null) { video.Play(); return; }
        if (!ArtistMotionKnown.TryGetValue(key, out var known) || known.RetryAt <= Environment.TickCount64) {
            if (artistMotionEntry is { } entry && artistMotionPending.Add(key)) _ = ResolveArtistMotionAsync(key, entry);
            return;
        }
        if (known.Url == null || !Uri.TryCreate(model.Api.Http.BaseAddress, known.Url, out var source)) return;
        artistVideoUrl = known.Url;
        video.Fade = WindowsIntegration.AnimationsEnabled;
        video.Show(source);
        video.Play();
    }

    private void LayoutArtistReleases()
    {
        double width = pagePanel is { } page ? Math.Max(0, pageScroll.ActualWidth - page.Padding.Left - page.Padding.Right) : 0;
        if (layoutArtistOverview != null)
        {
            layoutArtistOverview(width);
            artistLatestRelease.Visibility = Visibility.Collapsed;
            return;
        }
        const double minSongs = 480, gap = 24;
        bool hasRelease = layoutLatestRelease != null;
        bool wide = hasRelease && width >= 700;
        double releaseWidth = wide ? Math.Min(Math.Clamp(width * .28, 196, 300), width - minSongs - gap) : 0;
        trackLayout.ColumnSpacing = wide ? gap : 0;
        trackLayout.RowSpacing = hasRelease && !wide ? 16 : 0;
        trackLayout.ColumnDefinitions[0].MinWidth = wide ? minSongs : 0;
        trackLayout.ColumnDefinitions[1].Width = new(releaseWidth);
        Grid.SetRow(artistLatestRelease, wide ? 0 : 1);
        Grid.SetColumn(artistLatestRelease, wide ? 1 : 0);
        artistLatestRelease.Visibility = hasRelease ? Visibility.Visible : Visibility.Collapsed;
        layoutLatestRelease?.Invoke(releaseWidth, wide);
    }
}
