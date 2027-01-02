using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;
using Openfy.Windows.Services;
using Openfy.Windows.ViewModels;
using Windows.Storage.Pickers;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    internal Window Host { get; }
    public Microsoft.UI.Windowing.AppWindow AppWindow { get; }
    public Microsoft.UI.Dispatching.DispatcherQueue DispatcherQueue => Host.DispatcherQueue;
    public string Title { get => Host.Title; set => Host.Title = value; }
    public UIElement Content { get => Host.Content; set => Host.Content = value; }
    public bool Visible => Host.Visible;
    public SystemBackdrop? SystemBackdrop { get => Host.SystemBackdrop; set => Host.SystemBackdrop = value; }
    public void Activate() => Host.Activate();
    public void Close() => Host.Close();
    public event global::Windows.Foundation.TypedEventHandler<object, WindowActivatedEventArgs> Activated { add => Host.Activated += value; remove => Host.Activated -= value; }
    public event global::Windows.Foundation.TypedEventHandler<object, WindowEventArgs> Closed { add => Host.Closed += value; remove => Host.Closed -= value; }
    public event global::Windows.Foundation.TypedEventHandler<object, WindowVisibilityChangedEventArgs> VisibilityChanged { add => Host.VisibilityChanged += value; remove => Host.VisibilityChanged -= value; }

    private readonly MainViewModel model;
    private readonly Action<string> openPlayer;
    private readonly StackPanel playlists = new() { Spacing = 4 };
    private Button? createPlaylistButton;
    private (bool Tinted, ClayTint? Tint)? createPlaylistTint;
    private readonly List<Action> clayTintRepaints = [];
    private void RegisterClayTintRepaint(FrameworkElement? owner, Action repaint)
    {
        clayTintRepaints.Add(repaint);
        if (owner != null) Ui.OnRelease(owner, () => clayTintRepaints.Remove(repaint));
    }
    private readonly StackPanel catalog = new() { Spacing = 12 };
    private readonly Grid side = new() { RowSpacing = 12, Padding = new Thickness(20) };
    private ListView tracks;
    private readonly Grid root;
    private readonly CollectionSearchBox search = new() { ShowClearButton = false, PlaceholderText = "¿Qué quieres escuchar?", MinWidth = 140, HorizontalAlignment = HorizontalAlignment.Stretch };
    private readonly Image cover = Ui.Image(40);
    private CancellationTokenSource? debounce;
    private bool following = true, queueVisible, lyricsVisible;
    private double? activeLyrics;
    private StackPanel? verses;
    private ScrollViewer? lyricsScroll;
    private string? sideLyricsKey;
    private EventHandler<object>? sideLyricsLayoutUpdated;
    private int sidePanelGeneration;
    private bool sidePanelClosing, sidePanelTranslationEnabled;
    private bool? lastSideWasQueue;
    private Microsoft.UI.Composition.CompositionScopedBatch? sidePanelBatch;
    private global::Windows.Foundation.TypedEventHandler<object, Microsoft.UI.Composition.CompositionBatchCompletedEventArgs>? sidePanelBatchCompleted;
    private ClayVisuals.ShadowBinding? sidePanelShadow;
    private LyricWords? activeLyricsWords;
    private Button? activeLyricsButton;
    private LyricSlot? activeLyricsLabel;
    private LyricsLine? activeLyricsLine;
    private double? activeLyricsNext;
    private int activeLyricsIndex = -1;
    private bool lyricsSweeping;
    private global::Windows.UI.Color LyricsLitColor => frameWhite.Color;
    private bool LightSideLyrics => !(Ui.IsClay && (AlbumSurfacePage || ArtistSurfacePage)) && !Ui.P.Overlay.Equals("#FFFFFF", StringComparison.OrdinalIgnoreCase);
    private global::Windows.UI.Color LyricsGlowColor => LightSideLyrics
        ? ArtistThemes.Color(Ui.P.Accent)
        : Ui.Themed ? ArtistThemes.Mix(global::Windows.UI.Color.FromArgb(255, 255, 255, 255), ArtistThemes.Color(Ui.IsClay ? ClayVisuals.EffectivePalette(AlbumSurfacePage || ArtistSurfacePage).AccentSoft : Ui.P.AccentSoft), .35)
        : LyricsLitColor;
    private void UpdateLyricsWordColors() => activeLyricsWords?.SetColors(LyricsLitColor, panelMuted.Color, LyricsGlowColor, PageEffects);
    private void RefreshSideLyricsEffects()
    {
        if (!lyricsVisible) return;
        UpdateLyricsWordColors();
        if (verses != null)
        {
            foreach (var button in verses.Children.OfType<Button>())
            {
                if (button.Tag is not int rowIndex || button.Content is not LyricSlot slot) continue;
                bool current = rowIndex == activeLyricsIndex;
                slot.Glow.Configure(LyricsGlowColor, PageEffects);
                slot.Glow.SetLevel(current && PageEffects ? LyricGlowLevel.Soft : LyricGlowLevel.None, PageEffects);
            }
        }
        UpdateLyricsSweep();
        if (activeLyricsWords != null) PaintLyricsWords(model.Position);
    }
    private DateTime lastCatalogBuild;
    private bool restoringSearch;
    private readonly List<Action> detach = [];
    private StackPanel? personalizationSection;
    public bool Exiting { get; set; }
    public bool LyricsOpen => lyricsVisible;
    private event Action? PanelsChanged;

    private void Subscribe(Action add, Action remove) { add(); detach.Add(remove); }
    private void BuildPlaylists()
    {
        foreach (var child in playlists.Children) Ui.ReleaseTree(child);
        playlists.Children.Clear();
        createPlaylistButton = null;
        if (navButtons.TryGetValue("favorites", out var favorites) && NavigationCollectionContent(favorites) is { } grid && grid.Children.OfType<StackPanel>().FirstOrDefault() is { } copy && copy.Children.Count > 1 && copy.Children[1] is TextBlock count) count.Text = (model.Library.Tracks.Count(track => track.Favorite) + model.Library.SavedSongs.Count(song => song.Favorite)) + " canciones";
        if (model.Library.Playlists.Count == 0)
        {
            var empty = new StackPanel { Spacing = 7, Margin = new(10, 24, 10, 0) };
            var heading = Ui.Text("Un lugar para cada momento.", 12, true);
            heading.Foreground = frameText; empty.Children.Add(heading);
            var hint = Ui.Muted("Crea tu primera playlist.", 12);
            hint.Foreground = frameMuted; empty.Children.Add(hint);
            var create = Ui.AsyncButton("Crear playlist", model, CreatePlaylistAsync);
            create.FontSize = 11;
            if (Ui.IsClay)
            {
                bool tinted = AlbumSurfacePage || ArtistSurfacePage;
                createPlaylistButton = create;
                createPlaylistTint = (tinted, ClayVisuals.ActiveTint);
                ClayVisuals.StyleButton(create, tinted);
            }
            else if (Ui.CustomPalette)
            {
                create.Foreground = frameText;
                create.Resources["ButtonForeground"] = frameText;
                create.Resources["ButtonForegroundPointerOver"] = frameWhite;
                create.Resources["ButtonForegroundPressed"] = frameWhite;
                create.Resources["ButtonBackground"] = frameSelection;
                create.Resources["ButtonBackgroundPointerOver"] = frameSurface;
                create.Resources["ButtonBackgroundPressed"] = frameSurface;
            }
            create.MinHeight = 36;
            create.Margin = new(0, 9, 0, 0);
            create.HorizontalAlignment = HorizontalAlignment.Left;
            empty.Children.Add(create); playlists.Children.Add(empty);
        }
        foreach (var playlist in model.Library.Playlists)
        {
            var button = CollectionButton(playlist.Name, "Playlist · " + playlist.TrackIds.Count + " canciones", "music", () => NavigateLocal("playlist", playlist.Id));
            var entry = model.Library.EntryForId(playlist.TrackIds.FirstOrDefault() ?? "");
            var artwork = entry == null ? null : model.Describe(entry).Artwork;
            if (NavigationCollectionContent(button) is { } row && row.Children[0] is Border picture) picture.Child = CatalogArtworkView(artwork, 44);
            StyleNavigationSelection(button, model.CurrentPlaylist?.Id == playlist.Id);
            var menu = new MenuFlyout();
            var rename = new MenuFlyoutItem { Text = "Renombrar" };
            RoutedEventHandler renameClick = async (_, _) => { var name = await AskAsync("Renombrar playlist", playlist.Name); if (name != null) await model.RunAsync(() => model.EditPlaylistAsync(playlist, name)); };
            rename.Click += renameClick; menu.Items.Add(rename);
            var share = new MenuFlyoutItem { Text = "Compartir playlist" };
            RoutedEventHandler shareClick = (_, _) => OpenFriends(playlist.Id);
            share.Click += shareClick; menu.Items.Add(share);
            var delete = new MenuFlyoutItem { Text = "Eliminar playlist" };
            RoutedEventHandler deleteClick = async (_, _) => {
                var confirm = new ContentDialog { XamlRoot = root.XamlRoot, RequestedTheme = ThemeStartup.ElementTheme, Title = "Eliminar «" + playlist.Name + "»", Content = "Las canciones de tu biblioteca se conservan.", PrimaryButtonText = "Eliminar", CloseButtonText = "Cancelar" };
                ClayVisuals.StyleDialog(confirm);
                if (await confirm.ShowAsync() == ContentDialogResult.Primary) await model.RunAsync(() => model.DeletePlaylistAsync(playlist));
            };
            delete.Click += deleteClick; menu.Items.Add(delete); button.ContextFlyout = menu;
            Ui.OnRelease(button, () => { rename.Click -= renameClick; share.Click -= shareClick; delete.Click -= deleteClick; button.ContextFlyout = null; menu.Items.Clear(); });
            playlists.Children.Add(button);
        }
    }
    private void ReturnToSearch()
    {
        debounce?.Cancel();
        bool restored = model.Page == "search" || model.RestoreSearch();
        if (!restored) { model.EmptySearch(); if (model.Query.Trim().Length >= 2) _ = model.SearchAsync(); }
        else { UpdateSearchSurface(); RestoreSearchOffset(); _ = model.SearchAsync(); }
        restoringSearch = true;
        try { if (search.Text != model.Query) search.Text = model.Query; }
        finally { restoringSearch = false; }
        if (!restored) search.Focus(FocusState.Programmatic);
    }
    private static readonly string[] SidePanelButtonStateKeys = [
        "ButtonBackgroundPointerOver", "ButtonBackgroundPressed",
        "ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed",
        "ButtonForegroundPointerOver", "ButtonForegroundPressed"
    ];

    private Button StyleSidePanelButton(Button button)
    {
        button.Foreground = frameText;
        button.Background = sidePanelButtonBg;
        button.BorderBrush = sidePanelButtonBorder;
        StateBrushes.Register(button, SidePanelButtonStateKeys)
            .Follow(sidePanelButtonHover, "ButtonBackgroundPointerOver")
            .Follow(sidePanelButtonPressed, "ButtonBackgroundPressed")
            .Follow(sidePanelButtonBorder, "ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed")
            .Follow(frameWhite, "ButtonForegroundPointerOver", "ButtonForegroundPressed");
        return button;
    }

    private void CancelSidePanelBatch()
    {
        if (sidePanelBatch == null) return;
        if (sidePanelBatchCompleted != null) sidePanelBatch.Completed -= sidePanelBatchCompleted;
        sidePanelBatchCompleted = null;
        sidePanelBatch.Dispose();
        sidePanelBatch = null;
    }

    private static void ResetSidePanelVisual(UIElement target, bool translationEnabled)
    {
        var visual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(target);
        if (translationEnabled)
        {
            visual.StopAnimation("Translation.X");
            visual.Properties.InsertVector3("Translation", System.Numerics.Vector3.Zero);
        }
        visual.StopAnimation("Scale");
        visual.StopAnimation("Opacity");
        visual.Scale = System.Numerics.Vector3.One;
        visual.Opacity = 1f;
    }

    private void CollapseSidePanel()
    {
        sidePanelClosing = false;
        lastSideWasQueue = null;
        ResetSidePanelVisual(sidePanel, sidePanelTranslationEnabled);
        if (sidePanelShadow?.ShadowHost is { } shadowHost)
        {
            ResetSidePanelVisual(shadowHost, sidePanelTranslationEnabled);
            shadowHost.Visibility = Visibility.Collapsed;
        }
        sidePanel.Visibility = Visibility.Collapsed;
        sidePanel.IsHitTestVisible = true;
        ClearSideLyrics();
        foreach (var child in side.Children) if (!ReferenceEquals(child, queuePanel)) Ui.ReleaseTree(child);
        side.Children.Clear();
    }

    private void ClearSideLyrics()
    {
        StopLyricsSweep();
        if (lyricsScroll != null && sideLyricsLayoutUpdated != null)
            lyricsScroll.LayoutUpdated -= sideLyricsLayoutUpdated;
        sideLyricsLayoutUpdated = null;
        if (activeLyricsWords != null)
        {
            if (activeLyricsButton != null && activeLyricsLabel != null) activeLyricsButton.Content = activeLyricsLabel;
            Ui.ReleaseTree(activeLyricsWords.Panel);
        }
        activeLyricsWords = null;
        activeLyricsButton = null;
        activeLyricsLabel = null;
        activeLyricsLine = null;
        activeLyricsNext = null;
        activeLyricsIndex = -1;
        verses = null;
        lyricsScroll = null;
        activeLyrics = null;
    }

    private void LayoutSidePanel()
    {
        double available = Ui.IsMinimal ? root.ActualWidth * .30 : root.ActualWidth - 40;
        sidePanel.Width = Math.Min(lyricsVisible ? 420 : 380, Math.Max(Ui.IsMinimal ? 208 : 240, available));
    }

    private void BuildSide()
    {
        bool wantOpen = queueVisible || lyricsVisible;
        PanelsChanged?.Invoke();
        if (!wantOpen)
        {
            if (sidePanel.Visibility == Visibility.Collapsed)
            {
                sidePanelClosing = false;
                lastSideWasQueue = null;
                sideLyricsKey = null;
                following = true;
                ClearSideLyrics();
                foreach (var child in side.Children) if (!ReferenceEquals(child, queuePanel)) Ui.ReleaseTree(child);
                side.Children.Clear();
                return;
            }
            if (sidePanelClosing) return;
            int own = ++sidePanelGeneration;
            CancelSidePanelBatch();
            if (Ui.IsMinimal || !PageEffects || released)
            {
                CollapseSidePanel();
                return;
            }
            sidePanelClosing = true;
            sidePanel.IsHitTestVisible = false;
            var visual = MotionUi.EnsureVisual(sidePanel, MotionUi.GetOrCreate(sidePanel), translation: true, center: true);
            var shadowHost = sidePanelShadow?.ShadowHost as FrameworkElement;
            var shadowVisual = shadowHost != null ? MotionUi.EnsureVisual(shadowHost, MotionUi.GetOrCreate(shadowHost), translation: true, center: true) : null;
            sidePanelTranslationEnabled = true;
            var compositor = visual.Compositor;
            using var ease = MotionTokens.EaseExit(compositor);
            using var slide = compositor.CreateScalarKeyFrameAnimation();
            slide.InsertKeyFrame(1f, 32f, ease);
            slide.Duration = TimeSpan.FromMilliseconds(190);
            using var fade = compositor.CreateScalarKeyFrameAnimation();
            fade.InsertKeyFrame(1f, 0f, ease);
            fade.Duration = TimeSpan.FromMilliseconds(190);
            using var shrink = compositor.CreateVector3KeyFrameAnimation();
            shrink.InsertKeyFrame(1f, new System.Numerics.Vector3(0.985f, 0.985f, 1f), ease);
            shrink.Duration = TimeSpan.FromMilliseconds(190);
            var batch = sidePanelBatch = compositor.CreateScopedBatch(Microsoft.UI.Composition.CompositionBatchTypes.Animation);
            sidePanelBatchCompleted = (_, _) => {
                CancelSidePanelBatch();
                if (released || own != sidePanelGeneration || queueVisible || lyricsVisible) return;
                CollapseSidePanel();
            };
            batch.Completed += sidePanelBatchCompleted;
            visual.StartAnimation("Translation.X", slide);
            visual.StartAnimation("Opacity", fade);
            if (MotionUi.RichMotion) visual.StartAnimation("Scale", shrink);
            if (shadowVisual != null)
            {
                shadowVisual.StartAnimation("Translation.X", slide);
                shadowVisual.StartAnimation("Opacity", fade);
                if (MotionUi.RichMotion) shadowVisual.StartAnimation("Scale", shrink);
            }
            batch.End();
            return;
        }
        int openGen = ++sidePanelGeneration;
        bool fromCollapsed = sidePanel.Visibility == Visibility.Collapsed;
        bool wasClosed = fromCollapsed || sidePanelClosing;
        bool modeChanged = !wasClosed && lastSideWasQueue != null && lastSideWasQueue != queueVisible;
        bool targetIsQueue = queueVisible;
        lastSideWasQueue = targetIsQueue;
        sidePanelClosing = false;
        CancelSidePanelBatch();
        ClearSideLyrics();
        // The queue view is kept and reused (QueueView); release everything else.
        foreach (var child in side.Children) if (!ReferenceEquals(child, queuePanel)) Ui.ReleaseTree(child);
        side.Children.Clear(); sidePanel.Visibility = Visibility.Visible; sidePanel.IsHitTestVisible = true;
        LayoutSidePanel();
        if (Ui.IsMinimal && wasClosed && PageEffects)
        {
            MotionUi.SetOpacity(sidePanel, 0, durationMs: 0);
            MotionUi.SetOpacity(sidePanel, 1, durationMs: 140);
        }
        if (!Ui.IsMinimal && wasClosed)
        {
            var visual = MotionUi.EnsureVisual(sidePanel, MotionUi.GetOrCreate(sidePanel), translation: true, center: true);
            var shadowHost = sidePanelShadow?.ShadowHost as FrameworkElement;
            var shadowVisual = shadowHost != null ? MotionUi.EnsureVisual(shadowHost, MotionUi.GetOrCreate(shadowHost), translation: true, center: true) : null;
            if (shadowHost != null) shadowHost.Visibility = sidePanel.Visibility;
            sidePanelTranslationEnabled = true;
            static void Stop(Microsoft.UI.Composition.Visual target)
            {
                target.StopAnimation("Translation.X");
                target.StopAnimation("Scale");
                target.StopAnimation("Opacity");
            }
            static void Reset(Microsoft.UI.Composition.Visual target)
            {
                Stop(target);
                target.Properties.InsertVector3("Translation", System.Numerics.Vector3.Zero);
                target.Scale = System.Numerics.Vector3.One;
                target.Opacity = 1f;
            }
            Stop(visual);
            if (shadowVisual != null) Stop(shadowVisual);
            if (!PageEffects)
            {
                Reset(visual);
                if (shadowVisual != null) Reset(shadowVisual);
            }
            else
            {
                if (fromCollapsed)
                {
                    var startTranslation = new System.Numerics.Vector3(32f, 0f, 0f);
                    var startScale = MotionUi.RichMotion ? new System.Numerics.Vector3(0.985f, 0.985f, 1f) : System.Numerics.Vector3.One;
                    visual.Properties.InsertVector3("Translation", startTranslation);
                    visual.Scale = startScale;
                    visual.Opacity = 0f;
                    if (shadowVisual != null)
                    {
                        shadowVisual.Properties.InsertVector3("Translation", startTranslation);
                        shadowVisual.Scale = startScale;
                        shadowVisual.Opacity = 0f;
                    }
                }
                var compositor = visual.Compositor;
                using var ease = MotionTokens.EaseStandard(compositor);
                var batch = sidePanelBatch = compositor.CreateScopedBatch(Microsoft.UI.Composition.CompositionBatchTypes.Animation);
                sidePanelBatchCompleted = (_, _) => {
                    CancelSidePanelBatch();
                    if (released || openGen != sidePanelGeneration || sidePanelClosing) return;
                    Reset(visual);
                    if (shadowVisual != null) Reset(shadowVisual);
                };
                batch.Completed += sidePanelBatchCompleted;
                if (MotionUi.RichMotion)
                {
                    using var slide = MotionTokens.SpringResponsiveScalar(compositor, 0f);
                    using var scale = MotionTokens.SpringResponsiveVector3(compositor, System.Numerics.Vector3.One);
                    using var fade = compositor.CreateScalarKeyFrameAnimation();
                    fade.InsertKeyFrame(1f, 1f, ease);
                    fade.Duration = TimeSpan.FromMilliseconds(180);
                    visual.StartAnimation("Translation.X", slide);
                    visual.StartAnimation("Scale", scale);
                    visual.StartAnimation("Opacity", fade);
                    if (shadowVisual != null)
                    {
                        using var shadowSlide = MotionTokens.SpringResponsiveScalar(compositor, 0f);
                        using var shadowScale = MotionTokens.SpringResponsiveVector3(compositor, System.Numerics.Vector3.One);
                        shadowVisual.StartAnimation("Translation.X", shadowSlide);
                        shadowVisual.StartAnimation("Scale", shadowScale);
                        shadowVisual.StartAnimation("Opacity", fade);
                    }
                }
                else
                {
                    using var slide = compositor.CreateScalarKeyFrameAnimation();
                    slide.InsertKeyFrame(1f, 0f, ease);
                    slide.Duration = TimeSpan.FromMilliseconds(220);
                    using var fade = compositor.CreateScalarKeyFrameAnimation();
                    fade.InsertKeyFrame(1f, 1f, ease);
                    fade.Duration = TimeSpan.FromMilliseconds(220);
                    visual.StartAnimation("Translation.X", slide);
                    visual.StartAnimation("Opacity", fade);
                    if (shadowVisual != null)
                    {
                        shadowVisual.StartAnimation("Translation.X", slide);
                        shadowVisual.StartAnimation("Opacity", fade);
                    }
                }
                batch.End();
            }
        }
        else if (!Ui.IsMinimal && modeChanged)
        {
            MotionUi.SlideSwap(side, targetIsQueue ? -14f : 14f);
        }
        if (side.RowDefinitions.Count == 0)
        {
            side.RowDefinitions.Add(new() { Height = GridLength.Auto });
            side.RowDefinitions.Add(new() { Height = new(1, GridUnitType.Star) });
            side.RowDefinitions.Add(new() { Height = GridLength.Auto });
        }
        var header = new Grid(); header.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) }); header.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        var heading = Ui.Heading(queueVisible ? "Cola de reproducción" : "Letras", 19); heading.Foreground = frameText; heading.VerticalAlignment = VerticalAlignment.Center; header.Children.Add(heading);
        var close = Ui.IconButton("close", queueVisible ? "Cerrar cola" : "Cerrar letras", () => { queueVisible = lyricsVisible = model.LyricsVisible = false; BuildSide(); });
        close.Foreground = panelMuted; Ui.Tint((FrameworkElement)close.Content, panelMuted);
        StateBrushes.Register(close, "ButtonBackgroundPointerOver", "ButtonBackgroundPressed")
            .Follow(queueHover, "ButtonBackgroundPointerOver")
            .Follow(queuePressed, "ButtonBackgroundPressed");
        Grid.SetColumn(close, 1); header.Children.Add(close); side.Children.Add(header);
        if (queueVisible)
        {
            sideLyricsKey = null;
            var queue = QueueView();
            Grid.SetRow(queue, 1); Grid.SetRowSpan(queue, 2); side.Children.Add(queue);
            Appearance.Apply(side);
            return;
        }
        string? nextLyricsKey = model.Lyrics?.Key ?? model.Current?.Key;
        if (!string.Equals(nextLyricsKey, sideLyricsKey, StringComparison.Ordinal))
        {
            sideLyricsKey = nextLyricsKey;
            following = true;
        }
        var lyricsPanel = new Grid { RowSpacing = 12 };
        lyricsPanel.RowDefinitions.Add(new() { Height = GridLength.Auto });
        lyricsPanel.RowDefinitions.Add(new() { Height = new(1, GridUnitType.Star) });
        var titleBlock = new StackPanel { Spacing = 2 };
        var songTitle = PlayerControls.SingleLine(model.Title, 13); songTitle.Foreground = frameText;
        titleBlock.Children.Add(songTitle);
        if (model.Lyrics is { Status: "synced" or "plain" } currentLyrics)
        {
            string modeLabel = currentLyrics.Status != "synced" ? "Letra sin sincronización"
                : currentLyrics.Lines.Any(line => line.Words is { Length: > 0 }) ? "Letra sincronizada por palabra"
                : "Letra sincronizada";
            var mode = Ui.Text(modeLabel, 11); mode.Foreground = panelMuted;
            titleBlock.Children.Add(mode);
        }
        lyricsPanel.Children.Add(titleBlock);
        verses = new StackPanel { Spacing = 14 };
        if (model.Lyrics is not { } lyrics)
        {
            var emptyLyrics = Ui.Text("Busca la letra o reintenta cuando tengas conexión.");
            emptyLyrics.Foreground = frameText;
            verses.Children.Add(emptyLyrics);
        }
        else if (lyrics.Status == "synced") for (int i = 0; i < lyrics.Lines.Length; i++)
        {
            var line = lyrics.Lines[i];
            string label = line.Text.Length > 0 ? line.Text : "···";
            var button = Ui.AsyncButton(label, model, async () => {
                following = true;
                await model.SeekAsync(line.Time);
                if (ReferenceEquals(model.Lyrics, lyrics) && following) HighlightLyrics(forceScroll: true);
            });
            button.Tag = i; button.Background = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x00)); button.BorderThickness = new(0);
            ClayVisuals.SetPill(button, 6); button.Padding = new(0, 9, 0, 9);
            button.HorizontalContentAlignment = HorizontalAlignment.Left; button.FontSize = 22;
            StateBrushes.Register(button, "ButtonBackgroundPointerOver", "ButtonBackgroundPressed")
                .Follow(queueHover, "ButtonBackgroundPointerOver")
                .Follow(queuePressed, "ButtonBackgroundPressed");
            var text = Ui.Text(label, 22, true); text.Foreground = panelMuted;
            button.Content = new LyricSlot(text, LyricsGlowColor, lightBackground: LightSideLyrics); verses.Children.Add(button);
        }
        else
        {
            var plain = Ui.Text(lyrics.Status == "instrumental" ? "Esta canción es instrumental." : lyrics.PlainText.Length > 0 ? lyrics.PlainText : "No encontramos letras para esta canción.", 19);
            plain.Foreground = frameText;
            verses.Children.Add(plain);
        }
        var scroll = new ScrollViewer { Content = verses, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
        lyricsScroll = scroll;
        PointerEventHandler stopFollowing = (_, _) => following = false;
        scroll.PointerWheelChanged += stopFollowing; scroll.PointerPressed += stopFollowing;
        Ui.OnRelease(scroll, () => { scroll.PointerWheelChanged -= stopFollowing; scroll.PointerPressed -= stopFollowing; });
        Grid.SetRow(scroll, 1); lyricsPanel.Children.Add(scroll);
        Grid.SetRow(lyricsPanel, 1); side.Children.Add(lyricsPanel);
        var footer = new StackPanel { Spacing = 8 };
        if (model.Lyrics is { Status: "synced" }) footer.Children.Add(StyleSidePanelButton(Ui.Button("Seguir reproducción", () => { following = true; HighlightLyrics(forceScroll: true); })));
        if (model.Lyrics == null || model.Lyrics.Status == "not_found" || model.LyricsLoadFailed) footer.Children.Add(StyleSidePanelButton(Ui.AsyncButton("Reintentar letras", model, () => model.LoadLyricsAsync(true))));
        if (model.Lyrics?.Attribution != null)
        {
            var attribution = Ui.Text(model.Lyrics.Attribution, 12); attribution.Foreground = panelMuted;
            footer.Children.Add(attribution);
        }
        Grid.SetRow(footer, 2); side.Children.Add(footer);
        HighlightLyrics();
    }
    private void HighlightLyrics(bool forceScroll = false)
    {
        if (verses == null || model.Lyrics is not { Status: "synced" } lyrics) { StopLyricsSweep(); return; }
        double? stamp = RenderPolicy.ActiveLyricsTime(lyrics.Lines, model.Position);
        if (stamp == activeLyrics)
        {
            if (!lyricsSweeping && activeLyricsWords != null) PaintLyricsWords(model.Position);
            if (forceScroll && following && activeLyricsIndex >= 0)
            {
                var target = verses.Children.OfType<Button>().FirstOrDefault(b => b.Tag is int rowIndex && rowIndex == activeLyricsIndex);
                if (target != null) ScrollSideLyricsTo(target, animate: WindowsIntegration.AnimationsEnabled);
            }
            return;
        }
        if (activeLyricsWords != null)
        {
            if (activeLyricsButton != null && activeLyricsLabel != null) activeLyricsButton.Content = activeLyricsLabel;
            Ui.ReleaseTree(activeLyricsWords.Panel);
            activeLyricsWords = null; activeLyricsButton = null; activeLyricsLabel = null;
        }
        activeLyrics = stamp;
        int index = stamp == null ? -1 : Array.FindIndex(lyrics.Lines, line => line.Time == stamp);
        activeLyricsIndex = index;
        activeLyricsLine = index >= 0 ? lyrics.Lines[index] : null;
        activeLyricsNext = index >= 0 && index + 1 < lyrics.Lines.Length ? lyrics.Lines[index + 1].Time : null;
        Button? scrollTarget = null;
        foreach (var button in verses.Children.OfType<Button>())
        {
            if (button.Tag is not int rowIndex || rowIndex < 0 || rowIndex >= lyrics.Lines.Length) continue;
            var rowLine = lyrics.Lines[rowIndex];
            bool current = stamp != null && rowLine.Time == stamp;
            if (button.Content is LyricSlot slot)
            {
                if (rowIndex == index && rowLine.Words is { Length: > 0 } words && rowLine.Text.Length > 0)
                {
                    slot.Glow.SetLevel(LyricGlowLevel.None, false);
                    activeLyricsButton = button; activeLyricsLabel = slot;
                    activeLyricsWords = new LyricWords(words, 22, 22 * 1.3, LyricsLitColor, panelMuted.Color, glowColor: LyricsGlowColor, lightBackground: LightSideLyrics, glowEnabled: PageEffects);
                    button.Content = activeLyricsWords.Panel;
                    PaintLyricsWords(model.Position);
                }
                else
                {
                    slot.Text.Foreground = current ? frameWhite : panelMuted;
                    slot.Glow.Configure(LyricsGlowColor, PageEffects);
                    slot.Glow.SetLevel(current && PageEffects ? LyricGlowLevel.Soft : LyricGlowLevel.None, PageEffects);
                }
            }
            if (rowIndex == index) scrollTarget = button;
        }
        if (following && scrollTarget != null)
            ScrollSideLyricsTo(scrollTarget, animate: WindowsIntegration.AnimationsEnabled);
        UpdateLyricsSweep();
    }
    private void ScrollSideLyricsTo(Button target, bool animate)
    {
        if (lyricsScroll == null || verses == null || released) return;
        if (lyricsScroll.ViewportHeight <= 0 || target.ActualHeight <= 0)
        {
            // Wait for the XAML layout pass instead of re-enqueuing at Normal priority,
            // which starves layout and spins the UI thread when measurements are still zero.
            if (sideLyricsLayoutUpdated == null)
            {
                var scroll = lyricsScroll;
                sideLyricsLayoutUpdated = (_, _) => {
                    if (released || !ReferenceEquals(lyricsScroll, scroll) || !following || verses == null || activeLyricsIndex < 0)
                    {
                        if (sideLyricsLayoutUpdated != null) { scroll.LayoutUpdated -= sideLyricsLayoutUpdated; sideLyricsLayoutUpdated = null; }
                        return;
                    }
                    var activeButton = verses.Children.OfType<Button>().FirstOrDefault(b => b.Tag is int rowIndex && rowIndex == activeLyricsIndex);
                    if (activeButton == null)
                    {
                        if (sideLyricsLayoutUpdated != null) { scroll.LayoutUpdated -= sideLyricsLayoutUpdated; sideLyricsLayoutUpdated = null; }
                        return;
                    }
                    if (scroll.ViewportHeight <= 0 || activeButton.ActualHeight <= 0) return;
                    if (sideLyricsLayoutUpdated != null) { scroll.LayoutUpdated -= sideLyricsLayoutUpdated; sideLyricsLayoutUpdated = null; }
                    ScrollSideLyricsTo(activeButton, animate: false);
                };
                scroll.LayoutUpdated += sideLyricsLayoutUpdated;
            }
            return;
        }
        double lineY = target.TransformToVisual(verses).TransformPoint(default).Y;
        double offset = Math.Clamp(lineY + target.ActualHeight / 2 - lyricsScroll.ViewportHeight * .5, 0, lyricsScroll.ScrollableHeight);
        if (Math.Abs(lyricsScroll.VerticalOffset - offset) > 1)
            lyricsScroll.ChangeView(null, offset, null, !animate);
    }
    private void PaintLyricsWords(double position)
    {
        if (activeLyricsWords == null) return;
        var state = RenderPolicy.ActiveLyricsWord(activeLyricsLine, activeLyricsNext, position);
        if (state is not { } value) return;
        var trail = RenderPolicy.ActiveLyricsWord(activeLyricsLine, activeLyricsNext, activeLyricsWords.GlowTrailPosition(value.Index, position));
        activeLyricsWords.Update(value.Index, value.Progress, PageEffects, PageEffects, trail);
    }
    private void UpdateLyricsSweep()
    {
        bool want = activeLyricsWords != null && lyricsVisible && !queueVisible && model.Playing && !released && model.MainWindowVisible && Visible && PageEffects;
        if (want && !lyricsSweeping) { lyricsSweeping = true; CompositionTarget.Rendering += OnLyricsRendering; }
        else if (!want) StopLyricsSweep();
        if (!want && activeLyricsWords != null) PaintLyricsWords(model.Position);
    }
    private void StopLyricsSweep() { if (!lyricsSweeping) return; lyricsSweeping = false; CompositionTarget.Rendering -= OnLyricsRendering; }
    private void OnLyricsRendering(object? sender, object args) => PaintLyricsWords(model.LivePosition);
    private async Task ImportAsync()
    {
        var files = new FileOpenPicker(); WinRT.Interop.InitializeWithWindow.Initialize(files, WindowsIntegration.Handle(this));
        foreach (string extension in new[] { ".mp3", ".aac", ".m4a", ".flac" }) files.FileTypeFilter.Add(extension);
        var selected = await files.PickMultipleFilesAsync(); if (selected.Count == 0) return;
        await ImportPathsAsync(selected.Select(file => file.Path));
    }
    private async Task ImportPathsAsync(IEnumerable<string> paths)
    {
        var selected = paths.ToArray(); long since = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        int count = (await model.Host.CallAsync<System.Text.Json.JsonElement>("importPaths", new { paths = selected })).GetProperty("count").GetInt32();
        await model.RefreshAsync();
        if (count == 0) { model.ShowAlert(AlertSeverity.Warning, I18n.T("alerts.importUnsupported")); return; }
        _ = AnnounceImportAsync(since, count);
    }
    /// <summary>One alert per import, once the backend has processed every file.</summary>
    private async Task AnnounceImportAsync(long since, int count)
    {
        try {
            while (!released) {
                await Task.Delay(1000);
                // The backend lists the latest 100 and processes them in order.
                var jobs = (await model.Api.GetAsync<ImportJob[]>("api/imports")).Where(job => job.CreatedAt >= since).ToArray();
                if (jobs.Any(job => job.State == "processing")) continue;
                var failed = jobs.Where(job => job.State == "failed").ToArray();
                if (failed.Length > 0) model.ShowAlert(AlertSeverity.Error, I18n.Tp("alerts.importFailed", failed.Length, ("name", failed[0].Filename)) + ". " + I18n.T(Alerts.ReasonKey(AlertReason.InvalidFile)));
                else if (!released) ShowNotice(I18n.Tp("alerts.success.imported", count));
                return;
            }
        } catch (Exception error) { SessionLog.Write("import.watch", "failed", error: error); }
    }
    private async Task ImportFolderAsync()
    {
        var picker = new FolderPicker(); picker.FileTypeFilter.Add("*"); WinRT.Interop.InitializeWithWindow.Initialize(picker, WindowsIntegration.Handle(this)); var folder = await picker.PickSingleFolderAsync();
        if (folder != null) await ImportPathsAsync([folder.Path]);
    }
    private async Task<string?> AskAsync(string title, string initial = "")
    {
        var input = new TextBox { Text = initial, MaxLength = 100 }; ClayVisuals.StyleInput(input); var dialog = new ContentDialog { XamlRoot = root.XamlRoot, RequestedTheme = ThemeStartup.ElementTheme, Title = title, Content = input, PrimaryButtonText = "Guardar", CloseButtonText = "Cancelar", DefaultButton = ContentDialogButton.Primary };
        ClayVisuals.StyleDialog(dialog);
        return await dialog.ShowAsync() == ContentDialogResult.Primary && input.Text.Trim().Length > 0 ? input.Text.Trim() : null;
    }
    private async Task CreatePlaylistAsync() { var name = await AskAsync("Nueva playlist"); if (name != null) await model.CreatePlaylistAsync(name); }
    private Task SettingsAsync() => model.NavigateLocalAsync("settings");
}
