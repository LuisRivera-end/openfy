using Microsoft.UI.Xaml.Automation.Peers;
using global::Windows.ApplicationModel.DataTransfer;
using VirtualKey = global::Windows.System.VirtualKey;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;
using Openfy.Windows.Services;
using Openfy.Windows.ViewModels;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    private readonly StackPanel catalogTail = new() { Spacing = 18 };
    private readonly StackPanel trackSection = new();
    private readonly TextBlock trackNumberHeading = Ui.Muted("#", 11);
    private readonly Grid trackTableHeading = new() { Height = 42, Padding = new(12, 0, 12, 0), ColumnSpacing = 12, BorderBrush = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x0D)), BorderThickness = new(0, 0, 0, 1) };
    private readonly ScrollViewer trackScroll;
    private readonly Grid trackLayout = new();
    private readonly StackPanel artistPopularHeading = new();
    private readonly StackPanel artistLatestRelease = new() { Visibility = Visibility.Collapsed };
    private readonly StackPanel shellNotices = new() { Padding = new(36, 0, 36, 0) };

    private readonly ScrollViewer pageScroll;
    private readonly Border sidePanel;
    private readonly Dictionary<string, Button> navButtons = [];

    private readonly ProgressBar loading = new() { IsIndeterminate = true, Height = 2, Visibility = Visibility.Collapsed };
    private string previousPage = "";
    private Button clearSearchButton = null!;
    private FrameworkElement? topbarSearchIcon;
    private Border? sidebarShell;
    private Border? clayTopbar;
    private ClayVisuals.ShadowBinding? topbarShadow;

    private void UpdateClayTopbarChrome(bool tinted)
    {
        if (!Ui.IsClay || clayTopbar == null) return;
        bool artistPage = ArtistSurfacePage;
        topbarShadow?.SetTinted(tinted);
        topbarShadow?.SetDebossed(artistPage);
        if (artistPage)
        {
            clayTopbar.Margin = new(0);
            clayTopbar.Background = null;
            clayTopbar.BorderBrush = null;
            clayTopbar.BorderThickness = new(0);
        }
        else
        {
            clayTopbar.Margin = new(12, 12, 12, 6);
            clayTopbar.CornerRadius = new(ClayVisuals.ContainerRadius);
            clayTopbar.Background = ClayVisuals.MoldedFill(ClayVisuals.TopbarFill(tinted), tinted);
            clayTopbar.BorderBrush = ClayVisuals.HighlightBorder(tinted);
            clayTopbar.BorderThickness = new(1);
        }
    }
    private readonly Grid flightOverlay = new() { IsHitTestVisible = false };
    private MotionSelectionPill? navSelectionPill;
    private readonly HashSet<Button> navPrimaryButtons = [];
    private float pendingNavNudge;
    private long pendingNavNudgeTime;
    private bool wasTopbarBackVisible;

    private float ConsumeNavNudge()
    {
        float nudge = Environment.TickCount64 - pendingNavNudgeTime <= 700 ? pendingNavNudge : 0f;
        pendingNavNudge = 0f;
        return nudge;
    }

    private readonly StackPanel updateNotice = new() { Spacing = 8, Visibility = Visibility.Collapsed, Margin = new(0,0,0,12) };
    public void AttachUpdates(DesktopUpdates updates)
    {
        var status = Ui.Text(updates.Status, 14, true);
        updateNotice.Children.Add(status);
        updateNotice.Children.Add(Ui.Row(Ui.Button("Actualizar y reiniciar", async () => await updates.ApplyAsync(true)), Ui.Button("Posponer", async () => await updates.PostponeAsync())));
        AutomationProperties.SetLiveSetting(status, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);
        Action changed = () => { status.Text = updates.Status; updateNotice.Visibility = updates.Available == null ? Visibility.Collapsed : Visibility.Visible; };
        PointerEventHandler interactedPointer = (_, _) => updates.Interacted();
        KeyEventHandler interactedKey = (_, _) => updates.Interacted();
        updates.Changed += changed;
        changed();
        root.AddHandler(UIElement.PointerPressedEvent, interactedPointer, true);
        root.AddHandler(UIElement.KeyDownEvent, interactedKey, true);
        updates.Editing = () => root.XamlRoot != null && VisualTreeHelper.GetOpenPopupsForXamlRoot(root.XamlRoot).Count > 0;
        Subscribe(() => { }, () => {
            updates.Changed -= changed;
            updates.Editing = static () => false;
            root.RemoveHandler(UIElement.PointerPressedEvent, interactedPointer);
            root.RemoveHandler(UIElement.KeyDownEvent, interactedKey);
        });
    }
    public MainWindow(Window host, Microsoft.UI.Windowing.AppWindow appWindow, MainViewModel state, Action<string> player, bool swap = false)
    {
        Host = host;
        AppWindow = appWindow;
        model = state; MotionUi.Attach(model); TrackArtwork.Service = model.Artwork; openPlayer = player; Title = "Openfy";
        if (!swap) AppWindow.SetIcon(ThemeStartup.Logo.IcoPath);
        AppWindow.TitleBar.BackgroundColor = Ui.Brush(Ui.P.Bg).Color;
        AppWindow.TitleBar.ForegroundColor = Ui.Brush(Ui.P.TextMuted).Color;
        AppWindow.TitleBar.ButtonBackgroundColor = Ui.Brush(Ui.P.Bg).Color;
        AppWindow.TitleBar.ButtonForegroundColor = Ui.Brush(Ui.P.TextMuted).Color;
        AppWindow.TitleBar.ButtonHoverBackgroundColor = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x10)).Color;
        AppWindow.TitleBar.ButtonHoverForegroundColor = Ui.Brush(Ui.P.Text).Color;
        AppWindow.TitleBar.ButtonPressedBackgroundColor = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x1A)).Color;
        AppWindow.TitleBar.ButtonPressedForegroundColor = Ui.Brush(Ui.P.Text).Color;
        AppWindow.TitleBar.InactiveBackgroundColor = Ui.Brush(Ui.P.Bg).Color;
        AppWindow.TitleBar.InactiveForegroundColor = Ui.Brush(Ui.P.TextMuted).Color;
        AppWindow.TitleBar.ButtonInactiveBackgroundColor = Ui.Brush(Ui.P.Bg).Color;
        AppWindow.TitleBar.ButtonInactiveForegroundColor = Ui.Brush(Ui.P.TextMuted).Color;
        if (Ui.IsMinimal) SystemBackdrop = null;
        else if (!swap || SystemBackdrop == null) SystemBackdrop = new MicaBackdrop();
        if (!swap) WindowsIntegration.ResizeDefault(this, 1320, 880);
        root = new Grid { RequestedTheme = ThemeStartup.ElementTheme, Background = frameBackground };
        if (Ui.IsMinimal) root.UseLayoutRounding = true;
        ThemeResources.Scope(root.Resources, ThemePalette.Current);
        var compositor = ElementCompositionPreview.GetElementVisual(root).Compositor;
        sidebarArtistGlass = new(compositor, 48, .56f) { TintColor = NeutralSidebarGlass, FallbackColor = NeutralSidebarGlass };
        topbarScrollGlass = new(compositor, 28, .72f) { TintColor = ArtistThemes.Color("#1C1E21"), FallbackColor = ArtistThemes.Color("#1C1E21") };
        playerGlass = new(compositor, 30, .64f) { TintColor = NeutralPlayerGlass, FallbackColor = NeutralPlayerGlass };
        sidePanelGlass = new(compositor, 40, .58f) { TintColor = NeutralPlayerGlass, FallbackColor = NeutralPlayerGlass };
        if (Ui.Themed && !Ui.IsMinimal && !Ui.IsClay) root.Children.Add(atmosphere = Atmosphere());
        var body = new Grid();
        body.ColumnDefinitions.Add(new() { Width = new(244) }); body.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        if (Ui.IsMinimal)
        {
            root.RowDefinitions.Add(new() { Height = new(1, GridUnitType.Star) });
            root.RowDefinitions.Add(new() { Height = GridLength.Auto });
            body.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        }
        root.Children.Add(body);
        var navShell = Navigation();
        body.Children.Add(navShell);
        ClayVisuals.ShadowBinding? sidebarShadow = null;
        if (Ui.IsClay)
        {
            Canvas.SetZIndex(navShell, 3);
            sidebarShadow = ClayVisuals.AttachSiblingShadow(body, navShell, cornerRadius: (float)ClayVisuals.Tokens.Radii.Shell, isChrome: true, tinted: false, blurRadius: 24f, offsetY: 10f, shadowZIndex: 2);
        }
        var main = new Grid(); main.RowDefinitions.Add(new() { Height = new(82) }); main.RowDefinitions.Add(new() { Height = new(1, GridUnitType.Star) });
        Grid.SetColumn(main, 1); body.Children.Add(main);
        var topbar = new Grid { Padding = new(36, 0, 36, 0), ColumnSpacing = 16 };
        topbar.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) }); topbar.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        topbarScrollBackdrop = new Border { IsHitTestVisible = false, Opacity = 0, Background = PlaybackGlassEnabled ? topbarScrollGlass : topbarScrollFill, BorderBrush = Ui.Brush("#FFFFFF16"), BorderThickness = new(0, 0, 0, 1) };
        if (Ui.IsMinimal)
        {
            topbar.Background = frameBackground;
            topbar.BorderBrush = frameEdge;
            MinimalVisuals.Hairline(topbar, px => topbar.BorderThickness = new(0, 0, 0, px));
        }
        else main.Children.Add(topbarScrollBackdrop);
        var shortcut = new Grid { Width = 275, HorizontalAlignment = HorizontalAlignment.Left };
        search.PlaceholderText = "¿Qué quieres escuchar?"; search.MaxLength = 200; search.Height = 44; search.Padding = new(34, 0, 38, 0); search.VerticalContentAlignment = VerticalAlignment.Center; search.CornerRadius = new(Ui.IsClay ? ClayVisuals.Tokens.Radii.Art : 12); search.Background = Ui.Brush(Ui.IsClay ? ClayVisuals.Tokens.Well : Ui.P.Raised); search.FontSize = 14;
        AutomationProperties.SetName(search, "Buscar canciones, artistas o álbumes"); shortcut.Children.Add(search);
        var searchIcon = topbarSearchIcon = Ui.Icon("search", 18); searchIcon.HorizontalAlignment = HorizontalAlignment.Left; searchIcon.VerticalAlignment = VerticalAlignment.Center; searchIcon.Margin = new(12,0,0,0); shortcut.Children.Add(searchIcon);
        var clearSearch = clearSearchButton = Ui.IconButton("close", "Limpiar búsqueda", () => { search.Text = ""; search.Focus(FocusState.Programmatic); }); clearSearch.HorizontalAlignment = HorizontalAlignment.Right; clearSearch.Visibility = Visibility.Collapsed; shortcut.Children.Add(clearSearch);
        TextChangedEventHandler clearChanged = (_, _) => MotionUi.SetVisible(clearSearch, search.Text.Length > 0, durationMs: search.Text.Length > 0 ? 140 : 65, scaleFrom: 0.85f);
        RoutedEventHandler searchLoaded = (_, _) => { if (search.Text.Length > 0) MotionUi.SetVisible(clearSearch, true, durationMs: 0); };
        search.TextChanged += clearChanged;
        search.Loaded += searchLoaded;
        detach.Add(() => { search.TextChanged -= clearChanged; search.Loaded -= searchLoaded; });
        topbarShortcut = shortcut;
        topbarBack = Ui.IconButton("back", I18n.T("common.back"), () => { pendingNavNudge = -20f; pendingNavNudgeTime = Environment.TickCount64; ReturnToSearch(); }, 44);
        topbarBack.CornerRadius = new(22);
        topbarBack.Visibility = Visibility.Collapsed;
        AutomationProperties.SetName(topbarBack, I18n.T("common.backTo", ("label", I18n.T("nav.search"))));
        ToolTipService.SetToolTip(topbarBack, I18n.T("common.back"));
        topbarArtistPlay = Ui.PlayButton(() => { if (model.Songs.Count > 0) _ = model.RunAsync(() => model.PlayAsync(model.Songs[0], model.Songs.ToArray(), model.PageContext)); }, 32);
        if (Ui.IsMinimal) MinimalVisuals.Play(topbarArtistPlay, MinimalVisuals.Dark);
        else if (Ui.IsClay) ClayVisuals.StyleTintedPlayDisc(topbarArtistPlay, 15);
        else
        {
            topbarArtistPlay.Background = Ui.Brush("#FFFFFF");
            topbarArtistPlay.Foreground = topbarArtistPlayInk;
            topbarArtistPlay.Resources["ButtonBackgroundPointerOver"] = Ui.Brush("#F4F4F5");
            topbarArtistPlay.Resources["ButtonForegroundPointerOver"] = topbarArtistPlayInk;
            topbarArtistPlay.Resources["ButtonBackgroundPressed"] = Ui.Brush("#E4E4E7");
            topbarArtistPlay.Resources["ButtonForegroundPressed"] = topbarArtistPlayInk;
            Ui.SetIcon(topbarArtistPlay, "play", 15);
            ArtistFocus(topbarArtistPlay);
        }
        topbarArtistName = Ui.Text("", 15, true);
        topbarArtistName.Foreground = Ui.IsMinimal || Ui.IsClay ? frameText : Ui.Brush("#FFFFFF");
        topbarArtistName.TextWrapping = TextWrapping.NoWrap;
        topbarArtistName.TextTrimming = TextTrimming.CharacterEllipsis;
        topbarArtistName.MaxWidth = 220;
        topbarArtistMini = Ui.Row(topbarArtistPlay, topbarArtistName);
        topbarArtistMini.Spacing = 10;
        topbarArtistMini.Visibility = Visibility.Collapsed;
        var searchGroup = Ui.Row(ClayVisuals.WrapControl(topbarBack, tinted: true), topbarArtistMini, shortcut);
        searchGroup.Spacing = 10;
        searchGroup.VerticalAlignment = VerticalAlignment.Center;
        searchGroup.HorizontalAlignment = HorizontalAlignment.Left;
        topbar.Children.Add(searchGroup);
        var import = Ui.AsyncButton(I18n.T("home.importMusic"), model, ShowImportAsync); import.Content = Ui.Row(Ui.Icon("plus", 18), Ui.Text(I18n.T("home.importMusic"), 11, true)); import.MinHeight = 38; import.Height = 38; import.Padding = new(14, 0, 14, 0);
        var avatar = Ui.Button(I18n.T("nav.settings"), () => _ = model.RunAsync(SettingsAsync), I18n.T("nav.openSettings")); avatar.Width = avatar.Height = avatar.MinWidth = avatar.MinHeight = 36; avatar.Padding = new(0); avatar.Background = Ui.Brush(Ui.P.AvatarFill); avatar.Foreground = Ui.Brush(Ui.P.AvatarInk); Ui.SetIcon(avatar, "settings", 18); ToolTipService.SetToolTip(avatar, I18n.T("nav.settings"));
        StyleTopBar(search, import, avatar, topbarBack);
        Ui.Tint(searchIcon, frameWhite);
        Ui.Tint((FrameworkElement)clearSearch.Content, frameWhite);
        Ui.Tint((FrameworkElement)topbarBack.Content, frameWhite);
        Ui.Tint((FrameworkElement)avatar.Content, frameWhite);
        if (import.Content is StackPanel importCopy)
        {
            Ui.Tint(importCopy, frameWhite);
            foreach (var label in importCopy.Children.OfType<TextBlock>()) label.Foreground = frameWhite;
        }
        var actions = Ui.Row(ClayVisuals.WrapControl(import), ClayVisuals.WrapControl(avatar)); actions.Spacing = 17; actions.VerticalAlignment = VerticalAlignment.Center; Grid.SetColumn(actions, 1); topbar.Children.Add(actions); main.Children.Add(topbar);
        if (Ui.IsClay)
        {
            main.Children.Remove(topbar);
            Canvas.SetZIndex(topbarScrollBackdrop, 2);
            clayTopbar = new Border
            {
                Child = topbar, Margin = new(12, 12, 12, 6), CornerRadius = new(ClayVisuals.ContainerRadius),
                Background = ClayVisuals.MoldedFill(ClayVisuals.TopbarFill(false)),
                BorderBrush = ClayVisuals.HighlightBorder(), BorderThickness = new(1)
            };
            Canvas.SetZIndex(clayTopbar, 4);
            main.Children.Add(clayTopbar);
            topbarShadow = ClayVisuals.AttachSiblingShadow(main, clayTopbar, (float)ClayVisuals.ContainerRadius,
                isChrome: true, blurRadius: 24f, offsetY: 10f, shadowZIndex: 3);
        }
        var page = new StackPanel { Padding = new(36, Ui.IsClay ? 100 : 18, 36, Ui.IsMinimal ? 32 : ActivePlayerInset), Spacing = 0 };
        shellNotices.Children.Add(updateNotice);
        var error = Ui.Text("", 13); error.Foreground = Ui.Brush(Ui.P.Danger); Ui.Bind(error, TextBlock.TextProperty, model, nameof(model.Error)); error.Margin = new(0, 0, 0, 12); error.Visibility = Visibility.Collapsed; AutomationProperties.SetLiveSetting(error, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite); shellNotices.Children.Add(error);
        var retryPlayback = Ui.Button(I18n.T("common.retry"), () => _ = model.RunAsync(model.ToggleAsync)); retryPlayback.Margin = new(0, 0, 0, 12); retryPlayback.HorizontalAlignment = HorizontalAlignment.Left; retryPlayback.Visibility = Visibility.Collapsed; shellNotices.Children.Add(retryPlayback);
        main.RowDefinitions.Insert(1, new() { Height = GridLength.Auto }); Grid.SetRow(shellNotices, 1); Canvas.SetZIndex(shellNotices, 5); main.Children.Add(shellNotices);
        SizeChangedEventHandler noticesSized = (_, _) => LayoutPageInsets();
        shellNotices.SizeChanged += noticesSized;
        detach.Add(() => shellNotices.SizeChanged -= noticesSized);
        page.Children.Add(loading); page.Children.Add(catalog);
        var tableHeading = trackTableHeading;
        if (Ui.IsMinimal) MinimalVisuals.Hairline(tableHeading, px => tableHeading.BorderThickness = new(0, 0, 0, px));
        foreach (var width in new[] { new GridLength(28), new GridLength(2, GridUnitType.Star), new GridLength(64), new GridLength(1, GridUnitType.Star), new GridLength(1, GridUnitType.Star), new GridLength(90), new GridLength(38), new GridLength(100), new GridLength(64), new GridLength(36) }) tableHeading.ColumnDefinitions.Add(new() { Width = width });
        trackNumberHeading.VerticalAlignment = VerticalAlignment.Center; tableHeading.Children.Add(trackNumberHeading);
        int column = 1;
        foreach (var (key, label) in new[] { ("title", "Título"), ("duration", "Duración"), ("artist", "Artista"), ("album", "Álbum"), ("genre", "Género"), ("favorite", "☆"), ("plays", "Reproducciones"), ("minutes", "Minutos") })
        {
            bool rightAligned = column is 2 or 7 or 8;
            var button = new Button
            {
                Content = label,
                FontSize = 11,
                FontFamily = Ui.FontForSize(11),
                FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
                Padding = new(8, 5, 8, 5),
                Margin = rightAligned ? new(0, 0, -8, 0) : new(-8, 0, 0, 0),
                MinWidth = 0,
                MinHeight = 26,
                CornerRadius = new(Ui.IsMinimal ? MinimalVisuals.ControlRadius : 6),
                Background = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x00)),
                BorderThickness = new(0),
                HorizontalAlignment = rightAligned ? HorizontalAlignment.Right : HorizontalAlignment.Left,
                VerticalAlignment = VerticalAlignment.Center,
                HorizontalContentAlignment = rightAligned ? HorizontalAlignment.Right : HorizontalAlignment.Left,
                VerticalContentAlignment = VerticalAlignment.Center,
            };
            RoutedEventHandler sortClick = (_, _) => { if (model.Page == "most-played") { if (key is "plays" or "minutes") _ = model.RunAsync(() => model.SortRankingAsync(key)); } else model.SortLibrary(key); };
            button.Click += sortClick;
            Ui.OnRelease(button, () => button.Click -= sortClick);
            if (!Ui.IsMinimal) MotionUi.AttachTactile(button, TactileKind.Button);
            StateBrushes.Register(button, TrackHeadingStateKeys);
            AutomationProperties.SetName(button, "Ordenar por " + label); Grid.SetColumn(button, column++); tableHeading.Children.Add(button);
        }
        trackSection.MinWidth = 1040; trackSection.Children.Add(tableHeading);
        tracks = CreateTrackList(model.Songs);
        trackTables[model.Songs] = (tracks, ++trackTableClock);
        trackSection.Children.Add(tracks);
        // A horizontal ScrollViewer measures its content with infinite width, which lets every row size its star columns
        // to its own text (long albums pushed the other columns aside and never trimmed). A finite width keeps all rows
        // and the heading on the same columns; below the minimum the table still scrolls horizontally.
        trackScroll = new ScrollViewer { Content = trackSection, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled };
        SizeChangedEventHandler trackScrollSized = (_, args) => trackSection.Width = Math.Max(trackSection.MinWidth, args.NewSize.Width);
        trackScroll.SizeChanged += trackScrollSized;
        detach.Add(() => trackScroll.SizeChanged -= trackScrollSized);
        var trackContent = new StackPanel();
        trackContent.Children.Add(artistPopularHeading);
        trackContent.Children.Add(trackScroll);
        trackLayout.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        trackLayout.ColumnDefinitions.Add(new() { Width = new(0) });
        trackLayout.RowDefinitions.Add(new() { Height = GridLength.Auto });
        trackLayout.RowDefinitions.Add(new() { Height = GridLength.Auto });
        trackLayout.Children.Add(trackContent);
        trackLayout.Children.Add(artistLatestRelease);
        page.Children.Add(trackLayout); page.Children.Add(catalogTail);
        pageScroll = new ScrollViewer { Content = page, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        if (!Ui.IsMinimal) KeepAbovePlayer(page, pageScroll);
        if (Ui.IsClay) { Grid.SetRow(pageScroll, 0); Grid.SetRowSpan(pageScroll, 3); Canvas.SetZIndex(pageScroll, 0); }
        else Grid.SetRow(pageScroll, 2);
        main.Children.Add(pageScroll); AttachPageWash(body, main, page);
        BuildSearchSurface(main);
        Canvas.SetZIndex(searchSurface, 6);
        ObserveSearchScroll(searchSongRows, "song");
        Border? sideHighlight = null;
        sidePanel = new Border
        {
            Child = Ui.IsClay ? ClayVisuals.WrapWithHighlight(side, new(ClayVisuals.ContainerRadius), new(0), out sideHighlight) : side,
            BorderThickness = new(1),
            HorizontalAlignment = HorizontalAlignment.Right,
            Width = 340,
            Margin = Ui.IsClay ? new(0, 12, 12, ActivePlayerInset) : new(0, 0, 0, ActivePlayerInset),
            Visibility = Visibility.Collapsed
        };
        // Themes draw glass edges with their own border token so panels separate from light pages.
        Appearance.SetStyle(sidePanel, () => {
            sidePanel.Background = SidePanelBackground();
            sidePanel.CornerRadius = new(Ui.IsClay ? ClayVisuals.ContainerRadius : 20);
            sidePanel.BorderBrush = Ui.IsClay ? null : panelHairline;
            if (Ui.IsClay) sidePanel.BorderThickness = new(0);
        });
        if (Ui.IsMinimal)
        {
            sidePanel.Margin = new(0);
            Grid.SetColumn(sidePanel, 2);
            Appearance.SetStyle(sidePanel, () => { sidePanel.Background = playbackFallback; sidePanel.BorderBrush = frameEdge; sidePanel.CornerRadius = new(0); });
            MinimalVisuals.Hairline(sidePanel, px => sidePanel.BorderThickness = new(px, 0, 0, 0));
        }
        else Grid.SetColumnSpan(sidePanel, 2);
        body.Children.Add(sidePanel); Canvas.SetZIndex(sidePanel, 10);
        sidePanelShadow = Ui.IsClay ? ClayVisuals.AttachSiblingShadow(body, sidePanel, cornerRadius: (float)ClayVisuals.ContainerRadius, isChrome: true, tinted: false, blurRadius: 26f, offsetX: -2f, offsetY: 10f, shadowZIndex: 9) : null;
        playerPill = PlayerBar(Ui.IsMinimal ? root : main);
        if (Ui.IsMinimal)
        {
            Grid.SetRow(playerPill, 1);
            root.Children.Add(playerPill);
        }
        else
        {
            Grid.SetColumn(playerPill, 1);
            body.Children.Add(playerPill);
        }
        Canvas.SetZIndex(playerPill, Ui.IsClay ? 12 : 11);
        playerPillShadow = Ui.IsClay ? ClayVisuals.AttachSiblingShadow(body, playerPill, cornerRadius: (float)ClayVisuals.ContainerRadius, isChrome: true, tinted: false, blurRadius: 28f, offsetX: 0f, offsetY: 10f, shadowZIndex: 11) : null;
        if (Ui.IsClay)
        {
            updateClayFrame = tinted => {
                var targetPlaylistTint = (tinted, ClayVisuals.ActiveTint);
                if (createPlaylistButton != null && createPlaylistTint != targetPlaylistTint)
                {
                    createPlaylistTint = targetPlaylistTint;
                    ClayVisuals.StyleButton(createPlaylistButton, tinted);
                }
                sidebarShadow?.SetTinted(tinted);
                UpdateClayTopbarChrome(tinted);
                ClayVisuals.TryGetShadowBinding(topbarBack)?.SetTinted(tinted);
                ClayVisuals.TryGetShadowBinding(topbarImport)?.SetTinted(tinted);
                ClayVisuals.TryGetShadowBinding(topbarAvatar)?.SetTinted(tinted);
                if (topbarScrollBackdrop != null)
                {
                    topbarScrollBackdrop.Background = Ui.Brush(ClayVisuals.ActiveTint?.Slab ?? (artistTheme ?? PendingArtistTheme).Base);
                    topbarScrollBackdrop.BorderBrush = Ui.Brush("#FFFFFF26");
                }
                if (topbarArtistPlay != null)
                {
                    ClayVisuals.StyleButton(topbarArtistPlay, tinted, accent: true);
                    if (topbarArtistPlay.Content is FrameworkElement playIcon) Ui.Tint(playIcon, topbarArtistPlay.Foreground);
                }
                if (topbarArtistName != null)
                    topbarArtistName.Foreground = ArtistSurfacePage ? Ui.Brush(ClayVisuals.EffectivePalette(tinted).Text) : frameText;
                navShell.BorderBrush = ClayVisuals.HighlightBorder(tinted);
                sidePanelShadow?.SetTinted(tinted);
                playerPillShadow?.SetTinted(tinted);
                if (sideHighlight != null) sideHighlight.BorderBrush = ClayVisuals.HighlightBorder(tinted);
                if (playerPillHighlight != null) playerPillHighlight.BorderBrush = ClayVisuals.HighlightBorder(tinted);
                updateClayNavigationTint?.Invoke(tinted);
            };
        }
        notice.Child = noticeText;
        AutomationProperties.SetLiveSetting(noticeText, AutomationLiveSetting.Polite);
        Canvas.SetZIndex(notice, 40);
        root.Children.Add(notice);
        noticeTimer.Tick += HideNotice;
        detach.Add(() => { noticeTimer.Stop(); noticeTimer.Tick -= HideNotice; });
        Canvas.SetZIndex(flightOverlay, 50); root.Children.Add(flightOverlay);
        ObserveTransparency();
        SizeChangedEventHandler rootSized = (_, _) => { bool compact = root.ActualWidth < 1100; body.ColumnDefinitions[0].Width = new(compact ? 210 : 244); double inset = compact ? (Ui.IsMinimal ? 32 : 24) : root.ActualWidth >= 1400 ? 48 : 36; topbar.Padding = new(inset, 0, inset, 0); LayoutPageInsets(); shellNotices.Padding = new(inset, 0, inset, 0); searchSurface.Padding = new(inset, 0, inset, 0); avatar.Visibility = root.ActualWidth < 900 ? Visibility.Collapsed : Visibility.Visible; LayoutTopBarShortcut(); LayoutSidePanel(); ResizeTracks(); };
        SizeChangedEventHandler pageScrollSized = (_, _) => { if (AlbumSurfacePage) ApplyPageTrackStyle(); if (Ui.IsMinimal) LayoutTopBarShortcut(); ResizeTracks(); };
        AttachSuggestions(shortcut);
        KeyEventHandler searchKeyDown = (_, args) => {
            if (args.Key == VirtualKey.Enter) { args.Handled = true; Search(); }
            else if (suggestionPopup.IsOpen && args.Key == VirtualKey.Down)
            {
                args.Handled = true;
                ((ListViewItem)suggestionList.Items[0]).Focus(FocusState.Keyboard);
            }
            else if (args.Key == VirtualKey.Escape)
            {
                if (suggestionPopup.IsOpen) args.Handled = true;
                CloseSuggestions();
            }
        };
        TextChangedEventHandler searchTextChanged = async (_, _) => {
            if (restoringSearch)
            {
                debounce?.Cancel();
                CloseSuggestions();
                return;
            }
            // WinUI raises TextChanged asynchronously: while typing fast, an earlier event may already have
            // copied the final text into Query. Later events must not cancel the debounce or suggestions it started.
            if (search.Text == model.Query) return;
            string previousTrimmed = model.Query.Trim();
            string nextTrimmed = search.Text.Trim();
            bool sameTrimmedOnSearch = model.Page == "search" && nextTrimmed == previousTrimmed && nextTrimmed.Length >= SearchSuggestions.MinChars;
            model.Query = search.Text;
            if (nextTrimmed != submittedQuery.Trim()) submittedQuery = "";
            if (sameTrimmedOnSearch) return;
            debounce?.Cancel();
            CloseSuggestions();
            model.EmptySearch();
            if (nextTrimmed.Length < SearchSuggestions.MinChars) return;
            if (nextTrimmed != submittedQuery.Trim() && search.FocusState != FocusState.Unfocused)
                _ = LoadSuggestionsAsync(nextTrimmed);
            var token = (debounce = new()).Token;
            try { await Task.Delay(300, token); Search(submit: false); } catch (OperationCanceledException) { }
        };
        KeyEventHandler rootKeyDown = (_, args) => { if (args.Key == global::Windows.System.VirtualKey.Escape) { queueVisible = lyricsVisible = model.LyricsVisible = false; BuildSide(); } };
        KeyEventHandler navKeyDown = (_, args) => {
            var cmd = ShortcutKeys.Command(args, root.XamlRoot);
            if (cmd is "back" or "forward") { pendingNavNudge = cmd == "back" ? -20f : 20f; pendingNavNudgeTime = Environment.TickCount64; }
        };
        PointerEventHandler navPointerPressed = (_, args) => {
            var cmd = ShortcutKeys.Command(args, root);
            if (cmd is "back" or "forward") { pendingNavNudge = cmd == "back" ? -20f : 20f; pendingNavNudgeTime = Environment.TickCount64; }
        };
        root.PreviewKeyDown += navKeyDown;
        root.AddHandler(UIElement.PointerPressedEvent, navPointerPressed, true);
        long selectionColorToken = frameSelection.RegisterPropertyChangedCallback(SolidColorBrush.ColorProperty, (_, _) => navSelectionPill?.SetColor(frameSelection.Color));
        Action motionChanged = () => DispatcherQueue.TryEnqueue(() => { if (!released) { UpdateNavigation(); UpdateSearchSurface(); if (AlbumSurfacePage) ApplyPageTrackStyle(); } });
        Subscribe(() => MotionUi.Changed += motionChanged, () => MotionUi.Changed -= motionChanged);
        root.SizeChanged += rootSized;
        pageScroll.SizeChanged += pageScrollSized;
        search.PreviewKeyDown += searchKeyDown;
        search.TextChanged += searchTextChanged;
        root.KeyDown += rootKeyDown;
        AttachShortcuts();
        Content = root; Appearance.Attach(root);
        global::Windows.Foundation.TypedEventHandler<object, WindowEventArgs> onClosed = (_, _) => ReleaseForClose();
        Closed += onClosed;
        detach.Add(() => {
            root.PreviewKeyDown -= navKeyDown;
            root.RemoveHandler(UIElement.PointerPressedEvent, navPointerPressed);
            frameSelection.UnregisterPropertyChangedCallback(SolidColorBrush.ColorProperty, selectionColorToken);
            root.SizeChanged -= rootSized;
            pageScroll.SizeChanged -= pageScrollSized;
            search.PreviewKeyDown -= searchKeyDown;
            search.TextChanged -= searchTextChanged;
            root.KeyDown -= rootKeyDown;
            Closed -= onClosed;
        });
        model.YieldForNavigationAsync = YieldForCatalogPaintAsync; model.CanReuseLocalView = CanReuseLocalCatalog;
        detach.Add(() => {
            if (ReferenceEquals(model.YieldForNavigationAsync.Target, this)) model.YieldForNavigationAsync = static async () => await Task.Yield();
            if (ReferenceEquals(model.CanReuseLocalView.Target, this)) model.CanReuseLocalView = static _ => false;
        });
        Action applyContentAppearance = () => DispatcherQueue.TryEnqueue(() => {
            Appearance.Apply(catalog); Appearance.Apply(catalogTail);
            Appearance.Apply(artistPopularHeading); Appearance.Apply(artistLatestRelease);
        });
        Action searchLeaving = () => { if (ActiveSearchScroll() is { } scroll) searchOffsets[searchCategory] = scroll.VerticalOffset; };
        Action artworkChanged = () => { if (model.MainWindowVisible) Ui.Cover(cover, model.Cover); else cover.Source = null; };
        System.ComponentModel.PropertyChangedEventHandler shellPropertyChanged = (_, args) => {
            if (args.PropertyName == nameof(model.Query) && search.Text != model.Query) { restoringSearch = true; try { search.Text = model.Query; } finally { restoringSearch = false; } }
            if (args.PropertyName == nameof(model.Songs)) SwitchTrackSource();
            if (args.PropertyName == nameof(model.Library)) BuildPlaylists();
            if (args.PropertyName == nameof(model.Position) && model.MainWindowVisible && !sideLyricsStale) HighlightLyrics();
            if (args.PropertyName == nameof(model.Playing)) UpdateLyricsSweep();
            if (args.PropertyName == nameof(model.Busy)) loading.Visibility = model.Busy ? Visibility.Visible : Visibility.Collapsed;
            if (args.PropertyName == nameof(model.Error)) { error.Visibility = string.IsNullOrEmpty(model.Error) ? Visibility.Collapsed : Visibility.Visible; retryPlayback.Visibility = model.CanRetryPlayback ? Visibility.Visible : Visibility.Collapsed; }
            if (args.PropertyName == nameof(model.Page) && albumCover != null && albumWashKey != AlbumPageKey) ReleaseAlbumVideo();
            if (args.PropertyName is nameof(model.Current) or nameof(model.Playing)) ApplyPageTrackStyle();
        };
        Action lyricsChanged = () => {
            if (!lyricsVisible) return;
            if (model.MainWindowVisible) BuildSide();
            else sideLyricsStale = true;
        };
        Action lyricsEffectsChanged = () => DispatcherQueue.TryEnqueue(() => { if (!released) RefreshSideLyricsEffects(); });
        Subscribe(() => model.ContentChanged += applyContentAppearance, () => model.ContentChanged -= applyContentAppearance);
        Subscribe(() => model.SearchLeaving += searchLeaving, () => model.SearchLeaving -= searchLeaving);
        Subscribe(() => model.ContentChanged += BuildCatalog, () => model.ContentChanged -= BuildCatalog);
        Subscribe(() => model.ArtworkChanged += artworkChanged, () => model.ArtworkChanged -= artworkChanged);
        Subscribe(() => model.LyricsChanged += lyricsChanged, () => model.LyricsChanged -= lyricsChanged);
        Subscribe(() => model.SettingsChanged += lyricsEffectsChanged, () => model.SettingsChanged -= lyricsEffectsChanged);
        Subscribe(() => WindowsIntegration.AnimationsEnabledChanged += lyricsEffectsChanged, () => WindowsIntegration.AnimationsEnabledChanged -= lyricsEffectsChanged);
        Subscribe(() => model.PropertyChanged += shellPropertyChanged, () => model.PropertyChanged -= shellPropertyChanged);
        global::Windows.Foundation.TypedEventHandler<Microsoft.UI.Windowing.AppWindow, Microsoft.UI.Windowing.AppWindowClosingEventArgs> onClosing = (_, args) => { if (!Exiting) { args.Cancel = true; StopLyricsSweep(); AppWindow.Hide(); } };
        global::Windows.Foundation.TypedEventHandler<Microsoft.UI.Windowing.AppWindow, Microsoft.UI.Windowing.AppWindowChangedEventArgs> onAppWindowChanged = (_, args) => {
            // Visibility alone doesn't change placement. Avoid enumerating displays while showing the window.
            if (!args.DidPositionChange && !args.DidSizeChange && !args.DidPresenterChange) return;
            if (!restoringStartupPlacement && StartupRevealed && AppWindow.Presenter.Kind != Microsoft.UI.Windowing.AppWindowPresenterKind.FullScreen)
                model.Settings.Windows["main"] = WindowsIntegration.Placement(this);
        };
        global::Windows.Foundation.TypedEventHandler<object, WindowVisibilityChangedEventArgs> onVisibilityChanged = (_, _) => UpdateLyricsSweep();
        AppWindow.Closing += onClosing;
        AppWindow.Changed += onAppWindowChanged;
        VisibilityChanged += onVisibilityChanged;
        detach.Add(() => { AppWindow.Closing -= onClosing; AppWindow.Changed -= onAppWindowChanged; VisibilityChanged -= onVisibilityChanged; });
        BuildPlaylists(); BuildCatalog();
    }

    private bool sideLyricsStale;
    internal void SetPlaybackVisible(bool visible)
    {
        if (!visible) { StopLyricsSweep(); albumHeaderTimer?.Stop(); return; }
        if (albumCover != null) albumHeaderTimer?.Start();
        if (cover.Source == null) Ui.Cover(cover, model.Cover);
        if (lyricsVisible && sideLyricsStale) BuildSide();
        else if (lyricsVisible) HighlightLyrics();
        sideLyricsStale = false;
        UpdateLyricsSweep();
    }

    internal void ReleaseIdleViews()
    {
        ReleaseCachedCatalogs();
        foreach (var (source, cached) in trackTables.ToArray())
        {
            if (ReferenceEquals(cached.View, tracks)) continue;
            trackTables.Remove(source);
            trackSection.Children.Remove(cached.View);
            Ui.ReleaseTree(cached.View, permanent: true);
        }
    }

    private void ReleaseCachedCatalogs()
    {
        if (cachedHome != null) { foreach (var child in cachedHome) Ui.ReleaseTree(child, permanent: true); cachedHome = null; }
        if (cachedFavorites != null) { foreach (var child in cachedFavorites) Ui.ReleaseTree(child, permanent: true); cachedFavorites = null; }
        cachedFavoritesLibrary = null;
        cachedFavoritesStatistics = null;
        cachedFavoritesRefresh = null;
        foreach (var view in libraryViews.Values) foreach (var child in view.Content.Concat(view.Tail)) Ui.ReleaseTree(child, permanent: true);
        libraryViews.Clear();
    }

    private bool released;
    internal void ReleaseForClose(bool releaseBackdrop = true)
    {
        if (released) return;
        released = true;
        CloseRecapOverlay();
        ClearSideLyrics();
        debounce?.Cancel();
        debounce = null;
        CancelSidePanelBatch();
        if (sidePanelClosing) CollapseSidePanel();
        if (frameTintAnimating) EndFrameTint();
        MotionUi.CancelActiveFlight(flightOverlay);
        MotionUi.ClearPendingFlight();
        MotionSelectionPill.ClearRememberedGroup("libraryTabs");
        MotionSelectionPill.ClearRememberedGroup("personalizationTabs");
        navSelectionPill?.Dispose(); navSelectionPill = null;
        navPrimaryButtons.Clear();
        albumHeaderTimer?.Stop();
        foreach (var remove in detach) remove();
        detach.Clear();
        ReleaseCachedCatalogs();
        renderedFavoritesLibrary = null;
        renderedFavoritesStatistics = null;
        renderedLibraryView = null;
        foreach (var (table, _) in trackTables.Values) { Ui.ReleaseTree(table, permanent: true); table.ItemsSource = null; }
        trackTables.Clear();
        if (queuePanel != null) { Ui.ReleaseTree(queuePanel, permanent: true); queuePanel = null; queueRefresh = null; }
        searchSongRows.ItemsSource = null;
        searchArtistCards.ItemsSource = null;
        searchAlbumCards.ItemsSource = null;
        Ui.ReleaseTree(root, permanent: true);
        StateBrushes.Refresh();
        sidebarArtistGlass.Dispose();
        topbarScrollGlass.Dispose();
        playerGlass.Dispose();
        sidePanelGlass.Dispose();
        playerPill.Background = null;
        playerPill.BorderBrush = null;
        sidePanel.Background = null;
        sidePanel.BorderBrush = null;
        root.Background = null;
        if (sidebarShell != null) { sidebarShell.Background = null; sidebarShell.BorderBrush = null; sidebarShell.Child = null; sidebarShell = null; }
        if (clayTopbar != null) { clayTopbar.Background = null; clayTopbar.BorderBrush = null; clayTopbar.Child = null; clayTopbar = null; }
        topbarShadow = null;
        topbarSearchIcon = null;
        if (atmosphere != null) { atmosphere.OpacityTransition = null; foreach (var glow in atmosphere.Children.OfType<Border>()) glow.Background = null; atmosphere.Children.Clear(); atmosphere = null; }
        if (pageWash != null) { pageWash.OpacityTransition = null; pageWash.Background = null; pageWash = null; }
        if (topbarScrollBackdrop != null) { topbarScrollBackdrop.OpacityTransition = null; topbarScrollBackdrop.Background = null; topbarScrollBackdrop = null; }
        topbarArtistMini = null; topbarArtistPlay = null; topbarArtistName = null;
        artistMediaLayer.Clip = null;
        artistMediaLayer.Children.Clear();
        if (releaseBackdrop) SystemBackdrop = null;
        Content = null!;
        Ui.ClearDetached(root);
        cover.Source = null;
        updateEmptyPlayerBrushes = null;
        updateClayFrame = null;
        updateClayNavigationTint = null;
        clayTintRepaints.Clear();
        ClayVisuals.SetActiveTint(null);
        playerPillShadow = null;
        playerPillHighlight = null;
        toggleLyricsPanel = null;
        toggleQueuePanel = null;
        refreshCatalogFilter = null;
        refreshAlbumDescription = null;
        layoutLatestRelease = null;
        sidePanel.Child = null;
        playerPill.Child = null;
        pageScroll.Content = null;
        trackScroll.Content = null;
        searchOverviewScroll.Content = null;
        searchSongRows.Header = null;
        root.Resources.Clear();
        navButtons.Clear();
        searchTabs.Clear();
        playlists.Children.Clear();
        catalog.Children.Clear();
        catalogTail.Children.Clear();
        side.Children.Clear();
        trackSection.Children.Clear();
        shellNotices.Children.Clear();
        updateNotice.Children.Clear();
        artistPopularHeading.Children.Clear();
        artistLatestRelease.Children.Clear();
        searchSurface.Children.Clear();
        searchOverview.Children.Clear();
        searchCategoryStatus.Children.Clear();
        trackLayout.Children.Clear();
        flightOverlay.Children.Clear();
        root.Children.Clear();
    }

    private readonly Popup suggestionPopup = new();
    private readonly ListView suggestionList = new()
    {
        SelectionMode = ListViewSelectionMode.None, IsItemClickEnabled = true,
        HorizontalContentAlignment = HorizontalAlignment.Stretch, Background = Ui.Brush(Ui.P.Raised),
        BorderBrush = Ui.Brush(Ui.P.Line), BorderThickness = new(1), CornerRadius = new(12)
    };
    private CancellationTokenSource? suggestionRequest;
    private string submittedQuery = "";

    private void AttachSuggestions(Grid anchor)
    {
        AutomationProperties.SetName(suggestionList, I18n.T("search.suggestions"));
        suggestionPopup.HorizontalAlignment = HorizontalAlignment.Left;
        suggestionPopup.VerticalAlignment = VerticalAlignment.Top;
        suggestionPopup.Child = suggestionList;
        anchor.Children.Add(suggestionPopup);
        SizeChangedEventHandler resize = (_, _) => {
            suggestionList.Width = search.ActualWidth;
            suggestionPopup.VerticalOffset = search.ActualHeight + 4;
        };
        // Dismiss outside the search group without a modal overlay intercepting edits in the box.
        PointerEventHandler outside = (_, args) => {
            if (!suggestionPopup.IsOpen && suggestionRequest == null) return;
            for (var node = args.OriginalSource as DependencyObject; node != null; node = VisualTreeHelper.GetParent(node))
                if (node == anchor || node == suggestionList) return;
            CloseSuggestions();
        };
        RoutedEventHandler lostFocus = (_, _) => DispatcherQueue.TryEnqueue(() => {
            if (released || root.XamlRoot == null || search.FocusState != FocusState.Unfocused) return;
            for (var node = FocusManager.GetFocusedElement(root.XamlRoot) as DependencyObject; node != null; node = VisualTreeHelper.GetParent(node))
                if (node == suggestionList) return;
            CloseSuggestions();
        });
        ItemClickEventHandler click = (_, args) => {
            if (args.ClickedItem is FrameworkElement { Tag: string term }) ChooseSuggestion(term);
        };
        KeyEventHandler key = (_, args) => {
            if (args.Key == VirtualKey.Escape)
            {
                args.Handled = true;
                search.Focus(FocusState.Keyboard);
                CloseSuggestions();
            }
            else if (args.Key == VirtualKey.Enter && FocusManager.GetFocusedElement(root.XamlRoot) is ListViewItem { Tag: string term })
            {
                args.Handled = true;
                ChooseSuggestion(term);
            }
        };
        global::Windows.Foundation.TypedEventHandler<object, WindowActivatedEventArgs> activated = (_, args) => {
            if (args.WindowActivationState == WindowActivationState.Deactivated) CloseSuggestions();
        };
        Activated += activated;
        search.SizeChanged += resize;
        search.LostFocus += lostFocus;
        suggestionList.LostFocus += lostFocus;
        suggestionList.ItemClick += click;
        suggestionList.PreviewKeyDown += key;
        root.AddHandler(UIElement.PointerPressedEvent, outside, true);
        detach.Add(() => {
            CloseSuggestions();
            Activated -= activated;
            search.SizeChanged -= resize;
            search.LostFocus -= lostFocus;
            suggestionList.LostFocus -= lostFocus;
            suggestionList.ItemClick -= click;
            suggestionList.PreviewKeyDown -= key;
            root.RemoveHandler(UIElement.PointerPressedEvent, outside);
            suggestionPopup.Child = null;
        });
    }

    private void CloseSuggestions()
    {
        suggestionRequest?.Cancel();
        suggestionRequest = null;
        suggestionPopup.IsOpen = false;
    }

    private async Task LoadSuggestionsAsync(string query)
    {
        using var request = suggestionRequest = new CancellationTokenSource();
        try
        {
            await Task.Delay(SearchSuggestions.DebounceMs, request.Token);
            var terms = await model.SearchSuggestionsAsync(query, request.Token);
            if (request.IsCancellationRequested || released) return;
            // Record why a completed request stays hidden (never the query text), to diagnose a list that does not open.
            string? skip = search.Text.Trim() != query ? "text-changed" : search.FocusState == FocusState.Unfocused ? "unfocused" : terms.Count == 0 ? "empty" : null;
            if (skip != null) { SessionLog.Write("search.suggestions", "skipped", skip); return; }
            suggestionList.Items.Clear();
            foreach (var term in terms)
            {
                var label = Ui.Text(term);
                label.TextWrapping = TextWrapping.NoWrap;
                label.TextTrimming = TextTrimming.CharacterEllipsis;
                label.VerticalAlignment = VerticalAlignment.Center;
                var row = new Grid { Tag = term, ColumnSpacing = 10 };
                row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
                row.ColumnDefinitions.Add(new());
                row.Children.Add(Ui.Icon("search", 18));
                Grid.SetColumn(label, 1);
                row.Children.Add(label);
                var item = new ListViewItem { Content = row, Tag = term, MinHeight = 48, HorizontalContentAlignment = HorizontalAlignment.Stretch };
                AutomationProperties.SetName(item, I18n.T("search.suggestionItem", ("term", term)));
                suggestionList.Items.Add(item);
            }
            if (search.ActualWidth > 0) suggestionList.Width = search.ActualWidth;
            if (search.ActualHeight > 0) suggestionPopup.VerticalOffset = search.ActualHeight + 4;
            suggestionPopup.IsOpen = true;
        }
        catch (OperationCanceledException) { }
        finally { if (suggestionRequest == request) suggestionRequest = null; }
    }

    private void ChooseSuggestion(string term)
    {
        submittedQuery = term;
        search.Text = term;
        Search();
        searchTabs[searchCategory].Focus(FocusState.Programmatic);
    }

    private void Search(bool submit = true)
    {
        if (submit)
        {
            debounce?.Cancel();
            CloseSuggestions();
            submittedQuery = search.Text;
            model.RecordSearch(search.Text);
        }
        model.Query = search.Text;
        if (search.Text.Trim().Length < SearchSuggestions.MinChars) model.EmptySearch();
        else _ = model.RunAsync(() => model.SearchAsync());
    }
    private void LayoutPageInsets()
    {
        if (pagePanel == null) return;
        double width = pageScroll.ActualWidth;
        double inset = AlbumSurfacePage ? width < 560 ? 20 : width < 720 ? 24 : 32 : root.ActualWidth < 1100 ? 24 : root.ActualWidth >= 1400 ? 48 : 36;
        if (Ui.IsMinimal) inset = width < 540 ? 32 : root.ActualWidth >= 1400 ? 48 : 36;
        double noticeHeight = Ui.IsClay && shellNotices.Visibility == Visibility.Visible && shellNotices.ActualHeight > 0 ? shellNotices.ActualHeight : 0;
        double topPadding = Ui.IsClay ? 82 + noticeHeight + 18 : 18;
        var padding = new Thickness(inset, topPadding, inset, Ui.IsMinimal ? 32 : ActivePlayerInset);
        if (pagePanel.Padding != padding) pagePanel.Padding = padding;
        LayoutArtistReleases();
    }

    private double TrackRowHeight => AlbumSurfacePage ? CompactAlbum ? 56 : 48 : Ui.IsMinimal ? 56 : 67;
    private void ResizeTracks() { if (tracks != null) tracks.Height = Math.Min(model.Songs.Count * TrackRowHeight + 4, Math.Max(335, (pageScroll?.ActualHeight ?? 600) - 240)); }
    private void UpdateNavigation()
    {
        if (model.Page is not ("search" or "localSearch")) debounce?.Cancel();
        UpdateSearchSurface();
        UpdateTopBar();
        bool wantBack = ArtistSurfacePage;
        if (wantBack != wasTopbarBackVisible)
        {
            wasTopbarBackVisible = wantBack;
            if (!Ui.IsMinimal && MotionUi.RichMotion)
            {
                topbarBack.Visibility = wantBack ? Visibility.Collapsed : Visibility.Visible;
                MotionUi.SetVisible(topbarBack, wantBack, durationMs: wantBack ? 180 : 140, scaleFrom: 0.85f);
            }
        }
        navSelectionPill?.SetColor(frameSelection.Color);
        Button? selectedPrimary = null;
        foreach (var (key, button) in navButtons)
        {
            bool selected = key == model.Page || key == "library" && model.Page is "localalbum" or "localartist";
            if (selected && navPrimaryButtons.Contains(button)) selectedPrimary = button;
            StyleNavigationSelection(button, selected);
        }
        navSelectionPill?.Select(selectedPrimary);
        foreach (var button in playlists.Children.OfType<Button>())
            StyleNavigationSelection(button, model.CurrentPlaylist?.Name == AutomationProperties.GetName(button));
        string currentNavPage = model.Page == "settings" ? model.Route : model.Page;
        if (currentNavPage != previousPage) { previousPage = currentNavPage; pageScroll.ChangeView(null, 0, null, true); }
        ResizeTracks();
    }

    private static readonly string[] NavigationStateKeys = ["ButtonBackgroundPointerOver", "ButtonBackgroundPressed"];
    private static global::Windows.UI.Color NavigationHover => ArtistThemes.Color(ThemePalette.WithAlpha(Ui.P.Overlay, 0x08));
    private static global::Windows.UI.Color NavigationPressed => ArtistThemes.Color(ThemePalette.WithAlpha(Ui.P.Overlay, 0x05));

    /// <summary>Sidebar buttons register their hover and pressed brushes when created; selection only recolours them.</summary>
    private static StateBrushes RegisterNavigationStates(Button button)
        => StateBrushes.Register(button, NavigationStateKeys).Set(NavigationHover, "ButtonBackgroundPointerOver").Set(NavigationPressed, "ButtonBackgroundPressed");

    private void RefreshClayNavigation(bool tinted)
    {
        if (!Ui.IsClay) return;
        foreach (var (key, button) in navButtons)
        {
            bool selected = key == model.Page || key == "library" && model.Page is "localalbum" or "localartist";
            StyleNavigationSelection(button, selected);
        }
        foreach (var button in playlists.Children.OfType<Button>())
            StyleNavigationSelection(button, model.CurrentPlaylist?.Name == AutomationProperties.GetName(button));
    }

    private void StyleNavigationSelection(Button button, bool selected)
    {
        if (Ui.IsMinimal)
        {
            button.BorderThickness = new(selected ? 2 : 0, 0, 0, 0);
            button.Padding = new(selected ? 10 : 12, button.Padding.Top, button.Padding.Right, button.Padding.Bottom);
            button.Foreground = selected ? frameWhite : frameMuted;
            button.FontWeight = selected ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal;
            if (button.Content is StackPanel copy)
                foreach (var child in copy.Children.OfType<FrameworkElement>())
                {
                    if (child is TextBlock label) { label.Foreground = button.Foreground; label.FontWeight = button.FontWeight; }
                    else Ui.Tint(child, button.Foreground);
                }
            else if (button.Content is Grid cell && cell.Children.OfType<StackPanel>().FirstOrDefault() is { } labels
                && labels.Children.FirstOrDefault() is TextBlock label)
            {
                label.Foreground = selected ? frameWhite : frameText;
                label.FontWeight = button.FontWeight;
            }
            return;
        }
        if (Ui.IsClay)
        {
            bool tinted = AlbumSurfacePage || ArtistSurfacePage;
            ClayVisuals.StyleButton(button, tinted, selected: selected, flat: !selected,
                radius: NavigationCollectionContent(button) != null ? ClayVisuals.ArtRadius : null);
            var palette = ClayVisuals.EffectivePalette(tinted);
            var ink = Ui.Brush(selected ? palette.Accent : palette.Text);
            if (button.Content is Grid { Tag: "clay-nav", Children: [FrameworkElement copy, Border mark] })
            {
                mark.Visibility = selected ? Visibility.Visible : Visibility.Collapsed;
                mark.Background = ink;
                Ui.Tint(copy, ink);
                foreach (var text in NavLabels(copy))
                {
                    text.Foreground = Ui.Brush(selected ? palette.Accent : Equals(text.Tag, "nav-meta") ? palette.TextMuted : palette.Text);
                    text.FontWeight = selected ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal;
                }
            }
            AutomationProperties.SetItemStatus(button, selected ? "Seleccionado" : "");
            if (button is ClayVisuals.ClayChoice choice) choice.SetSelected(selected);
            return;
        }
        bool pillCovers = selected && navSelectionPill?.IsActive == true && navPrimaryButtons.Contains(button);
        button.Background = selected && !pillCovers ? frameSelection : Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x00));
        if (StateBrushes.Of(button) is { } states)
        {
            if (pillCovers)
            {
                var transparent = ArtistThemes.Color(ThemePalette.WithAlpha(Ui.P.Overlay, 0x00));
                states.Set(transparent, "ButtonBackgroundPointerOver").Set(transparent, "ButtonBackgroundPressed");
            }
            else if (selected) states.Follow(frameSelection, NavigationStateKeys);
            else states.Set(NavigationHover, "ButtonBackgroundPointerOver").Set(NavigationPressed, "ButtonBackgroundPressed");
        }
        button.Foreground = selected ? frameWhite : frameMuted;
        if (button.Content is StackPanel row)
        {
            foreach (var text in row.Children.OfType<TextBlock>())
            {
                text.Foreground = button.Foreground;
                if (Ui.IsClay) text.FontWeight = selected ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal;
            }
            foreach (var icon in row.Children.OfType<Viewbox>()) Ui.Tint(icon, button.Foreground);
        }
        else if (button.Content is Grid cell && cell.Children.OfType<StackPanel>().FirstOrDefault() is { } labels
            && labels.Children.FirstOrDefault() is TextBlock titleLabel)
        {
            titleLabel.Foreground = selected ? frameWhite : frameText;
        }
    }

    private static IEnumerable<TextBlock> NavLabels(FrameworkElement element)
    {
        if (element is TextBlock text) yield return text;
        if (element is Panel panel)
            foreach (var child in panel.Children.OfType<FrameworkElement>())
                foreach (var label in NavLabels(child)) yield return label;
    }

    private static Grid? NavigationCollectionContent(Button button) =>
        button.Content is Grid { Tag: "clay-nav", Children: [Grid copy, _] } ? copy : button.Content as Grid;

    private static void ApplyClayNavigationContent(Button button)
    {
        if (!Ui.IsClay || button.Content is not FrameworkElement content) return;
        button.Content = null;
        var mark = new Border
        {
            Width = 3, Height = 19,
            HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center,
            Margin = new(-7, 0, 0, 0), IsHitTestVisible = false, Visibility = Visibility.Collapsed
        };
        ClayVisuals.SetPill(mark, ClayVisuals.PillRadius);
        button.Content = new Grid { Tag = "clay-nav", Children = { content, mark } };
    }

    private Image? brandLogoImage;
    private TextBlock? brandDotText;
    private string? activeBrandTintHex;
    private (string Choice, string Path, string? Tint, string? Seed, bool Light)? appliedBrandLogo;

    internal void UpdateBrandLogo() => SyncBrandLogo(activeBrandTintHex, force: true);

    private void SyncBrandLogo(string? pageTintHex, bool force = false)
    {
        activeBrandTintHex = pageTintHex;
        string? normalizedTint = BrandingCatalog.ResolvePageTintLogoSeed(ThemeStartup.LogoChoice, ThemeStartup.Logo.IsCustom, pageTintHex);
        if (brandLogoImage != null)
        {
            var key = (ThemeStartup.LogoChoice, ThemeStartup.Logo.PngPath, normalizedTint, ThemeStartup.Seed, ThemeStartup.Light);
            if (force || !Equals(appliedBrandLogo, key))
            {
                appliedBrandLogo = key;
                Branding.SetLogoImage(brandLogoImage, ThemeStartup.Logo.PngPath, normalizedTint);
            }
        }
        if (brandDotText != null && !Ui.IsClay && !Ui.IsMinimal)
        {
            string? dotTint = Palette.NormalizeSeed(pageTintHex);
            brandDotText.Foreground = Ui.Brush(dotTint != null ? ThemeColors.ColorLogo(dotTint).Accent : Ui.P.Accent);
        }
    }

    private Border Navigation()
    {
        Grid grid = Ui.IsClay ? new ClayVisuals.ClayChoiceGroup() : new Grid();
        if (Ui.IsClay) AutomationProperties.SetName(grid, "Navegación");
        grid.RowDefinitions.Add(new() { Height = GridLength.Auto }); grid.RowDefinitions.Add(new() { Height = GridLength.Auto }); grid.RowDefinitions.Add(new() { Height = new(1, GridUnitType.Star) }); grid.RowDefinitions.Add(new() { Height = GridLength.Auto });
        var logo = brandLogoImage = Ui.Image(34);
        var brand = Ui.Row(new Border { Child = logo, Width = 34, Height = 34, CornerRadius = new(17) }, Ui.Text("openfy", 30, true), Ui.Text(".", 30, true)); brand.Spacing = 0; brand.Children[0].SetValue(FrameworkElement.MarginProperty, new Thickness(0, 0, 8, 0)); ((TextBlock)brand.Children[1]).Foreground = frameText;
        var brandDot = brandDotText = (TextBlock)brand.Children[2];
        brandDot.Foreground = Ui.Brush(Ui.P.Accent); brand.Margin = new(24, 26, 24, 27); grid.Children.Add(brand);
        SyncBrandLogo(null, force: true);
        var nav = new StackPanel { Spacing = 3, Padding = new(12, 0, 12, 22) };
        void Add(string key, string icon, string label, Action action) { var button = NavButton(icon, label, action); nav.Children.Add(button); navButtons[key] = button; navPrimaryButtons.Add(button); }
        Add("home", "home", I18n.T("nav.home"), () => NavigateLocal("home")); Add("library", "library", I18n.T("library.title"), () => NavigateLocal("library"));
        FrameworkElement navHost = Ui.IsMinimal || Ui.IsClay ? nav : MotionSelectionPill.Wrap(nav, out navSelectionPill, frameSelection.Color, cornerRadius: 8f);
        var navBorder = new Border { Child = navHost, BorderBrush = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x0D)), BorderThickness = new(0, 0, 0, 1) }; Grid.SetRow(navBorder, 1); grid.Children.Add(navBorder);
        var collection = new StackPanel { Padding = new(12, 15, 12, 15), Spacing = 8 }; var title = new Grid(); title.Children.Add(new TextBlock { Text = I18n.T("nav.yourCollection"), FontSize = 12, Foreground = frameMuted, VerticalAlignment = VerticalAlignment.Center, Margin = new(12, 0, 0, 0) }); var plus = Ui.IconButton("plus", I18n.T("collection.createPlaylist"), () => _ = model.RunAsync(CreatePlaylistAsync)); Ui.Tint((FrameworkElement)plus.Content, frameMuted); plus.HorizontalAlignment = HorizontalAlignment.Right; title.Children.Add(plus); collection.Children.Add(title);
        var mostPlayed = CollectionButton(I18n.T("nav.mostPlayed"), I18n.T("nav.historySubtitle"), "headphones", () => _ = model.RunAsync(model.ShowMostPlayedAsync), tile: true); collection.Children.Add(mostPlayed); navButtons["most-played"] = mostPlayed;
        var favorites = CollectionButton(I18n.T("nav.favorites"), I18n.Tp("counts.song", 0), "heart", () => NavigateLocal("favorites"), favorite: true); collection.Children.Add(favorites); navButtons["favorites"] = favorites;
        var downloads = CollectionButton(I18n.T("nav.downloads"), I18n.T("nav.onThisDevice"), "download", () => NavigateLocal("downloads"), tile: true); collection.Children.Add(downloads); navButtons["downloads"] = downloads;
        collection.Children.Add(playlists);
        var collections = new ScrollViewer { Content = collection, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled }; Grid.SetRow(collections, 2); grid.Children.Add(collections);
        // Ajustes is a navigation destination like the others: same box, same hover, same selected state.
        var footer = new StackPanel { Padding = new(12, 10, 12, 18), Spacing = 8 }; var settings = NavButton("settings", I18n.T("nav.settings"), () => _ = model.RunAsync(SettingsAsync)); navButtons["settings"] = settings; footer.Children.Add(settings);
        var status = Ui.Muted(model.Status, 10); status.Foreground = frameMuted; status.MaxLines = 2; var dot = new Border { Width = 5, Height = 5, CornerRadius = new(3), Background = Ui.Brush(Ui.P.StatusOffline), VerticalAlignment = VerticalAlignment.Center }; var connection = Ui.Row(dot, status); connection.Margin = new(16, 0, 0, 0); footer.Children.Add(connection);
        void PaintConnectionDot(bool tinted)
        {
            var palette = Ui.IsClay ? ClayVisuals.EffectivePalette(tinted) : Ui.P;
            dot.Background = Ui.Brush(model.Host.Connected && model.InternetAvailable ? palette.Accent : palette.StatusOffline);
        }
        void UpdateConnection()
        {
            status.Text = !model.Host.Connected ? model.Status
                : I18n.T(model.InternetAvailable ? "connection.pcConnected" : "lyrics.offlineTag");
            PaintConnectionDot(AlbumSurfacePage || ArtistSurfacePage);
            ToolTipService.SetToolTip(connection, model.Status);
        }
        UpdateConnection();
        System.ComponentModel.PropertyChangedEventHandler connectionChanged = (_, args) => {
            if (args.PropertyName is nameof(model.Status) or nameof(model.Library) or nameof(model.InternetAvailable)) UpdateConnection();
        };
        model.PropertyChanged += connectionChanged; Ui.OnRelease(connection, () => model.PropertyChanged -= connectionChanged);
        var footerBorder = new Border { Child = footer, BorderBrush = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x0D)), BorderThickness = new(0, 1, 0, 0) }; Grid.SetRow(footerBorder, 3); grid.Children.Add(footerBorder);
        if (Ui.IsClay)
        {
            updateClayNavigationTint = tinted => {
                var p = ClayVisuals.EffectivePalette(tinted);
                brandDot.Foreground = Ui.Brush(p.Accent);
                PaintConnectionDot(tinted);
                var lineBrush = Ui.Brush(tinted ? p.Line : ThemePalette.WithAlpha(Ui.P.Overlay, 0x0D));
                navBorder.BorderBrush = lineBrush;
                footerBorder.BorderBrush = lineBrush;
                if (NavigationCollectionContent(favorites) is { } favRow && favRow.Children[0] is Border favTile)
                {
                    favTile.Background = tinted ? Ui.Gradient(p.AccentHover, p.AccentSoft) : ThemeStartup.Seed is { } favoriteSeed && favoriteSeed != Palette.LilacSeed ? Ui.Gradient(Ui.P.AccentPressed, Ui.P.AccentSoft) : Ui.Gradient("#5142A4", "#A7BFB6");
                    if (favTile.Child is Grid favGrid && favGrid.Children.FirstOrDefault() is Viewbox favBox && favBox.Child is Panel favShapes)
                    {
                        var heartBrush = Ui.Brush(tinted ? p.OnAccent : "#FFFFFF");
                        foreach (var shape in favShapes.Children.OfType<Microsoft.UI.Xaml.Shapes.Shape>())
                            shape.Fill = shape.Stroke = heartBrush;
                    }
                }
                foreach (var tileButton in new[] { mostPlayed, downloads })
                {
                    if (NavigationCollectionContent(tileButton) is { } tileRow && tileRow.Children[0] is Border iconTile)
                    {
                        var tileBg = ThemeStartup.Light && !tinted
                            ? Ui.Brush(p.Raised)
                            : new SolidColorBrush(ArtistThemes.Mix(ArtistThemes.Color(p.Raised), ArtistThemes.Color(p.Accent), .18));
                        iconTile.Background = tileBg;
                        if (iconTile.Child is FrameworkElement tileIcon) Ui.Tint(tileIcon, Ui.Brush(p.Accent));
                    }
                }
            };
        }
        if (Ui.IsMinimal)
        {
            ((TextBlock)brand.Children[2]).Foreground = frameText;
            foreach (var region in new[] { navBorder, footerBorder })
            {
                region.BorderBrush = frameEdge;
                MinimalVisuals.Hairline(region, px => region.BorderThickness = region == navBorder ? new(0, 0, 0, px) : new(0, px, 0, 0));
            }
            StyleMinimalNavigation(plus);
        }
        // Short windows (common at 175-200 % scaling) would collapse the collection row to nothing and clip the footer.
        // Keep room for the collection and let the whole sidebar scroll when the fixed rows do not fit.
        var sidebar = new ScrollViewer { Content = grid, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        void Fit()
        {
            double needed = brand.DesiredSize.Height + navBorder.DesiredSize.Height + footerBorder.DesiredSize.Height + 150;
            double height = Math.Max(sidebar.ViewportHeight, needed);
            if (sidebar.ViewportHeight > 0 && (double.IsNaN(grid.Height) || Math.Abs(grid.Height - height) > .5)) grid.Height = height;
        }
        SizeChangedEventHandler fit = (_, _) => Fit();
        sidebar.SizeChanged += fit; footerBorder.SizeChanged += fit;
        Ui.OnRelease(sidebar, () => { sidebar.SizeChanged -= fit; footerBorder.SizeChanged -= fit; });
        var shell = sidebarShell = new Border { Child = sidebar, Margin = Ui.IsClay ? new Thickness(12) : new Thickness(0), CornerRadius = Ui.IsClay ? new CornerRadius(ClayVisuals.Tokens.Radii.Shell) : new CornerRadius(0) };
        void ApplySidebar()
        {
            if (sidebarGlass != null) sidebarGlass.Opacity = .88;
            ApplySidebarBackground();
            shell.BorderBrush = Ui.IsClay ? ClayVisuals.HighlightBorder(AlbumSurfacePage || ArtistSurfacePage) : frameEdge;
            shell.BorderThickness = Ui.IsClay ? new(1) : new(0, 0, 1 / (root.XamlRoot?.RasterizationScale ?? 1), 0);
        }
        Appearance.SetStyle(shell, ApplySidebar);
        XamlRoot? xamlRoot = null;
        global::Windows.Foundation.TypedEventHandler<XamlRoot, XamlRootChangedEventArgs> scaleChanged = (_, _) => ApplySidebar();
        RoutedEventHandler shellLoaded = (_, _) => {
            if (xamlRoot != null) return;
            xamlRoot = shell.XamlRoot;
            xamlRoot.Changed += scaleChanged;
            ApplySidebar();
        };
        shell.Loaded += shellLoaded;
        detach.Add(() => {
            shell.Loaded -= shellLoaded;
            if (xamlRoot != null) { xamlRoot.Changed -= scaleChanged; xamlRoot = null; }
        });
        return shell;
    }
    private Button NavButton(string icon, string label, Action action)
    {
        var button = Ui.Button(label, action, choice: true); var row = Ui.Row(Ui.Icon(icon, 20), Ui.Text(label, 14)); row.Spacing = 12; button.Content = row;
        button.Height = button.MinHeight = Ui.IsClay ? 42 : 36; button.BorderThickness = new(0); button.Background = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x00)); button.Padding = new(Ui.IsClay ? 18 : 12, 0, Ui.IsClay ? 14 : 12, 0);
        if (!Ui.IsClay) Appearance.SetStyle(button, () => button.CornerRadius = new(Ui.IsMinimal ? 0 : 8));
        button.HorizontalAlignment = HorizontalAlignment.Stretch; button.HorizontalContentAlignment = HorizontalAlignment.Left; button.VerticalContentAlignment = VerticalAlignment.Center;
        if (Ui.IsClay) ApplyClayNavigationContent(button);
        else RegisterNavigationStates(button);
        if (Ui.IsMinimal) StyleMinimalNavigation(button);
        foreach (var text in row.Children.OfType<TextBlock>()) text.Foreground = Ui.Brush(Ui.P.TextMuted);
        return button;
    }
    private Button CollectionButton(string title, string subtitle, string icon, Action action, bool favorite = false, bool tile = false)
    {
        Border artwork;
        if (favorite) artwork = CatalogArtworkView(null, 44, favorite: true);
        else if (tile)
        {
            var symbol = Ui.Icon(icon, 23);
            var tileBg = Ui.IsClay
                ? (ThemeStartup.Light ? Ui.Brush(Ui.P.Raised) : new SolidColorBrush(ArtistThemes.Mix(ArtistThemes.Color(Ui.P.Raised), ArtistThemes.Color(Ui.P.Accent), .18)))
                : Ui.Brush(Ui.IsMinimal ? Ui.P.Raised : Ui.Themed ? Ui.P.Raised : "#123728");
            var tileFg = Ui.IsMinimal ? Ui.Brush(Ui.P.Text) : Ui.IsClay || Ui.Themed ? Ui.Brush(Ui.P.Accent) : Ui.Brush("#81EAB0");
            Ui.Tint(symbol, tileFg);
            artwork = new Border { Width = 44, Height = 44, CornerRadius = new(Ui.IsClay ? ClayVisuals.ArtRadius : Ui.IsMinimal ? 0 : 8), Background = tileBg, Child = symbol };
        }
        else artwork = new Border { Width = 44, Height = 44, CornerRadius = new(Ui.IsClay ? ClayVisuals.ArtRadius : 5), Background = Ui.Brush(Ui.P.Tile), Child = Ui.Icon(icon, 23) };
        var copy = new StackPanel { Spacing = 4, VerticalAlignment = VerticalAlignment.Center }; var name = Ui.Text(title, 13, true); name.Foreground = frameText; name.TextWrapping = TextWrapping.NoWrap; name.TextTrimming = TextTrimming.CharacterEllipsis; copy.Children.Add(name); var meta = Ui.Muted(subtitle, 11); if (Ui.IsClay) meta.Tag = "nav-meta"; meta.Foreground = frameMuted; copy.Children.Add(meta);
        var row = new Grid { ColumnSpacing = 12 }; row.ColumnDefinitions.Add(new() { Width = new(44) }); row.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) }); row.Children.Add(artwork); Grid.SetColumn(copy, 1); row.Children.Add(copy);
        var button = Ui.Button(title, action, choice: true); button.Content = row; button.Padding = Ui.IsClay ? new(14, 8, 10, 8) : new(10); button.Background = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x00)); button.BorderThickness = new(0); button.HorizontalAlignment = HorizontalAlignment.Stretch; button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        if (Ui.IsClay) ApplyClayNavigationContent(button);
        else
        {
            RegisterNavigationStates(button);
            Appearance.SetStyle(button, () => button.CornerRadius = new(Ui.IsMinimal ? 0 : 8));
            if (Ui.IsMinimal) StyleMinimalNavigation(button);
        }
        return button;
    }

    private void StyleMinimalNavigation(Button button)
    {
        MinimalVisuals.Flat(button, inward: true);
        button.CornerRadius = new(0);
        button.BorderBrush = queueAccent;
        MinimalVisuals.ButtonStates(button, frameSurfaceHover, frameSurfacePressed, queueAccent, queueAccent, frameText);
        MinimalVisuals.Focus(button, inward: true, color: topbarFocusBorder);
    }

    private async Task ShowImportAsync()
    {
        var content = new StackPanel { Spacing = 20, MaxWidth = 390 }; content.Children.Add(Ui.Muted("Selecciona archivos de tu PC. Openfy conservará una copia en tu biblioteca personal."));
        var dialog = new ContentDialog { XamlRoot = root.XamlRoot, RequestedTheme = ThemeStartup.ElementTheme, Title = "Añade tu música", Content = content, CloseButtonText = "Cancelar" };
        ClayVisuals.StyleDialog(dialog);
        content.Children.Add(Ui.Button("Seleccionar archivos", () => { dialog.Hide(); _ = model.RunAsync(ImportAsync); })); content.Children.Add(Ui.Button("Seleccionar una carpeta", () => { dialog.Hide(); _ = model.RunAsync(ImportFolderAsync); })); content.Children.Add(Ui.Muted("MP3, AAC, M4A y FLAC\nLas versiones para el iPhone se preparan en tu PC.", 12)); await dialog.ShowAsync();
    }
    private readonly DispatcherTimer noticeTimer = new() { Interval = TimeSpan.FromSeconds(2.5) };
    private readonly TextBlock noticeText = Ui.Text("", 14, bold: true);
    private readonly Border notice = new()
    {
        Background = Ui.Brush(Ui.P.Raised), BorderBrush = Ui.Brush(Ui.P.Line), BorderThickness = new(1),
        Padding = new(18, 10, 18, 10), CornerRadius = new(24), Visibility = Visibility.Collapsed,
        HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Bottom,
        Margin = new(12, 0, 12, Ui.IsMinimal ? 12 : ActivePlayerInset)
    };

    private void ShowNotice(string text)
    {
        noticeTimer.Stop();
        noticeText.Text = text;
        AutomationProperties.SetName(noticeText, text);
        MotionUi.SetVisible(notice, true, durationMs: 140);
        FrameworkElementAutomationPeer.CreatePeerForElement(noticeText)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
        noticeTimer.Start();
    }

    private void HideNotice(object? sender, object args)
    {
        noticeTimer.Stop();
        MotionUi.SetVisible(notice, false, durationMs: 140);
    }

    private MenuFlyout SongMenu(SongRow song) => SongMenu(song, model.ItemContext);
    private MenuFlyout SongMenu(SongRow song, ListeningContext? context)
    {
        var menu = new MenuFlyout(); void Item(string text, Func<Task> action) { var item = new MenuFlyoutItem { Text = text }; item.Click += (_, _) => _ = model.RunAsync(action); menu.Items.Add(item); }
        if (CompactAlbum) menu.Items.Add(new MenuFlyoutItem { Text = $"{song.Plays} reproducciones · {song.Minutes} min", IsEnabled = false });
        Item(I18n.T("player.addToQueue"), () => {
            model.Enqueue(song, context);
            ShowNotice(I18n.T("player.addedToQueue"));
            return Task.CompletedTask;
        });
        Item(I18n.T("player.playNext"), () => {
            model.PlayNext([song], context);
            ShowNotice(I18n.T("player.addedNext"));
            return Task.CompletedTask;
        });
        Item(I18n.T(model.Library.IsFavorite(song.Entry) ? "player.unfavorite" : "player.favorite"), () => model.FavoriteAsync(song));
        if (ShareLink.YouTubeMusicUrl(song.Key, song.Entry.Source) is { } url)
            Item(I18n.T("player.copyLink"), () => {
                var data = new DataPackage();
                data.SetText(url);
                Clipboard.SetContent(data);
                Clipboard.Flush();
                ShowNotice(I18n.T("player.linkCopied"));
                return Task.CompletedTask;
            });
        if (song.Entry.Song != null) {
            if (model.Library.AudioFor(song.Entry) != null) Item("Eliminar descarga de este PC", () => model.RemoveDownloadAsync(song.Entry.Song.VideoId));
            else Item("Descargar en este PC", () => model.DownloadSongAsync(song));
        }
        foreach (var list in model.Library.Playlists) if (!list.TrackIds.Contains(song.Key)) Item("Añadir a " + list.Name, () => model.AddToPlaylistAsync(song, list));
        if (model.CurrentPlaylist is { } current) Item(I18n.T("player.removeFromPlaylist"), () => model.EditPlaylistAsync(current, remove: song.Key));
        if (song.Entry.Source == "local") {
            var track = model.Library.Tracks.Find(t => t.Id == song.Entry.TrackId);
            if (track != null) {
                Item("Abrir álbum", () => { LocalAlbum(track.AlbumId); return Task.CompletedTask; });
                if (ArtistTarget(song) is { } artist) Item("Abrir artista", artist);
            }
            Item(I18n.T("player.deleteFromLibrary"), async () => {
                var confirm = new ContentDialog
                {
                    XamlRoot = root.XamlRoot,
                    RequestedTheme = ThemeStartup.ElementTheme,
                    Title = I18n.T("player.deleteFromLibraryTitle", ("title", song.Title)),
                    Content = I18n.T("player.deleteFromLibraryBody"),
                    PrimaryButtonText = I18n.T("player.deleteFromLibraryConfirm"),
                    CloseButtonText = "Cancelar",
                };
                if (await confirm.ShowAsync() == ContentDialogResult.Primary)
                    await model.DeleteLocalTrackAsync(song);
            });
        }
        else { foreach (var artist in song.Entry.Song?.ArtistRefs ?? []) if (artist.Id != null) Item("Abrir " + artist.Name, () => model.ArtistAsync(artist.Id)); if (song.Entry.Song?.AlbumId is { } id) Item("Abrir álbum", () => model.AlbumAsync(id)); } return menu;
    }
    /// <summary>Where the artist name of a song leads: the local artist page, or the first linked YouTube artist.</summary>
    private Func<Task>? ArtistTarget(SongRow? song)
    {
        if (song == null) return null;
        if (song.Entry.Source == "local") {
            var track = model.Library.Tracks.Find(t => t.Id == song.Entry.TrackId);
            if (track == null || string.IsNullOrWhiteSpace(track.Artist) || track.Artist == "Artista desconocido") return null;
            return () => { LocalArtist(track.Artist); return Task.CompletedTask; };
        }
        return song.Entry.Song?.ArtistRefs?.FirstOrDefault(artist => artist.Id != null)?.Id is { } id ? () => model.ArtistAsync(id) : null;
    }
    /// <summary>Where the album name of a song leads: the local album page, or the YouTube album.</summary>
    private Func<Task>? AlbumTarget(SongRow? song)
    {
        if (song == null) return null;
        if (song.Entry.Source == "local") {
            var track = model.Library.Tracks.Find(t => t.Id == song.Entry.TrackId);
            if (track == null || string.IsNullOrWhiteSpace(track.AlbumId)) return null;
            return () => { LocalAlbum(track.AlbumId); return Task.CompletedTask; };
        }
        return song.Entry.Song?.AlbumId is { } id ? () => model.AlbumAsync(id) : null;
    }
    private TrackLink NewArtistLink(double fontSize, string foreground) => new(fontSize, foreground, "Abrir artista", target => _ = model.RunAsync(target));
    private TrackLink NewAlbumLink(double fontSize, string foreground) => new(fontSize, foreground, "Abrir álbum", target => _ = model.RunAsync(target));
    private void PrepareTrack(ListViewBase sender, ContainerContentChangingEventArgs args)
    {
        if (args.InRecycleQueue) {
            if (args.ItemContainer.GetValue(TrackRowOverlayStateProperty) is TrackRowOverlayState state) { state.Hovered = false; state.Focused = false; }
            if (args.ItemContainer.ContentTemplateRoot is Grid old) Ui.ReleaseTree(old);
            return;
        }
        if (args.Item is not SongRow song) return;
        if (args.ItemContainer.ContentTemplateRoot is not Grid template) { if (args.Phase == 0) args.RegisterUpdateCallback(PrepareTrack); return; }
        if (template.FindName("TrackNumber") is TextBlock number) number.Text = (args.ItemIndex + 1).ToString();
        if (args.Phase == 0) {
            StyleTrackRow(args.ItemContainer, template);
            if (template.FindName("DownloadIndicator") is ContentControl indicator) indicator.Visibility = Visibility.Collapsed;
            foreach (var slotName in new[] { "ArtistSlot", "AlbumSlot" })
                if (template.FindName(slotName) is ContentControl { Content: TrackLink link }) link.Set("", null);
            foreach (var button in template.Children.OfType<Button>()) { Ui.ReleaseTree(button); button.Visibility = Visibility.Collapsed; }
            args.RegisterUpdateCallback(PrepareTrack); return;
        }
        if (template.FindName("DownloadIndicator") is ContentControl download) PrepareDownloadIndicator(download, song);
        if (template.FindName("ArtistSlot") is ContentControl artistSlot) {
            if (artistSlot.Content is not TrackLink artistLink) artistSlot.Content = artistLink = NewArtistLink(11, Ui.P.TextSubtle);
            artistLink.Set(song.Artist, ArtistTarget(song));
            artistLink.SetPageForeground(AlbumSurfacePage ? albumMuted : ArtistSurfacePage ? artistTrackText : null);
            if (AlbumSurfacePage) AlbumFocus(artistLink);
        }
        if (template.FindName("AlbumSlot") is ContentControl albumSlot) {
            if (albumSlot.Content is not TrackLink albumLink) albumSlot.Content = albumLink = NewAlbumLink(11, Ui.P.TextSubtle);
            albumLink.Set(song.Album, AlbumTarget(song));
            albumLink.SetPageForeground(AlbumSurfacePage ? albumMuted : ArtistSurfacePage ? artistTrackText : null);
            if (AlbumSurfacePage) AlbumFocus(albumLink);
        }
        foreach (var button in template.Children.OfType<Button>().Where(button => Grid.GetColumn(button) is 6 or 9))
        {
            Ui.ReleaseTree(button); bool favorite = Grid.GetColumn(button) == 6; button.Foreground = Ui.Brush(Ui.P.TextMuted); Ui.SetIcon(button, favorite ? "heart" : "more", 17); button.Visibility = Visibility.Visible;
            void TintAction()
            {
                bool fav = favorite && model.Library.IsFavorite(song.Entry);
                if (favorite)
                {
                    Ui.SetActive(button, fav,
                        Ui.IsClay ? ClayVisuals.EffectivePalette(AlbumSurfacePage || ArtistSurfacePage) : null);
                    string favLabel = (fav ? "Quitar de favoritos: " : "Añadir a favoritos: ") + song.Title;
                    AutomationProperties.SetName(button, favLabel);
                    ToolTipService.SetToolTip(button, favLabel);
                }
                if (button.Content is FrameworkElement icon) {
                    if (ArtistSurfacePage && (!Ui.IsClay || !fav)) Ui.Tint(icon, artistTrackText);
                    else if (AlbumSurfacePage && !fav) Ui.Tint(icon, albumMuted);
                }
            }
            TintAction();
            if (Ui.IsClay) RegisterClayTintRepaint(button, TintAction);
            if (!favorite) { AutomationProperties.SetName(button, "Opciones de " + song.Title); ToolTipService.SetToolTip(button, "Opciones"); }
            RoutedEventHandler handler = (_, _) => { if (favorite) _ = model.RunAsync(async () => { await model.FavoriteAsync(song); TintAction(); }); else SongMenu(song).ShowAt(button); };
            button.Click += handler;
            if (favorite)
            {
                System.ComponentModel.PropertyChangedEventHandler libChanged = (_, e) => { if (e.PropertyName == nameof(model.Library)) TintAction(); };
                model.PropertyChanged += libChanged;
                Ui.OnRelease(button, () => { button.Click -= handler; model.PropertyChanged -= libChanged; });
            }
            else Ui.OnRelease(button, () => button.Click -= handler);
        }
        if (AlbumSurfacePage) StyleAlbumTrackState(args.ItemContainer, template);
        Appearance.Apply(template);
    }
}
