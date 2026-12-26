using System.ComponentModel;
using Microsoft.UI.Composition;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Data;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;
using Openfy.Windows.Graphics;
using Openfy.Windows.Services;
using Openfy.Windows.ViewModels;

namespace Openfy.Windows.Views;

public sealed partial class PlayerWindow : Window
{
    private static readonly global::Windows.UI.Color Lit = global::Windows.UI.Color.FromArgb(255, 255, 255, 255), Dim = global::Windows.UI.Color.FromArgb(92, 255, 255, 255), BigPictureDim = global::Windows.UI.Color.FromArgb(154, 255, 255, 255);
    private readonly MainViewModel model;
    private readonly string kind;
    private ReactiveSurface? surface;
    private readonly Image artwork;
    private readonly Border artworkFrame;
    private readonly StackPanel lyricsPanel = new() { Spacing = 2 };
    private readonly ScrollViewer lyricsScroll;
    private readonly Button play, shuffle, repeat;
    private readonly PlayLoadingRing playRing;
    private readonly Grid transportGrid;
    private readonly Button? favorite, follow;
    private readonly Button? sleepButton;
    private readonly TextBlock? sleepRemaining;
    private readonly TextBlock source, title, artist;
    // Fullscreen: one grid whose rows and columns follow Immersive.Layout (cover, split or stacked).
    private readonly Grid? stage, lyricsHost;
    private readonly FrameworkElement? header, info, seekBlock, transportRow, footerRow;
    // Mini and widget: the current (and, in the widget, next) synchronized line.
    private readonly StackPanel? compactLyrics;
    private string layout = "";
    // Big Picture keeps the lyrics column only for synced lyrics (Immersive.BigPictureLyrics).
    // The first answer after opening is applied directly; later changes slide the song.
    private bool lyricsPane = true, layoutSlide, lyricsAnswered;
    private double layoutWidth, layoutHeight;
    private int lyricsPaneGeneration;
    private bool following = true;
    private bool lyricsNeedSnap;
    private double? active;
    private int activeIndex = -1;
    private LyricWords? activeWords;
    private Button? activeWordButton;
    private LyricSlot? activeWordFallback;
    private double lyricLineSize;
    private LyricsLine? activeLine;
    private double? activeNext;
    private bool sweeping;
    private readonly Action notifyClosed;
    private readonly Grid rootElement;
    private readonly ScrollViewer layer;
    private int windowVisibilityGeneration;
    private CompositionScopedBatch? windowVisibilityBatch;
    private global::Windows.Foundation.TypedEventHandler<object, CompositionBatchCompletedEventArgs>? windowVisibilityBatchCompleted;
    private bool released, destroying;
    // Closing only hides the window: skip lyric/artwork rebuilds while hidden and catch up in ShowView.
    private bool hidden, lyricsStale, artworkStale;
    private bool Full => kind == "fullscreen";
    private double TitleFontSize => Full ? 28 : kind == "mini" ? 13 : 21;
    private bool LyricsOn => Full || compactLyrics != null && model.Settings.CompactLyrics;
    public new bool Visible => WindowsIntegration.Visible(WindowsIntegration.Handle(this));
    public string Diagnostics => surface?.Diagnostics ?? "Preparando gráficos";
    public double TargetFps => surface?.Target ?? 0;
    public double ActualFps => surface?.ActualFps ?? 0;
    public string Layout => layout;
    private readonly AlertBar alertBar;
    private ClayVisuals.ShadowBinding? pebbleShadow;

    internal void VerifyDisabledClayPebble() => MainWindow.VerifyDisabledClayPebble(play, tinted: true, fixedDark: true);

    internal void UpdateLogoIcon()
    {
        AppWindow.SetIcon(ThemeStartup.Logo.IcoPath);
        ApplyPlayTheme();
        UpdateTitleFont();
    }

    internal void UpdateTitleFont() => Ui.ApplyHeadingFont(title, TitleFontSize);

    private void ApplyPlayTheme(Grid? transport = null)
    {
        if (Ui.IsClay)
        {
            ClayVisuals.StylePebble(play, tinted: true, fixedDark: true);
            if (pebbleShadow == null && (transport ?? transportGrid) is { } grid)
                pebbleShadow = ClayVisuals.AttachSiblingShadow(grid, play, (float)(play.Width / 2), isChrome: true,
                    tinted: true, blurRadius: 24f, offsetY: 10f, removeHostOnDispose: true, pebble: true, fixedDark: true);
        }
        else if (pebbleShadow != null)
        {
            pebbleShadow.Dispose();
            pebbleShadow = null;
            ClayVisuals.ClearPebble(play);
            play.Background = Ui.Brush(Fixed.Text);
            play.Foreground = Ui.Brush(Fixed.OnText);
            play.Resources["ButtonBackgroundPointerOver"] = Ui.Brush(Fixed.TextStrong);
            play.Resources["ButtonBackgroundPressed"] = Ui.Brush(Fixed.TextSoft);
            play.Resources["ButtonForegroundPointerOver"] = play.Resources["ButtonForegroundPressed"] = play.Foreground;
            play.Resources.Remove("ButtonBorderBrushPointerOver");
            play.Resources.Remove("ButtonBorderBrushPressed");
            play.ClearValue(Control.BorderBrushProperty);
            play.ClearValue(FrameworkElement.FocusVisualPrimaryBrushProperty);
            play.ClearValue(FrameworkElement.FocusVisualPrimaryThicknessProperty);
            play.ClearValue(FrameworkElement.FocusVisualSecondaryThicknessProperty);
            play.ClearValue(FrameworkElement.FocusVisualMarginProperty);
            Ui.Tint((FrameworkElement)play.Content, play.Foreground);
        }
    }

    public PlayerWindow(MainViewModel state, string role, WindowPlacement? placement, Action closed)
    {
        model = state; MotionUi.Attach(model); kind = role; notifyClosed = closed; Title = role == "fullscreen" ? "Openfy · Pantalla completa" : role == "mini" ? "Openfy · Mini" : "Openfy · Widget";
        bool full = role == "fullscreen", mini = role == "mini";
        AppWindow.SetIcon(ThemeStartup.Logo.IcoPath);
        var root = rootElement = new Grid { RequestedTheme = ElementTheme.Dark, Background = Ui.Brush("#101314") }; ThemeResources.Override(root.Resources, Fixed);
        var background = new SwapChainPanel(); root.Children.Add(background);
        var presenter = (OverlappedPresenter)AppWindow.Presenter; presenter.SetBorderAndTitleBar(false, false); presenter.IsAlwaysOnTop = mini;
        presenter.IsResizable = role != "widget" || !model.Settings.WidgetLocked;
        // Without the maximize style Windows does not Snap the mini or widget to half the screen during touch drags.
        if (!full) presenter.IsMaximizable = false;
        WindowsIntegration.SetShownInSwitchers(this, full);
        if (mini) WindowsIntegration.ResizeDefault(this, 460, 230); else if (role == "widget") WindowsIntegration.ResizeDefault(this, 360, 520); else WindowsIntegration.ResizeDefault(this, 1280, 800);
        WindowsIntegration.Restore(this, placement);

        var page = new Grid();
        var content = new StackPanel { Padding = new Thickness(18, 12, 18, 12), HorizontalAlignment = HorizontalAlignment.Stretch, VerticalAlignment = VerticalAlignment.Center };
        if (full) { stage = new Grid { HorizontalAlignment = HorizontalAlignment.Center }; page.Children.Add(stage); }
        else page.Children.Add(content);
        void Place(UIElement element) { if (stage != null) stage.Children.Add(element); else content.Children.Add(element); }

        // The mini keeps a shorter header so the sung line fits above the transport; Big Picture grows for the 46 px mode pill.
        var top = new Grid { MinHeight = full ? 44 : double.NaN, Height = full ? double.NaN : mini ? 36 : 44, Margin = new Thickness(0, 0, 0, full ? 20 : mini ? 4 : 10), ColumnSpacing = 10 };
        top.ColumnDefinitions.Add(new() { Width = GridLength.Auto }); top.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) }); top.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        var close = Ui.IconButton(full ? "down" : "close", "Cerrar reproductor", Close, 44, Fixed);
        source = PlayerControls.SingleLine(full ? "De tu biblioteca" : "openfy.", full ? 12 : 14, !full, Fixed); source.Foreground = Ui.Brush(full ? "#FFFFFFA0" : "#F4F4F5"); source.VerticalAlignment = VerticalAlignment.Center;
        if (full) top.Children.Add(close);
        else { Grid.SetColumnSpan(source, 2); top.Children.Add(source); Grid.SetColumn(close, 2); top.Children.Add(close); }
        header = top; Place(top);

        artwork = Ui.Image(full ? 328 : mini ? 53 : 190);
        var art = new Grid { Background = Ui.Gradient("#28483E", "#151B23") }; artHost = art;
        var disc = Ui.Icon("disc", mini ? 26 : full ? 90 : 62, Fixed); disc.Opacity = .45; art.Children.Add(disc); art.Children.Add(artwork);
        artworkFrame = new Border { CornerRadius = new CornerRadius(full ? 12 : mini ? 6 : 8), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Child = art };
        lyricsScroll = new ScrollViewer { Content = lyricsPanel, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Hidden };
        if (full)
        {
            Place(artworkFrame);
            // Fade lines in and out at the edges, as the web mask does.
            lyricsHost = new Grid();
            lyricsHost.Children.Add(lyricsScroll);
            follow = Ui.Button("Seguir reproducción", () => { following = true; UpdateLyricsFollowing(); FollowFullscreenLyrics(); }, palette: Fixed);
            follow.HorizontalAlignment = HorizontalAlignment.Center; follow.VerticalAlignment = VerticalAlignment.Bottom; follow.Margin = new Thickness(0, 0, 0, 12); follow.Visibility = Visibility.Collapsed; lyricsHost.Children.Add(follow);
            Place(lyricsHost);
        }
        else if (!mini) content.Children.Add(artworkFrame);

        var copy = new StackPanel { Spacing = full ? 7 : 5, VerticalAlignment = VerticalAlignment.Center };
        title = PlayerControls.SingleLine("", TitleFontSize, true, Fixed);
        UpdateTitleFont();
        Ui.Bind(title, TextBlock.TextProperty, model, nameof(model.Title)); copy.Children.Add(title);
        artist = PlayerControls.SingleLine("", full ? 15 : mini ? 11 : 13, palette: Fixed); artist.Foreground = Ui.Brush(full ? "#FFFFFF91" : "#A1A1AA"); Ui.Bind(artist, TextBlock.TextProperty, model, nameof(model.Artist)); copy.Children.Add(artist);
        if (!full)
        {
            // The sung line follows the title, with the next line under it in the widget.
            compactLyrics = new StackPanel { Spacing = 3, Visibility = Visibility.Collapsed, Margin = new Thickness(0, mini ? 2 : 6, 0, 0) };
            copy.Children.Add(compactLyrics);
        }
        var details = new Grid { Margin = new Thickness(0, full ? 26 : mini ? 0 : 20, 0, full ? 17 : mini ? 4 : 12), ColumnSpacing = 12 };
        details.ColumnDefinitions.Add(new() { Width = mini ? new GridLength(53) : new GridLength(1, GridUnitType.Star) }); details.ColumnDefinitions.Add(new() { Width = mini ? new GridLength(1, GridUnitType.Star) : GridLength.Auto });
        if (mini) { details.Children.Add(artworkFrame); Grid.SetColumn(copy, 1); details.Children.Add(copy); }
        else
        {
            details.Children.Add(copy);
            favorite = Ui.IconButton("heart", "Añadir a favoritas", () => { if (model.Current is { } current) _ = model.RunAsync(() => model.FavoriteAsync(current)); }, 44, Fixed); if (!full) favorite.VerticalAlignment = VerticalAlignment.Top; Grid.SetColumn(favorite, 1); details.Children.Add(favorite);
        }
        info = details; Place(details);

        var seek = PlayerControls.Seek(model, Fixed);
        var timing = new Grid(); timing.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) }); timing.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        var position = PlayerControls.Time(TextAlignment.Left, Fixed); position.FontSize = 10; position.Foreground = Ui.Brush("#FFFFFF86"); Ui.Bind(position, TextBlock.TextProperty, model, nameof(model.PositionText)); timing.Children.Add(position);
        var duration = PlayerControls.Time(TextAlignment.Right, Fixed); duration.FontSize = 10; duration.Foreground = position.Foreground; Ui.Bind(duration, TextBlock.TextProperty, model, nameof(model.DurationText)); Grid.SetColumn(duration, 1); timing.Children.Add(duration);
        var seeking = new StackPanel(); seeking.Children.Add(seek); if (!mini) seeking.Children.Add(timing);
        seekBlock = full ? Dock(seeking) : seeking; Place(seekBlock);

        var transport = transportGrid = new Grid { Margin = new Thickness(0, full ? 12 : 8, 0, full ? 17 : 0), ColumnSpacing = mini ? 2 : 8 };
        for (int i = 0; i < 5; i++) transport.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        shuffle = Ui.IconButton("shuffle", I18n.T("player.shuffleState", ("mode", I18n.T("player.shuffleOff"))), model.Shuffle, 44, Fixed);
        Ui.SetIcon(shuffle, "shuffle", 18);
        var previous = Ui.IconButton("previous", "Canción anterior", () => _ = model.RunAsync(() => model.AdvanceAsync(-1)), 44, Fixed);
        play = Ui.PlayButton(() => _ = model.RunAsync(model.ToggleAsync), full ? 68 : 44, palette: Fixed);
        var playHost = PlayLoadingRing.Wrap(play, out playRing);
        var next = Ui.IconButton("next", "Canción siguiente", () => _ = model.RunAsync(() => model.AdvanceAsync(1)), 44, Fixed);
        repeat = Ui.IconButton("repeat", "Repetición", model.CycleRepeat, 44, Fixed);
        FrameworkElement[] controls = [shuffle, previous, playHost, next, repeat];
        for (int i = 0; i < controls.Length; i++) { Grid.SetColumn(controls[i], i); controls[i].HorizontalAlignment = HorizontalAlignment.Center; transport.Children.Add(controls[i]); }
        if (Ui.IsClay) ApplyPlayTheme(transport);
        transportRow = full ? Dock(transport) : transport; Place(transportRow);

        if (full)
        {
            var footer = new Grid { ColumnSpacing = 8 }; footer.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) }); footer.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
            var device = Ui.Row(Ui.Icon("headphones", 16, Fixed), Ui.Muted("En este equipo", 11, Fixed)); device.VerticalAlignment = VerticalAlignment.Center; footer.Children.Add(device);
            var volume = PlayerControls.Volume(90, Fixed); Ui.Bind(volume, Slider.ValueProperty, model, nameof(model.Volume), BindingMode.TwoWay); AutomationProperties.SetName(volume, "Volumen");
            sleepButton = Ui.IconButton("clock", I18n.T("player.sleepTimer"), () => { }, 48, Fixed);
            sleepRemaining = Ui.Muted("", 11, Fixed);
            sleepRemaining.VerticalAlignment = VerticalAlignment.Center;
            sleepRemaining.TextWrapping = TextWrapping.Wrap;
            var sleepMenu = new MenuFlyout();
            sleepMenu.Opening += RefreshSleepMenu;
            sleepButton.Flyout = sleepMenu;
            UpdateSleepTimer();
            var volumeRow = Ui.Row(sleepRemaining, sleepButton, Ui.Icon("volume", 18, Fixed), volume);
            Grid.SetColumn(volumeRow, 1); footer.Children.Add(volumeRow);
            SizeChangedEventHandler resizeFooter = (_, e) => {
                device.Visibility = e.NewSize.Width < 430 ? Visibility.Collapsed : Visibility.Visible;
                sleepRemaining.MaxWidth = Math.Clamp(e.NewSize.Width - 204, 76, 120);
                volume.Width = e.NewSize.Width < 310 ? 62 : 90;
            };
            footer.SizeChanged += resizeFooter;
            Ui.OnRelease(footer, () => footer.SizeChanged -= resizeFooter);
            footerRow = Dock(footer); Place(footerRow);
        }
        if (role == "widget")
        {
            var locked = Ui.IconButton(model.Settings.WidgetLocked ? "lock" : "unlock", "Bloquear o mover widget", () => { model.Settings.WidgetLocked = !model.Settings.WidgetLocked; presenter.IsResizable = !model.Settings.WidgetLocked; UpdateCaptionRegion(); }, 44, Fixed);
            RoutedEventHandler updateLock = (_, _) => { Ui.SetIcon(locked, model.Settings.WidgetLocked ? "lock" : "unlock", 18); Ui.SetActive(locked, model.Settings.WidgetLocked, Fixed); }; locked.Click += updateLock; Ui.OnRelease(locked, () => locked.Click -= updateLock);
            Ui.SetActive(locked, model.Settings.WidgetLocked, Fixed); locked.HorizontalAlignment = HorizontalAlignment.Right; locked.Margin = new Thickness(0, 8, 0, 0); content.Children.Add(locked);
        }
        if (full) {
            void PauseLyricsFollow() {
                if (!following) return;
                following = false;
                UpdateLyricsFollowing();
            }
            bool IsLyricButtonPress(object? source) {
                for (var current = source as DependencyObject; current != null && !ReferenceEquals(current, lyricsPanel); current = VisualTreeHelper.GetParent(current))
                    if (current is Button) return true;
                return false;
            }
            PointerEventHandler wheel = (_, _) => PauseLyricsFollow();
            PointerEventHandler press = (_, args) => {
                if (args.Pointer.PointerDeviceType == Microsoft.UI.Input.PointerDeviceType.Mouse && IsLyricButtonPress(args.OriginalSource)) return;
                PauseLyricsFollow();
            };
            lyricsScroll.AddHandler(UIElement.PointerWheelChangedEvent, wheel, true);
            lyricsScroll.AddHandler(UIElement.PointerPressedEvent, press, true);
            Ui.OnRelease(lyricsScroll, () => {
                lyricsScroll.RemoveHandler(UIElement.PointerWheelChangedEvent, wheel);
                lyricsScroll.RemoveHandler(UIElement.PointerPressedEvent, press);
            });
        }
        var scroll = new ScrollViewer { Content = page, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
        layer = scroll; root.Children.Add(scroll);
        // Over the picture, clear of the header and the transport.
        alertBar = new AlertBar(model) { MaxWidth = 560, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Top, Margin = new(12, full ? 76 : 44, 12, 0) };
        Canvas.SetZIndex(alertBar, 20); root.Children.Add(alertBar); Content = root; Appearance.Attach(root);
        if (!full)
        {
            // Let Windows own the gesture from press through release, including touch and cross-monitor moves.
            captionInput = InputNonClientPointerSource.GetForWindowId(AppWindow.Id);
            captionHeader = top;
            captionClose = close;
            void OnLayout(object? sender, object args) => UpdateCaptionRegion();
            void OnScroll(object? sender, ScrollViewerViewChangedEventArgs args) => UpdateCaptionRegion();
            top.LayoutUpdated += OnLayout;
            scroll.ViewChanged += OnScroll;
            Ui.OnRelease(top, () => { top.LayoutUpdated -= OnLayout; scroll.ViewChanged -= OnScroll; });
        }
        root.AddHandler(UIElement.PointerPressedEvent, new PointerEventHandler((_, _) => model.Updates?.Interacted()), true);
        root.AddHandler(UIElement.KeyDownEvent, new KeyEventHandler((_, _) => model.Updates?.Interacted()), true);
        SizeChangedEventHandler resize = (_, _) => {
            page.MinHeight = root.ActualHeight;
            if (full) ApplyLayout(root.ActualWidth, root.ActualHeight);
            else if (!mini) { double side = Math.Clamp(Math.Min(root.ActualWidth - 56, root.ActualHeight * (model.Settings.CompactLyrics ? .3 : .36)), 110, 250); artwork.Width = artwork.Height = side; }
        };
        root.SizeChanged += resize; Ui.OnRelease(root, () => root.SizeChanged -= resize);
        KeyEventHandler keyboard = (_, args) => { if (args.Key == global::Windows.System.VirtualKey.Escape) { if (StudioEditing) sceneStudio?.Dismiss(); else Close(); } };
        root.KeyDown += keyboard; Ui.OnRelease(root, () => root.KeyDown -= keyboard);
        AttachShortcuts(root);
        surface = new(background, this, model);
        if (full) InitializeBigPicture(root);
        if (PictureMotion) root.Opacity = 0;
        RoutedEventHandler? firstReveal = null;
        firstReveal = (_, _) => { root.Loaded -= firstReveal; if (!released && !hidden) AnimateWindowReveal(); };
        root.Loaded += firstReveal;
        Action settingsChanged = () => {
            if (released) return;
            if (!Full && !mini) {
                double side = Math.Clamp(Math.Min(rootElement.ActualWidth - 56, rootElement.ActualHeight * (model.Settings.CompactLyrics ? .3 : .36)), 110, 250);
                artwork.Width = artwork.Height = side;
            }
            if (Full) { RefreshMotion(); UpdateLyricsEmphasis(snap: !PictureMotion); RefreshScenes(); }
            else if (model.Lyrics is { Status: "synced" } compactSynced) UpdateCompact(compactSynced);
            UpdateSweep();
            if (activeWords != null) { activeWords.SetColors(Lit, Full ? BigPictureDim : Dim, Lit, PictureMotion); PaintWords(model.Position); }
        };
        Action animationsChanged = () => DispatcherQueue.TryEnqueue(() => {
            if (released) return;
            if (Full) { RefreshMotion(); UpdateLyricsEmphasis(snap: !PictureMotion); }
            else if (model.Lyrics is { Status: "synced" } compactSynced) UpdateCompact(compactSynced);
            UpdateSweep();
            if (activeWords != null) { activeWords.SetColors(Lit, Full ? BigPictureDim : Dim, Lit, PictureMotion); PaintWords(model.Position); }
        });
        model.SettingsChanged += settingsChanged;
        WindowsIntegration.AnimationsEnabledChanged += animationsChanged;
        Ui.OnRelease(root, () => {
            root.Loaded -= firstReveal;
            CancelWindowVisibilityBatch();
            model.SettingsChanged -= settingsChanged;
            WindowsIntegration.AnimationsEnabledChanged -= animationsChanged;
        });
        model.ArtworkChanged += ArtworkChanged; model.LyricsChanged += BuildLyrics; model.PropertyChanged += PositionChanged; model.ContentChanged += UpdatePlayback;
        if (full) { model.VideoChanged += SyncVideoStage; SyncVideoStage(); }
        ArtworkChanged(); UpdatePlayback(); BuildLyrics();
        if (full) { model.LyricsVisible = true; _ = model.RunAsync(() => model.LoadLyricsAsync()); }
        AppWindow.Changed += SavePlacement; AppWindow.Closing += OnClosing; Closed += OnClosed;
        if (full) AppWindow.SetPresenter(AppWindowPresenterKind.FullScreen);
    }

    private InputNonClientPointerSource? captionInput;
    private FrameworkElement? captionHeader, captionClose;
    private global::Windows.Graphics.RectInt32? captionRegion;

    private void UpdateCaptionRegion()
    {
        if (captionInput == null || captionHeader?.XamlRoot is not { } xaml || captionClose == null) return;
        var region = new global::Windows.Graphics.RectInt32();
        if (kind != "widget" || !model.Settings.WidgetLocked)
        {
            var start = captionHeader.TransformToVisual(null).TransformPoint(default);
            var end = captionClose.TransformToVisual(null).TransformPoint(default);
            double scale = xaml.RasterizationScale;
            int left = (int)Math.Round(start.X * scale);
            int right = (int)Math.Round(end.X * scale);
            int top = (int)Math.Round(Math.Max(0, start.Y) * scale);
            int bottom = (int)Math.Round(Math.Min(xaml.Size.Height, start.Y + captionHeader.ActualHeight) * scale);
            if (right > left && bottom > top) region = new(left, top, right - left, bottom - top);
        }
        if (captionRegion is { } previous && previous.Equals(region)) return;
        if (region.Width > 0) captionInput.SetRegionRects(NonClientRegionKind.Caption, [region]);
        else captionInput.ClearRegionRects(NonClientRegionKind.Caption);
        captionRegion = region;
    }

    /// <summary>
    /// Places the fullscreen pieces (Openfy.Core.Immersive, web twin in main.css). With synced lyrics, split puts a
    /// large cover with title and artist on the left, a shortened lyrics column on the right and every control in a
    /// dock along the bottom; stacked puts a compact header over the lyrics. Without them (plain, instrumental, not
    /// found or failed) cover keeps the split rows and dock with the song alone in the centre. Returns whether the
    /// layout changed (the lyrics were then rebuilt).
    /// </summary>
    private bool ApplyLayout(double width, double height)
    {
        if (stage == null || header == null || info == null || seekBlock == null || transportRow == null || footerRow == null || lyricsHost == null) return false;
        layoutWidth = width; layoutHeight = height;
        if (sceneStudio != null) sceneStudio.Root.Height = Math.Max(1, height);
        // «Escenas» with synced lyrics keeps the docked cover rows, with the kinetic stack in place of the song.
        bool scenesLyrics = ScenesLyrics;
        string next = Immersive.Layout(width, height, lyricsPane && !scenesLyrics);
        bool changed = next != layout; layout = next;
        bool slide = layoutSlide && PictureMotion;
        FrameworkElement artPlace = pictureArtworkSlot ?? (FrameworkElement)artworkFrame, infoPlace = pictureInfoSlot ?? info, lyricsPlace = pictureLyricsSlot ?? (FrameworkElement)lyricsHost;
        stage.RowDefinitions.Clear(); stage.ColumnDefinitions.Clear();
        void At(FrameworkElement element, int row, int column = 0, int rowSpan = 1, int columnSpan = 1) { Grid.SetRow(element, row); Grid.SetColumn(element, column); Grid.SetRowSpan(element, rowSpan); Grid.SetColumnSpan(element, columnSpan); }
        GridLength Auto = GridLength.Auto, Star = new(1, GridUnitType.Star);
        bool split = layout == Immersive.Split, cover = layout == Immersive.Cover, large = split || cover;
        surface?.SetLyricsScrim(split ? Ambient.LyricsScrim : 0, !slide);
        title.FontSize = large ? 32 : 18; artist.FontSize = large ? 16 : 13;
        artworkFrame.CornerRadius = new CornerRadius(large ? 12 : 6);
        header.Margin = new Thickness(0, 0, 0, large ? 8 : 14);
        lyricsPlace.Visibility = cover ? Visibility.Collapsed : Visibility.Visible;
        double padding = 18, available = Math.Max(0, height - padding - 20);
        stage.Height = available; stage.VerticalAlignment = VerticalAlignment.Top; stage.Margin = new Thickness(0, padding, 0, 20);
        if (split)
        {
            double left = Math.Clamp(width * .3, 320, 520), gap = Math.Clamp(width * .06, 48, 128);
            stage.Width = Math.Min(1520, width - 96);
            stage.ColumnDefinitions.Add(new() { Width = new GridLength(left) }); stage.ColumnDefinitions.Add(new() { Width = new GridLength(gap) }); stage.ColumnDefinitions.Add(new() { Width = Star });
            foreach (var row in new[] { Auto, Star, Auto, Auto, Star, Auto, Auto }) stage.RowDefinitions.Add(new() { Height = row });
            double side = Math.Min(left, height * .52); artwork.Width = artwork.Height = artworkFrame.Width = artworkFrame.Height = side;
            artPlace.Width = artPlace.Height = side;
            infoPlace.Width = side; infoPlace.Height = 68; infoPlace.HorizontalAlignment = HorizontalAlignment.Center; infoPlace.Margin = new Thickness(0, 22, 0, 0);
            At(header, 0, 0, 1, 3); At(artPlace, 2); At(infoPlace, 3); At(lyricsPlace, 1, 2, 4);
            lyricsPlace.Height = height * .56; lyricsPlace.VerticalAlignment = VerticalAlignment.Center; lyricsPlace.Margin = new Thickness(0);
            seekBlock.Margin = new Thickness(0, 20, 0, 0); At(seekBlock, 5, 0, 1, 3);
            // The dock: transport centred over the row that holds the device label and the volume.
            At(footerRow, 6, 0, 1, 3); At(transportRow, 6, 0, 1, 3);
            transportRow.Width = Math.Min(440, stage.Width); transportRow.HorizontalAlignment = HorizontalAlignment.Center; transportRow.Margin = new Thickness(0, 2, 0, 8);
            footerRow.VerticalAlignment = VerticalAlignment.Center;
        }
        else if (cover)
        {
            // Wide: the split rows and dock in one column, so the song slides between its column and the centre while
            // the dock stays put. Narrow (web: the plain cover column): the transport gets its own row above the footer.
            bool wide = Immersive.Layout(width, height, true) == Immersive.Split;
            double left = Math.Clamp(width * .3, 320, 520);
            stage.Width = wide ? Math.Min(1520, width - 96) : Math.Min(620, Math.Max(260, width - 40));
            stage.ColumnDefinitions.Add(new() { Width = Star });
            foreach (var row in new[] { Auto, Star, Auto, Auto, Star, Auto, Auto, Auto }) stage.RowDefinitions.Add(new() { Height = row });
            double side = wide ? Math.Min(left, height * .52) : Math.Min(Math.Min(420, stage.Width), height * .41); artwork.Width = artwork.Height = artworkFrame.Width = artworkFrame.Height = side;
            artPlace.Width = artPlace.Height = side;
            infoPlace.Width = side; infoPlace.Height = 68; infoPlace.HorizontalAlignment = HorizontalAlignment.Center; infoPlace.Margin = new Thickness(0, 22, 0, 0);
            At(header, 0); At(artPlace, 2); At(infoPlace, 3); At(lyricsPlace, 1);
            seekBlock.Margin = new Thickness(0, 20, 0, 0); At(seekBlock, 5);
            if (wide) {
                At(footerRow, 6); At(transportRow, 6);
                transportRow.Width = Math.Min(440, stage.Width); transportRow.HorizontalAlignment = HorizontalAlignment.Center; transportRow.Margin = new Thickness(0, 2, 0, 8);
                footerRow.VerticalAlignment = VerticalAlignment.Center;
            } else {
                At(transportRow, 6); At(footerRow, 7);
                transportRow.Width = double.NaN; transportRow.HorizontalAlignment = HorizontalAlignment.Stretch; transportRow.Margin = new Thickness(0, 12, 0, 17);
            }
        }
        else
        {
            stage.Width = Math.Min(620, Math.Max(260, width - 40));
            stage.ColumnDefinitions.Add(new() { Width = new GridLength(56) }); stage.ColumnDefinitions.Add(new() { Width = new GridLength(14) }); stage.ColumnDefinitions.Add(new() { Width = Star });
            foreach (var row in new[] { Auto, Auto, Star, Auto, Auto, Auto }) stage.RowDefinitions.Add(new() { Height = row });
            artwork.Width = artwork.Height = artworkFrame.Width = artworkFrame.Height = 56;
            artPlace.Width = artPlace.Height = 56;
            infoPlace.Width = double.NaN; infoPlace.Height = 44; infoPlace.HorizontalAlignment = HorizontalAlignment.Stretch; infoPlace.Margin = new Thickness(0, 0, 0, 40);
            At(header, 0, 0, 1, 3); At(artPlace, 1); At(infoPlace, 1, 2); At(lyricsPlace, 2, 0, 1, 3); At(seekBlock, 3, 0, 1, 3); At(transportRow, 4, 0, 1, 3); At(footerRow, 5, 0, 1, 3);
            lyricsPlace.Height = double.NaN; lyricsPlace.VerticalAlignment = VerticalAlignment.Stretch; lyricsPlace.Margin = new Thickness(0, 12, 0, 4);
            seekBlock.Margin = new Thickness(0);
            transportRow.Width = double.NaN; transportRow.HorizontalAlignment = HorizontalAlignment.Stretch; transportRow.Margin = new Thickness(0, 12, 0, 17);
        }
        // Leave room for the countdown beside the centred transport on smaller screens.
        if (Grid.GetRow(footerRow) == Grid.GetRow(transportRow) && stage.Width < 1080)
        {
            if (stage.RowDefinitions.Count == 7) stage.RowDefinitions.Add(new() { Height = Auto });
            Grid.SetRow(footerRow, 7);
        }
        // «Escenas» with synced lyrics (Puerta 2): the cover gives way and the song stays as a compact line (title, artist,
        // favourite) just above the seek bar, left-aligned under the stack; the presentation layer follows the moved slot
        // and keeps the idle mini timeline under it.
        bool sharedHud = StudioVisible && scenesLyrics;
        if (pictureArtView != null) pictureArtView.Visibility = scenesLyrics || StudioEditing ? Visibility.Collapsed : Visibility.Visible;
        if (pictureInfoView != null) pictureInfoView.Visibility = sharedHud || StudioEditing ? Visibility.Collapsed : Visibility.Visible;
        if (pictureMiniView != null) pictureMiniView.Visibility = sharedHud || StudioEditing ? Visibility.Collapsed : Visibility.Visible;
        if (songModeHost != null) songModeHost.HorizontalAlignment = sharedHud ? HorizontalAlignment.Left : HorizontalAlignment.Center;
        if (scenesLyrics && cover)
        {
            At(infoPlace, 4); infoPlace.HorizontalAlignment = HorizontalAlignment.Left; infoPlace.VerticalAlignment = VerticalAlignment.Bottom;
            infoPlace.Width = Math.Min(460, stage.Width * .46); infoPlace.Height = 56; infoPlace.Margin = new Thickness(0, 0, 0, 6);
            title.FontSize = 17; artist.FontSize = 13;
        }
        else infoPlace.VerticalAlignment = VerticalAlignment.Stretch;
        if (changed) { ShowLyricsPane(!cover, slide); if (!cover) BuildLyrics(); RefreshMotion(); }
        else
        {
            layoutSlide = false;
            // The first fullscreen resize can stay in split after rows were built at the initial width.
            if (split && model.Lyrics is { Status: "synced" } && lyricLineSize != LineSize) BuildLyrics();
        }
        if (scenesLyrics && !sharedHud) LayoutScenesStack();
        QueuePresentation();
        return changed;
    }

    /// <summary>Re-evaluates the Big Picture lyrics column; a change slides the song (true when the layout was rebuilt).</summary>
    private bool UpdateLyricsPane()
    {
        if (!Full || HoldingBigPicture || promoting || layoutWidth <= 0) return false;
        bool next = Immersive.BigPictureLyrics(model.Lyrics?.Status, model.LyricsPending, lyricsPane), slide = lyricsAnswered;
        if (!model.LyricsPending) lyricsAnswered = true;
        if (next == lyricsPane) return false;
        lyricsPane = next; layoutSlide = slide;
        return ApplyLayout(layoutWidth, layoutHeight);
    }

    /// <summary>The lyrics column fades aside while the song slides; on the way back it appears once the song has arrived.</summary>
    private async void ShowLyricsPane(bool show, bool motion)
    {
        if (pictureLyricsView is not { } view) return;
        int own = ++lyricsPaneGeneration;
        if (show) {
            view.Visibility = Visibility.Visible;
            if (motion) {
                view.OpacityTransition = null;
                view.Opacity = 0;
                await Task.Delay(Immersive.LayoutMilliseconds - 250);
                if (own != lyricsPaneGeneration || released) return;
                Ui.SetOpacity(view, 1, 250);
            } else {
                Ui.SetOpacity(view, 1);
            }
        } else {
            if (motion && view.Visibility == Visibility.Visible && view.Opacity > 0) {
                Ui.SetOpacity(view, 0, 250);
                await Task.Delay(250);
                if (own != lyricsPaneGeneration || released) return;
            } else {
                Ui.SetOpacity(view, 0);
            }
            view.Visibility = Visibility.Collapsed;
            if (layout == Immersive.Cover) ClearLyricsPanel();
        }
    }

    private void UpdateLyricsFollowing()
    {
        if (follow == null) return;
        MotionUi.SetVisible(follow, !following, durationMs: PictureMotion ? 180 : 0, slideY: 16f, scaleFrom: 0.94f, requireRich: true);
        UpdateLyricsEmphasis();
    }

    private void UpdatePlayback()
    {
        bool enabled = model.Current != null; play.IsEnabled = shuffle.IsEnabled = repeat.IsEnabled = enabled;
        bool activeIcon = model.Playing || model.Buffering;
        Ui.SetIcon(play, activeIcon ? "pause" : "play", Full ? 28 : 20); AutomationProperties.SetName(play, model.PlayLabel); ToolTipService.SetToolTip(play, model.PlayLabel);
        double playSize = Full ? 68 : 44;
        playRing.Update(
            model.Buffering && enabled,
            playSize,
            playSize / 2,
            global::Windows.UI.Color.FromArgb(255, 255, 255, 255),
            ringOutset: Full ? 4.5 : 3.5,
            stroke: Full ? 2.8 : 2.2);
        string shuffleIcon = model.ShuffleMode == "smart" ? "shuffleSmart" : "shuffle";
        if (!string.Equals(shuffle.Tag as string, shuffleIcon, StringComparison.Ordinal))
            Ui.SetIcon(shuffle, shuffleIcon, 18);
        Ui.SetActive(shuffle, model.ShuffleEnabled, Fixed);
        string shuffleModeText = model.ShuffleMode switch
        {
            "smart" => I18n.T("player.shuffleSmart"),
            "shuffle" => I18n.T("player.shuffleOn"),
            _ => I18n.T("player.shuffleOff"),
        };
        string shuffleLabel = I18n.T("player.shuffleState", ("mode", shuffleModeText));
        AutomationProperties.SetName(shuffle, shuffleLabel); ToolTipService.SetToolTip(shuffle, shuffleLabel);
        string repeatIcon = model.RepeatMode == "one" ? "repeatOne" : "repeat";
        if (!string.Equals(repeat.Tag as string, repeatIcon, StringComparison.Ordinal))
            Ui.SetIcon(repeat, repeatIcon, 18);
        Ui.SetActive(repeat, model.RepeatMode != "off", Fixed);
        string repeatLabel = "Repetición: " + (model.RepeatMode == "off" ? "desactivada" : model.RepeatMode == "all" ? "toda la cola" : "una canción"); AutomationProperties.SetName(repeat, repeatLabel); ToolTipService.SetToolTip(repeat, repeatLabel);
        if (Full) source.Text = model.Current?.Entry.Source == "youtube" ? "YouTube Music" : "De tu biblioteca";
        if (favorite != null) { bool local = model.Current?.Entry.Source == "local"; favorite.Visibility = local ? Visibility.Visible : Visibility.Collapsed; Ui.SetActive(favorite, local && model.Library.Tracks.Any(track => track.Id == model.Current?.Entry.TrackId && track.Favorite), Fixed); }
        UpdateSweep(); SyncMotionPlayback();
    }

    private void SavePlacement(AppWindow sender, AppWindowChangedEventArgs args)
    {
        if (Full) return;
        model.Settings.Windows[kind] = WindowsIntegration.Placement(this);
        if (args.DidPositionChange || args.DidSizeChange) model.Updates?.Interacted();
    }
    private void CancelWindowVisibilityBatch()
    {
        if (windowVisibilityBatch == null) return;
        if (windowVisibilityBatchCompleted != null) windowVisibilityBatch.Completed -= windowVisibilityBatchCompleted;
        windowVisibilityBatchCompleted = null;
        windowVisibilityBatch.Dispose();
        windowVisibilityBatch = null;
    }

    private void AnimateWindowReveal()
    {
        CancelWindowVisibilityBatch();
        int own = ++windowVisibilityGeneration;
        var visual = ElementCompositionPreview.GetElementVisual(rootElement);
        if (!PictureMotion || released) {
            visual.StopAnimation("Opacity");
            rootElement.Opacity = 1;
            return;
        }
        var compositor = visual.Compositor;
        var anim = compositor.CreateScalarKeyFrameAnimation();
        anim.InsertKeyFrame(1f, 1f, compositor.CreateCubicBezierEasingFunction(new(0f, 0f), new(0.2f, 1f)));
        anim.Duration = TimeSpan.FromMilliseconds(200);
        var batch = windowVisibilityBatch = compositor.CreateScopedBatch(CompositionBatchTypes.Animation);
        windowVisibilityBatchCompleted = (_, _) => {
            CancelWindowVisibilityBatch();
            if (released || own != windowVisibilityGeneration) return;
            visual.StopAnimation("Opacity");
            rootElement.Opacity = 1;
        };
        batch.Completed += windowVisibilityBatchCompleted;
        visual.StartAnimation("Opacity", anim);
        batch.End();
    }

    private void OnClosed(object sender, WindowEventArgs args) { ReleaseResources(); Closed -= OnClosed; }
    private void OnClosing(AppWindow sender, AppWindowClosingEventArgs args) { if (!destroying) { args.Cancel = true; Close(); } }
    public new void Close()
    {
        StopBigPicture(); PauseMotion(); StopSweep(); hidden = true; StopScenesRendering(); ReleaseStudio(); if (Full) ReleaseVideo();
        CancelWindowVisibilityBatch();
        int own = ++windowVisibilityGeneration;
        var visual = ElementCompositionPreview.GetElementVisual(rootElement);
        if (!PictureMotion || released) {
            visual.StopAnimation("Opacity");
            rootElement.Opacity = 0;
            AppWindow.Hide(); surface?.Suspend(); notifyClosed();
            return;
        }
        var compositor = visual.Compositor;
        var anim = compositor.CreateScalarKeyFrameAnimation();
        anim.InsertKeyFrame(1f, 0f, compositor.CreateCubicBezierEasingFunction(new(0.4f, 0f), new(1f, 1f)));
        anim.Duration = TimeSpan.FromMilliseconds(180);
        var batch = windowVisibilityBatch = compositor.CreateScopedBatch(CompositionBatchTypes.Animation);
        windowVisibilityBatchCompleted = (_, _) => {
            CancelWindowVisibilityBatch();
            if (released || own != windowVisibilityGeneration) return;
            visual.StopAnimation("Opacity");
            rootElement.Opacity = 0;
            AppWindow.Hide(); surface?.Suspend(); notifyClosed();
        };
        batch.Completed += windowVisibilityBatchCompleted;
        visual.StartAnimation("Opacity", anim);
        batch.End();
    }
    public void ShowView(WindowPlacement? placement = null)
    {
        bool wasVisible = AppWindow.IsVisible;
        CancelWindowVisibilityBatch();
        windowVisibilityGeneration++;
        var visual = ElementCompositionPreview.GetElementVisual(rootElement);
        visual.StopAnimation("Opacity");
        if (!wasVisible && PictureMotion) rootElement.Opacity = 0;
        if (Full && placement != null) { AppWindow.SetPresenter(AppWindowPresenterKind.Overlapped); WindowsIntegration.Restore(this, placement); AppWindow.SetPresenter(AppWindowPresenterKind.FullScreen); }
        AppWindow.Show(); Activate();
        if (hidden) {
            hidden = false; surface?.Resume();
            if (artworkStale) { artworkStale = false; ArtworkChanged(); }
            if (lyricsStale) { lyricsStale = false; BuildLyrics(); }
            else { active = null; PositionChanged(null, new(nameof(model.Position))); }
        } if (Full) { lyricsAnswered = false; model.LyricsVisible = true; if (model.NeedsLyricsRefresh) _ = model.RunAsync(() => model.LoadLyricsAsync()); }
        UpdateCompactVisibility(); UpdateSweep(); if (Full) { ResetBigPicture(); UpdateLyricsPane(); RefreshScenes(); model.RefreshCurrentVideoResolution(); videoStageApplied = null; SyncVideoStage(); }
        AnimateWindowReveal();
    }
    internal void SeekLyricsForCheck() { active = null; PositionChanged(null, new(nameof(model.Position))); }
    /// <summary>Opt-in QA capture: the Direct3D background (CaptureFrame) with the XAML layer composited on top.</summary>
    internal async Task<object> CaptureAsync(string path)
    {
        await Task.Delay(700); layer.UpdateLayout();
        var bitmap = new Microsoft.UI.Xaml.Media.Imaging.RenderTargetBitmap(); await bitmap.RenderAsync(pictureCapture ?? (FrameworkElement)layer);
        byte[] ui = System.Runtime.InteropServices.WindowsRuntime.WindowsRuntimeBufferExtensions.ToArray(await bitmap.GetPixelsAsync());
        int width = bitmap.PixelWidth, height = bitmap.PixelHeight;
        byte[]? frame = null; int fw = 0, fh = 0;
        if (surface != null) frame = surface.CaptureFrame(out fw, out fh);
        var output = new byte[width * height * 4];
        for (int y = 0; y < height; y++)
            for (int x = 0; x < width; x++)
            {
                int o = (y * width + x) * 4, f = frame == null ? -1 : ((y * fh / height) * fw + x * fw / width) * 4;
                int alpha = ui[o + 3];
                for (int c = 0; c < 3; c++)
                {
                    int background = f < 0 ? (c == 0 ? 0x14 : c == 1 ? 0x13 : 0x10) : frame![f + c];
                    output[o + c] = (byte)Math.Min(255, ui[o + c] + background * (255 - alpha) / 255);
                }
                output[o + 3] = 255;
            }
        var folder = await global::Windows.Storage.StorageFolder.GetFolderFromPathAsync(Path.GetDirectoryName(path)!);
        var file = await folder.CreateFileAsync(Path.GetFileName(path), global::Windows.Storage.CreationCollisionOption.ReplaceExisting);
        using (var stream = await file.OpenAsync(global::Windows.Storage.FileAccessMode.ReadWrite))
        {
            var encoder = await global::Windows.Graphics.Imaging.BitmapEncoder.CreateAsync(global::Windows.Graphics.Imaging.BitmapEncoder.PngEncoderId, stream);
            encoder.SetPixelData(global::Windows.Graphics.Imaging.BitmapPixelFormat.Bgra8, global::Windows.Graphics.Imaging.BitmapAlphaMode.Ignore, (uint)width, (uint)height, 96, 96, output); await encoder.FlushAsync();
        }
        return new { kind, layout, width, height, background = frame != null, words = activeWords != null };
    }
    public void Destroy() { destroying = true; ReleaseResources(); base.Close(); }
    private void ReleaseResources()
    {
        if (released) return; released = true; alertBar.Detach();
        StopSweep(); ReleaseMotion(); ReleaseStudio(); if (Full) { model.VideoChanged -= SyncVideoStage; DisposeVideo(); }
        AppWindow.Changed -= SavePlacement; AppWindow.Closing -= OnClosing;
        if (sleepButton?.Flyout is MenuFlyout sleepMenu)
        {
            sleepMenu.Opening -= RefreshSleepMenu;
            sleepMenu.Items.Clear();
            sleepButton.Flyout = null;
        }
        surface?.Dispose(); surface = null; model.ArtworkChanged -= ArtworkChanged; model.LyricsChanged -= BuildLyrics; model.PropertyChanged -= PositionChanged; model.ContentChanged -= UpdatePlayback;
        if (Content is DependencyObject root) Ui.ReleaseTree(root); Content = null;
    }
    private bool? videoStageApplied;
    /// <summary>
    /// In video mode the stage replaces the Big Picture layouts: the Direct3D background, Scenes, motion art and the
    /// layout's own chrome stop, and they come back with the chosen layout when the mode returns to «Canción».
    /// </summary>
    private void SyncVideoStage()
    {
        if (!Full || released) return;
        bool on = VideoStageOn || videoCheckActive;
        FocusState? pendingVideoFocus = null;
        if (videoStageApplied != on) {
            if (on) pendingVideoFocus = GetSongModeFocusState();
            videoStageApplied = on;
            var shown = on ? Visibility.Collapsed : Visibility.Visible;
            layer.Visibility = shown;
            if (picturePresentation != null) picturePresentation.Visibility = shown;
            if (pictureOverlay != null) pictureOverlay.Visibility = shown;
            if (on) { StopBigPicture(); StopScenesRendering(); ReleaseStudio(); RefreshMotion(); surface?.Suspend(); }
            else if (!hidden) { surface?.Resume(); ResetBigPicture(); UpdateLyricsPane(); RefreshScenes(); RefreshMotion(); }
        }
        UpdateSongModeSwitch();
        // VideoChanged also fires on every seek (LoadCurrentAsync -> OnCurrentEntryChanged). In song mode with the
        // stage already collapsed, the off branch of UpdateVideoStage only repeats its teardown on the UI thread.
        if (!on && videoStage?.Visibility == Visibility.Collapsed) return;
        UpdateVideoStage();
        RestoreFocusToVideoStage(pendingVideoFocus);
    }
    private void ArtworkChanged() { if (hidden) { artworkStale = true; return; } if (!HoldingBigPicture) Ui.Cover(artwork, model.Cover); }

    private double LineSize => layout == Immersive.Split ? Math.Clamp(layoutWidth * .026, 28, 42) : 24;

    private void ClearLyricsPanel()
    {
        StopSweep();
        if (activeWords != null)
        {
            if (activeWordButton != null && activeWordFallback != null) activeWordButton.Content = activeWordFallback;
            Ui.ReleaseTree(activeWords.Panel);
        }
        activeWordButton = null; activeWordFallback = null;
        // A row's emphasis transition still running when it is removed would restart on its completion and crash
        // WinUI (dcompi null dereference): drop the transitions before releasing the rows.
        foreach (var row in lyricsPanel.Children.OfType<Button>()) if (row.Content is UIElement content) content.OpacityTransition = null;
        foreach (var child in lyricsPanel.Children) Ui.ReleaseTree(child);
        lyricsPanel.Children.Clear(); following = true; active = null; activeIndex = -1; activeWords = null; activeLine = null; UpdateLyricsFollowing();
    }

    private Button LyricLineButton(string label, Func<Task> action)
    {
        var transparent = Ui.Brush("#FFFFFF00");
        var button = new Button
        {
            Padding = new Thickness(0, 10, 6, 10),
            Background = transparent,
            BorderThickness = new Thickness(0),
            CornerRadius = new CornerRadius(4),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Left
        };
        foreach (string state in new[] { "PointerOver", "Pressed" })
        {
            button.Resources["ButtonBackground" + state] = transparent;
            button.Resources["ButtonBorderBrush" + state] = transparent;
        }
        AutomationProperties.SetName(button, label);
        RoutedEventHandler handler = (_, _) => _ = model.RunAsync(action);
        button.Click += handler;
        Ui.OnRelease(button, () => button.Click -= handler);
        return button;
    }

    private void BuildLyrics()
    {
        if (hidden) { lyricsStale = true; return; }
        if (HoldingLyrics || UpdateLyricsPane()) return;
        if (Full && layout == Immersive.Cover) return;
        if (Full) {
            lyricsNeedSnap = true;
            // Cancel the previous song's in-flight scroll before replacing its rows.
            lyricsScroll.ChangeView(null, 0, null, true);
        }
        ClearLyricsPanel();
        if (compactLyrics != null) { compactLyrics.Children.Clear(); UpdateCompactVisibility(); }
        if (!Full) { PositionChanged(null, new(nameof(model.Position))); return; }
        if (model.Lyrics is not { } lyrics) { lyricsPanel.Children.Add(Ui.Muted("La letra no está disponible. Puedes reintentar desde la ventana principal.", palette: Fixed)); return; }
        if (lyrics.Status != "synced")
        {
            var text = Ui.Text(lyrics.Status == "instrumental" ? "Esta canción es instrumental." : lyrics.PlainText.Length > 0 ? lyrics.PlainText : "No encontramos letras para esta canción.", 20, palette: Fixed); text.LineHeight = 34; text.TextWrapping = TextWrapping.Wrap; lyricsPanel.Children.Add(text);
        }
        else
        {
            double size = LineSize;
            lyricLineSize = size;
            for (int i = 0; i < lyrics.Lines.Length; i++)
            {
                var line = lyrics.Lines[i];
                string label = line.Text.Length > 0 ? line.Text : "···";
                var button = LyricLineButton(label, async () => {
                    if (!following) {
                        following = true;
                        UpdateLyricsFollowing();
                    }
                    await model.SeekAsync(line.Time);
                    if (ReferenceEquals(model.Lyrics, lyrics) && following) FollowFullscreenLyrics();
                });
                var text = Ui.Text(label, size, true, Fixed); text.LineHeight = size * 1.3; text.TextWrapping = TextWrapping.Wrap;
                button.Content = new LyricSlot(text, Lit, enhanced: true); button.Tag = i;
                lyricsPanel.Children.Add(button);
            }
        }
        if (lyrics.Attribution != null) { var attribution = Ui.Muted(lyrics.Attribution, 11, Fixed); attribution.Margin = new Thickness(0, 18, 6, 0); lyricsPanel.Children.Add(attribution); }
        UpdateLyricsEmphasis(snap: true);
        PositionChanged(null, new(nameof(model.Position)));
        if (lyricsNeedSnap) FollowFullscreenLyrics(snap: true);
    }

    private void RefreshSleepMenu(object? sender, object args)
    {
        if (sender is MenuFlyout menu) SleepTimerMenu.Populate(menu.Items, model);
    }

    private void UpdateSleepTimer()
    {
        if (sleepButton == null || sleepRemaining == null) return;
        bool active = model.SleepTimer is not SleepTimerState.Off;
        sleepRemaining.Text = model.SleepTimerRemainingText;
        sleepRemaining.Visibility = active ? Visibility.Visible : Visibility.Collapsed;
        string label = SleepTimerMenu.Label(model);
        AutomationProperties.SetName(sleepButton, label);
        ToolTipService.SetToolTip(sleepButton, label);
        Ui.SetActive(sleepButton, active, Fixed);
    }

    private void PositionChanged(object? sender, PropertyChangedEventArgs args)
    {
        if (args.PropertyName == nameof(model.SleepTimerRemainingText)) UpdateSleepTimer();
        if (args.PropertyName is nameof(model.Playing) or nameof(model.Buffering) or nameof(model.PlayLabel) or nameof(model.Current) or nameof(model.ShuffleMode) or nameof(model.ShuffleEnabled) or nameof(model.RepeatMode)) UpdatePlayback();
        if (HoldingLyrics) { StopSweep(); return; }
        if (hidden) return;
        if (args.PropertyName != nameof(model.Position) || model.Lyrics is not { Status: "synced" } lyrics || !LyricsOn) return;
        double? time = RenderPolicy.ActiveLyricsTime(lyrics.Lines, model.Position);
        if (time == active)
        {
            if (!sweeping && activeWords != null) PaintWords(model.Position);
            return;
        }
        active = time;
        int index = time == null ? -1 : Array.FindIndex(lyrics.Lines, line => line.Time == time);
        bool jump = Math.Abs(index - activeIndex) > 2;
        activeIndex = index; activeLine = index >= 0 ? lyrics.Lines[index] : null;
        activeNext = index >= 0 && index + 1 < lyrics.Lines.Length ? lyrics.Lines[index + 1].Time : null;
        bool snap = lyricsNeedSnap || jump;
        if (activeWords != null)
        {
            if (Full && activeWordButton != null && activeWordFallback != null)
            {
                activeWordFallback.OpacityTransition = null;
                activeWordFallback.Opacity = activeWords.Panel.Opacity;
                activeWordButton.Content = activeWordFallback;
            }
            Ui.ReleaseTree(activeWords.Panel);
        }
        activeWords = null; activeWordButton = null; activeWordFallback = null;
        if (Full)
        {
            if (index >= 0 && index < lyricsPanel.Children.Count && lyricsPanel.Children[index] is Button row
                && row.Content is LyricSlot fallback && activeLine is { Words.Length: > 0 } wordLine && wordLine.Text.Length > 0)
            {
                double size = lyricLineSize > 0 ? lyricLineSize : LineSize;
                fallback.Glow.SetLevel(LyricGlowLevel.None, false);
                activeWordButton = row;
                activeWordFallback = fallback;
                activeWords = new LyricWords(wordLine.Words, size, size * 1.3, Lit, BigPictureDim, enhanced: true, glowColor: Lit, glowEnabled: PictureMotion);
                if (!snap && PictureMotion) activeWords.Panel.Opacity = fallback.Opacity;
                row.Content = activeWords.Panel;
                PaintWords(model.Position);
            }
            UpdateLyricsEmphasis(snap);
            FollowFullscreenLyrics(snap: jump);
        }
        else UpdateCompact(lyrics);
        UpdateSweep();
    }

    private static readonly double[] UpcomingLyricsOpacity = [1, .52, .33, .21, .11, .06];

    private void UpdateLyricsEmphasis(bool snap = false)
    {
        bool animate = !snap && PictureMotion;
        foreach (var button in lyricsPanel.Children.OfType<Button>())
        {
            if (button.Tag is not int index || button.Content is not FrameworkElement content) continue;
            int distance = index - activeIndex;
            double opacity = distance == 0 ? 1 : !following ? .72 : distance < 0 ? .08 : UpcomingLyricsOpacity[Math.Min(distance, UpcomingLyricsOpacity.Length - 1)];
            if (content.Opacity != opacity)
            {
                Ui.SetOpacity(content, opacity, animate ? 220 : 0);
            }
            if (button.Content is LyricSlot slot)
            {
                slot.Glow.Configure(Lit, PictureMotion);
                slot.Glow.SetLevel(distance == 0 && PictureMotion ? LyricGlowLevel.Soft : LyricGlowLevel.None, animate);
            }
            MotionUi.SetLyricEmphasis(button, distance == 0 && MotionUi.RichMotion && PictureMotion, animate);
        }
    }

    private void UpdateCompactVisibility()
    {
        if (compactLyrics == null) return;
        bool show = model.Settings.CompactLyrics && model.Lyrics is { Status: "synced" } && compactLyrics.Children.Count > 0;
        compactLyrics.Visibility = show ? Visibility.Visible : Visibility.Collapsed;
    }

    /// <summary>Mini: the sung line. Widget: the sung line and the next one.</summary>
    private void UpdateCompact(LyricsResult lyrics)
    {
        if (compactLyrics == null) return;
        foreach (var existing in compactLyrics.Children) Ui.ReleaseTree(existing);
        compactLyrics.Children.Clear();
        bool mini = kind == "mini";
        if (activeLine is { } line && line.Text.Length > 0)
        {
            double size = mini ? 12 : 16;
            FrameworkElement current;
            if (line.Words is { Length: > 0 } words) { activeWords = new LyricWords(words, size, size * 1.3, Lit, Dim, glowColor: Lit, glowEnabled: PictureMotion, compact: true); current = activeWords.Panel; PaintWords(model.Position); }
            else
            {
                var text = Ui.Text(line.Text, size, true, Fixed); text.LineHeight = size * 1.3; text.TextWrapping = TextWrapping.Wrap;
                var slot = new LyricSlot(text, Lit, compact: true);
                slot.Glow.Configure(Lit, PictureMotion);
                slot.Glow.SetLevel(PictureMotion ? LyricGlowLevel.Soft : LyricGlowLevel.None, false);
                current = slot;
            }
            // Keep the compact windows to one (mini) or two (widget) lines of the sung verse.
            compactLyrics.Children.Add(new Border { Child = current, MaxHeight = size * 1.3 * (mini ? 1 : 2) + 1 });
            if (!mini && activeIndex + 1 < lyrics.Lines.Length && lyrics.Lines[activeIndex + 1].Text is { Length: > 0 } upcoming)
            {
                var upcomingText = PlayerControls.SingleLine(upcoming, 13, palette: Fixed); upcomingText.Opacity = .55; compactLyrics.Children.Add(upcomingText);
            }
        }
        UpdateCompactVisibility();
        if (compactLyrics.Children.Count > 0 && PictureMotion && compactLyrics.IsLoaded)
            MotionUi.SlideVerticalSwap(compactLyrics, offsetY: 10f, durationMs: 180);
    }

    private void PaintWords(double position)
    {
        if (activeWords == null) return;
        var state = RenderPolicy.ActiveLyricsWord(activeLine, activeNext, position);
        if (state is not { } value) return;
        var trail = RenderPolicy.ActiveLyricsWord(activeLine, activeNext, activeWords.GlowTrailPosition(value.Index, position));
        activeWords.Update(value.Index, value.Progress, PictureMotion, PictureMotion, trail);
    }

    // Per-frame word fill, only while a timed line is sung in a visible window.
    private void UpdateSweep()
    {
        bool want = activeWords != null && model.Playing && LyricsOn && PictureMotion && !released && AppWindow.IsVisible;
        if (want && !sweeping) { sweeping = true; CompositionTarget.Rendering += OnRendering; }
        else if (!want) StopSweep();
        if (!want && activeWords != null) PaintWords(model.Position);
    }
    private void StopSweep() { if (!sweeping) return; sweeping = false; CompositionTarget.Rendering -= OnRendering; }
    private void OnRendering(object? sender, object args) => PaintWords(model.LivePosition);
}
