using System.Diagnostics;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;
using Openfy.Windows.Services;
using Color = global::Windows.UI.Color;
using UISettings = global::Windows.UI.ViewManagement.UISettings;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    // Theme atmosphere (not in Clásico): two soft accent glows behind the whole window, as in the Lila Glass mockups.
    // Static and hit-test free; hidden while an album or artist colour fills the frame.
    private Grid? atmosphere;

    private static Grid Atmosphere()
    {
        byte strength = ThemeStartup.Resolved == "light" ? (byte)0x30 : (byte)0x26;
        Border Glow(double x, double y, double radiusX, double radiusY) => new() {
            Background = new RadialGradientBrush {
                Center = new(x, y), GradientOrigin = new(x, y), RadiusX = radiusX, RadiusY = radiusY,
                MappingMode = BrushMappingMode.RelativeToBoundingBox,
                GradientStops = {
                    new() { Color = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Accent, strength)).Color, Offset = 0 },
                    new() { Color = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Accent, 0)).Color, Offset = 1 }
                }
            }
        };
        var layer = new Grid { IsHitTestVisible = false };
        layer.Children.Add(Glow(.9, 0, .55, .6));
        layer.Children.Add(Glow(.25, 1, .5, .5));
        return layer;
    }

    // The neutral frame (no album or artist on screen) follows the theme palette.
    private static AlbumTint NeutralFrame => Ui.IsMinimal ? new(Ui.P.Bg, Ui.P.Surface, Ui.P.TextMuted, Ui.P.Line) : new(Ui.IsClay ? Ui.P.Bg : Ui.P.FrameBackground, Ui.IsClay ? Ui.P.Surface : Ui.P.FrameSurface, Ui.P.FrameMuted, Ui.P.FrameEdge);
    private static Color NeutralSidebarGlass => ArtistThemes.Color(Ui.P.SidebarGlass);
    private static Color NeutralPlayerGlass => ArtistThemes.Color(Ui.P.PlayerGlass);
    private static string PanelMutedColor => Ui.P.PanelMuted;
    private readonly SolidColorBrush frameBackground = Ui.Brush(NeutralFrame.Background);
    private readonly SolidColorBrush frameSurface = Ui.Brush(NeutralFrame.Surface);
    private readonly SolidColorBrush frameSurfaceHover = new(ArtistThemes.Mix(ArtistThemes.Color(NeutralFrame.Surface), ArtistThemes.Color(Ui.P.Overlay), .08));
    private readonly SolidColorBrush frameSurfacePressed = new(ArtistThemes.Mix(ArtistThemes.Color(NeutralFrame.Surface), ArtistThemes.Color(Ui.P.Overlay), .14));
    private readonly SolidColorBrush frameMuted = Ui.Brush(NeutralFrame.Muted);
    private readonly SolidColorBrush frameEdge = Ui.Brush(NeutralFrame.Edge);
    private readonly SolidColorBrush frameEdgeHover = new(ArtistThemes.Mix(ArtistThemes.Color(NeutralFrame.Edge), ArtistThemes.Color(Ui.P.Overlay), .18));
    private readonly SolidColorBrush frameWhite = Ui.Brush(Ui.P.TextStrong);
    // Body text on the frame (sidebar names, brand): the theme text on the neutral frame, light over album/artist colours.
    private readonly SolidColorBrush frameText = Ui.Brush(Ui.P.Text);
    private readonly SolidColorBrush topbarFocusBorder = Ui.Brush(Ui.P.Focus);
    private readonly SolidColorBrush topbarControlBorder = Ui.Brush(Ui.IsMinimal || Ui.IsClay ? Ui.P.GlassBorder : NeutralFrame.Edge);
    private readonly SolidColorBrush minimalPressedOutline = Ui.Brush(Ui.P.GlassBorder);
    private readonly SolidColorBrush frameSelection = Ui.Brush(Ui.IsClay ? Ui.P.Raised : ThemePalette.WithAlpha(Ui.P.Overlay, 0x0C));
    private readonly SolidColorBrush panelMuted = Ui.Brush(PanelMutedColor);
    private readonly SolidColorBrush panelHairline = Ui.Brush(Ui.IsClay || (Ui.CustomPalette && Ui.IsLiquid) ? Ui.P.GlassBorder : ThemePalette.WithAlpha(Ui.P.Overlay, 0x1F));
    private readonly SolidColorBrush playerHairline = Ui.Brush(Ui.IsClay || (Ui.CustomPalette && Ui.IsLiquid) ? Ui.P.GlassBorder : ThemePalette.WithAlpha(Ui.P.Overlay, 0x2E));
    private readonly SolidColorBrush sidePanelButtonBg = Ui.Brush(Ui.IsClay ? Ui.P.Raised : ThemePalette.WithAlpha(Ui.P.Overlay, 0x0B));
    private readonly SolidColorBrush sidePanelButtonHover = Ui.Brush(Ui.IsClay ? Ui.P.Raised : ThemePalette.WithAlpha(Ui.P.Overlay, 0x16));
    private readonly SolidColorBrush sidePanelButtonPressed = Ui.Brush(Ui.IsClay ? ClayVisuals.PressedHex(Ui.P.Raised) : ThemePalette.WithAlpha(Ui.P.Overlay, 0x20));
    private readonly SolidColorBrush sidePanelButtonBorder = Ui.Brush(Ui.IsClay ? Ui.P.GlassBorder : ThemePalette.WithAlpha(Ui.P.Overlay, Ui.P.Overlay != "#FFFFFF" ? (byte)0x1A : (byte)0x10));
    private Action<bool>? updateClayFrame;
    private Action<bool>? updateClayNavigationTint;
    private readonly SolidColorBrush queueHover = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x0F));
    private readonly SolidColorBrush queuePressed = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x17));
    private readonly SolidColorBrush queueSelected = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Accent, 0x1C));
    private readonly SolidColorBrush queueSelectedHover = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Accent, 0x26));
    private readonly SolidColorBrush queueSelectedPressed = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Accent, 0x33));
    private readonly SolidColorBrush queueAccent = Ui.Brush(Ui.P.Accent);
    private readonly SolidColorBrush queueDragSurface = Ui.Brush(Ui.P.DragSurface);
    private readonly SolidColorBrush queueFocus = Ui.Brush(Ui.P.FocusSoft);
    private Action<bool>? updateEmptyPlayerBrushes;
    private readonly AcrylicBrush? sidebarGlass = Ui.IsLiquid ? Ui.Glass(Ui.P.SidebarGlass, .60) : null;
    private readonly SolidColorBrush sidebarSolid = new(NeutralSidebarGlass);
    private readonly GlassBrush sidebarArtistGlass;
    private readonly GlassBrush topbarScrollGlass;
    private readonly GlassBrush playerGlass;
    private readonly GlassBrush sidePanelGlass;
    private readonly SolidColorBrush playbackFallback = new(NeutralPlayerGlass);
    private static readonly UISettings transparencySettings = new();
    private bool frameTintAnimating;
    private long frameTintStarted;
    private (AlbumTint Tint, bool Tinted, ClayTint? Clay)? frameTintTarget;
    private FrameColors frameTintStart, frameTintEnd;

    private readonly record struct FrameColors(Color Background, Color Surface, Color Muted, Color Edge,
        Color Selection, Color Sidebar, Color Player, Color White, Color Text);

    private bool PlaybackGlassEnabled => Ui.IsLiquid && model.Settings.Transparency switch
    {
        "on" => true,
        "off" => false,
        _ => transparencySettings.AdvancedEffectsEnabled
    };

    private Brush PlaybackBackground(GlassBrush glass)
    {
        if (!Ui.IsClay) return PlaybackGlassEnabled ? glass : playbackFallback;
        bool tinted = FrameTinted;
        return ClayVisuals.MoldedFill(ClayVisuals.EffectivePalette(tinted).Raised, tinted);
    }

    private Brush SidePanelBackground() => PlaybackBackground(sidePanelGlass);

    private void ObserveTransparency()
    {
        var dispatcher = DispatcherQueue;
        global::Windows.Foundation.TypedEventHandler<UISettings, object> systemTransparencyChanged = (_, _) => dispatcher.TryEnqueue(UpdatePlaybackTransparency);
        transparencySettings.AdvancedEffectsEnabledChanged += systemTransparencyChanged;
        detach.Add(() => transparencySettings.AdvancedEffectsEnabledChanged -= systemTransparencyChanged);
        UpdatePlaybackTransparency();
    }

    private void ApplySidebarBackground()
    {
        if (artistSidebarBleed != null)
            artistSidebarBleed.Visibility = !SocialPageOpen && ArtistSurfacePage && PlaybackGlassEnabled ? Visibility.Visible : Visibility.Collapsed;
        if (sidebarShell == null) return;
        if (Ui.IsMinimal) { sidebarShell.Background = frameBackground; return; }
        // On artist pages, use Win2D GaussianBlur GlassBrush so the hero banner softly diffuses through the sidebar like Apple Music;
        // when transparency is disabled (or on opaque clay themes), paint solid backgrounds so no unblurred image or acrylic peeks through.
        if (Ui.IsClay)
        {
            bool tinted = FrameTinted;
            sidebarShell.Background = ClayVisuals.MoldedFill(ClayVisuals.ChromeFill(tinted), tinted);
            return;
        }
        sidebarShell.Background = !SocialPageOpen && ArtistSurfacePage
            ? (PlaybackGlassEnabled ? sidebarArtistGlass : frameBackground)
            : (sidebarGlass ?? (Brush)sidebarSolid);
    }

    private void UpdatePlaybackTransparency()
    {
        playerPill.Background = PlaybackBackground(playerGlass);
        sidePanel.Background = SidePanelBackground();
        if (Ui.IsGlass && friendsDrawer && socialLayer != null && socialBrowser == null)
            socialLayer.Background = PlaybackGlassEnabled ? sidePanelGlass : drawerColors?.Panel ?? Ui.Brush(Ui.P.Surface);
        ApplySidebarBackground();
        if (topbarScrollBackdrop != null)
        {
            if (Ui.IsClay)
            {
                topbarScrollBackdrop.Background = Ui.Brush(ClayVisuals.ActiveTint?.Slab ?? (artistTheme ?? PendingArtistTheme).Base);
                topbarScrollBackdrop.BorderBrush = Ui.Brush("#FFFFFF26");
            }
            else
                topbarScrollBackdrop.Background = PlaybackGlassEnabled ? topbarScrollGlass : topbarScrollFill;
        }
        ApplyTopBarStyle();
    }

    private bool FrameTinted => SocialPageOpen ? profileTint != null : AlbumSurfacePage || ArtistSurfacePage;
    private bool BannerTopBar => SocialPageOpen ? profileTint != null : ArtistSurfacePage;
    private bool TopBarGlass => BannerTopBar && PlaybackGlassEnabled;

    private void UpdateFrameTint()
    {
        var tint = NeutralFrame;
        if (SocialPageOpen) tint = profileTint ?? NeutralFrame;
        else if (AlbumSurfacePage) tint = albumTintTarget;
        else if (ArtistSurfacePage)
        {
            var theme = artistTheme ?? PendingArtistTheme;
            tint = new(theme.Base, theme.Surface, ArtistSecondaryText, theme.Deep);
        }
        bool tinted = FrameTinted;
        ClayTint? clayTint = Ui.IsClay && tinted && (SocialPageOpen || !model.ContentLoading && model.PageLoadError.Length == 0)
            ? SocialPageOpen && profilePalette != null ? ProfileClayTint(profilePalette) : ClayTint.From(tint.Background)
            : null;
        bool clayTintChanged = Ui.IsClay && ClayVisuals.SetActiveTint(clayTint);
        // Album and artist colours replace the theme atmosphere.
        if (atmosphere != null)
        {
            Ui.SetOpacity(atmosphere, tinted ? 0 : 1, PageEffects ? 240 : 0);
        }
        string? surfaceTag = tinted ? "dark-surface" : null;
        if (!Equals(catalog.Tag, surfaceTag)) { catalog.Tag = surfaceTag; TrackArtwork.RefreshIn(catalog); }
        if (!Equals(trackSection.Tag, surfaceTag)) { trackSection.Tag = surfaceTag; TrackArtwork.RefreshIn(trackSection); }
        if (sidePanel != null && !Equals(sidePanel.Tag, surfaceTag)) { sidePanel.Tag = surfaceTag; TrackArtwork.RefreshIn(sidePanel); }
        updateEmptyPlayerBrushes?.Invoke(tinted);
        ApplySidebarBackground();
        SyncBrandLogo(tinted ? tint.Background : null);
        if (frameTintTarget == (tint, tinted, clayTint) && !clayTintChanged)
        {
            if (!PageEffects && frameTintAnimating) EndFrameTint();
            return;
        }
        frameTintTarget = (tint, tinted, clayTint);
        // Over an album or artist colour the frame text stays white; on the neutral frame it follows the theme.
        var clayPalette = Ui.IsClay && clayTint != null ? ClayVisuals.EffectivePalette(tinted) : null;
        var white = clayPalette != null
            ? ArtistThemes.Color(clayPalette.TextStrong)
            : tinted ? Microsoft.UI.Colors.White : Ui.Brush(Ui.IsMinimal ? Ui.P.Text : Ui.P.TextStrong).Color;
        var text = clayPalette != null
            ? ArtistThemes.Color(clayPalette.Text)
            : Ui.Brush(tinted ? (Ui.IsMinimal ? MinimalVisuals.TintedText : ThemePalette.Classic.Text) : Ui.P.Text).Color;

        if (SocialPageOpen && profileTint != null)
            white = text = profileLight ? Microsoft.UI.Colors.Black : Microsoft.UI.Colors.White;
        var sideDark = tinted && ThemeStartup.Light ? Themes.Get(ThemeStartup.Theme, "dark") : null;
        var sidePalette = Ui.IsClay ? ClayVisuals.EffectivePalette(tinted) : sideDark ?? Ui.P;
        if (Ui.IsMinimal)
        {
            var accentPalette = tinted ? MinimalVisuals.Dark : Ui.P;
            var outline = ArtistThemes.Color(tinted ? MinimalVisuals.TintedOutline : Ui.P.GlassBorder);
            panelMuted.Color = ArtistThemes.Color(tint.Muted);
            panelHairline.Color = playerHairline.Color = ArtistThemes.Color(tinted ? MinimalVisuals.TintedLine : Ui.P.Line);
            topbarControlBorder.Color = sidePanelButtonBorder.Color = outline;
            minimalPressedOutline.Color = ArtistThemes.Color(tinted ? MinimalVisuals.TintedText : Ui.P.GlassBorder);
            queueAccent.Color = ArtistThemes.Color(accentPalette.Accent);
            queueFocus.Color = ArtistThemes.Color(accentPalette.Focus);
            queueDragSurface.Color = ArtistThemes.Color(accentPalette.Raised);
        }
        else
        {
        panelMuted.Color = ArtistThemes.Color(Ui.IsClay ? sidePalette.PanelMuted : sideDark != null ? ThemePalette.Classic.PanelMuted : PanelMutedColor);
        panelHairline.Color = ArtistThemes.Color(Ui.IsClay ? sidePalette.GlassBorder : sideDark != null ? "#FFFFFF1F" : Ui.CustomPalette && Ui.IsLiquid ? Ui.P.GlassBorder : ThemePalette.WithAlpha(Ui.P.Overlay, 0x1F));
        playerHairline.Color = ArtistThemes.Color(Ui.IsClay ? sidePalette.GlassBorder : sideDark != null ? "#FFFFFF2E" : Ui.CustomPalette && Ui.IsLiquid ? Ui.P.GlassBorder : ThemePalette.WithAlpha(Ui.P.Overlay, 0x2E));
        sidePanelButtonBg.Color = ArtistThemes.Color(Ui.IsClay ? sidePalette.Raised : sideDark != null ? "#FFFFFF12" : ThemePalette.WithAlpha(Ui.P.Overlay, 0x0B));
        sidePanelButtonHover.Color = ArtistThemes.Color(Ui.IsClay ? ClayVisuals.EffectiveTokens(tinted).Raised : sideDark != null ? "#FFFFFF20" : ThemePalette.WithAlpha(Ui.P.Overlay, 0x16));
        sidePanelButtonPressed.Color = ArtistThemes.Color(Ui.IsClay ? ClayVisuals.PressedHex(sidePalette.Raised, tinted) : sideDark != null ? "#FFFFFF2B" : ThemePalette.WithAlpha(Ui.P.Overlay, 0x20));
        sidePanelButtonBorder.Color = ArtistThemes.Color(Ui.IsClay ? sidePalette.GlassBorder : sideDark != null ? "#FFFFFF24" : ThemePalette.WithAlpha(Ui.P.Overlay, Ui.P.Overlay != "#FFFFFF" ? (byte)0x1A : (byte)0x10));
        topbarControlBorder.Color = ArtistThemes.Color(Ui.IsClay ? sidePalette.GlassBorder : tint.Edge);
        if (Ui.IsClay)
        {
            updateClayFrame?.Invoke(tinted);
            ApplyTopBarStyle();
            RefreshClayNavigation(tinted);
            if (AlbumSurfacePage || ArtistSurfacePage) ApplyPageTrackStyle();
            foreach (var repaint in clayTintRepaints.ToArray()) repaint();
            if (playerPill != null) playerPill.Background = PlaybackBackground(playerGlass);
            if (sidePanel != null) sidePanel.Background = SidePanelBackground();
        }
        queueHover.Color = ArtistThemes.Color(ThemePalette.WithAlpha(sidePalette.Overlay, 0x0F));
        queuePressed.Color = ArtistThemes.Color(ThemePalette.WithAlpha(sidePalette.Overlay, 0x17));
        queueSelected.Color = ArtistThemes.Color(ThemePalette.WithAlpha(sidePalette.Accent, 0x1C));
        queueSelectedHover.Color = ArtistThemes.Color(ThemePalette.WithAlpha(sidePalette.Accent, 0x26));
        queueSelectedPressed.Color = ArtistThemes.Color(ThemePalette.WithAlpha(sidePalette.Accent, 0x33));
        queueAccent.Color = ArtistThemes.Color(sidePalette.Accent);
        queueDragSurface.Color = ArtistThemes.Color(sidePalette.DragSurface);
        queueFocus.Color = ArtistThemes.Color(sidePalette.FocusSoft);
        }
        if (profileTint != null && clayPalette == null)
        {
            panelMuted.Color = ArtistThemes.Color(profileTint.Muted);
            panelHairline.Color = playerHairline.Color = topbarControlBorder.Color =
                ArtistThemes.Color(profileLight ? "#00000022" : "#FFFFFF20");
        }
        StateBrushes.Refresh();
        UpdateLyricsWordColors();

        var background = ArtistThemes.Color(tint.Background);
        var surface = ArtistThemes.Color(tint.Surface);
        var darkPlayerBase = sideDark != null ? ArtistThemes.Color(Ui.IsClay ? sideDark.PlayerGlass : ThemePalette.Classic.PlayerGlass) : NeutralPlayerGlass;
        frameTintEnd = new(background, surface, ArtistThemes.Color(clayPalette?.TextMuted ?? tint.Muted), ArtistThemes.Color(Ui.IsMinimal && tinted ? MinimalVisuals.TintedLine : tint.Edge),
            tinted ? surface : ArtistThemes.Color(Ui.IsClay ? Ui.P.Raised : ThemePalette.WithAlpha(Ui.P.Overlay, 0x0C)),
            tinted ? background : NeutralSidebarGlass,
            profileTint != null || Ui.IsMinimal ? surface : tinted ? ArtistThemes.Mix(darkPlayerBase, background, .70) : NeutralPlayerGlass,
            white, text);
        frameTintStart = new(frameBackground.Color, frameSurface.Color, frameMuted.Color, frameEdge.Color,
            frameSelection.Color, sidebarGlass?.TintColor ?? sidebarSolid.Color, playerGlass.TintColor,
            frameWhite.Color, frameText.Color);
        frameTintStarted = Stopwatch.GetTimestamp();
        if (!PageEffects || frameTintStart == frameTintEnd)
        {
            EndFrameTint();
            return;
        }
        if (!frameTintAnimating) CompositionTarget.Rendering += AnimateFrameTint;
        frameTintAnimating = true;
    }

    private void AnimateFrameTint(object? sender, object args)
    {
        double progress = (Stopwatch.GetTimestamp() - frameTintStarted) * 1000.0 / (240.0 * Stopwatch.Frequency);
        if (progress >= 1 || !PageEffects) { EndFrameTint(); return; }
        // Invert the x component of cubic-bezier(.2, 0, .2, 1) before evaluating y.
        double low = 0, high = 1;
        for (int i = 0; i < 22; i++)
        {
            double t = (low + high) / 2, u = 1 - t;
            if (.6 * u * t + t * t * t < progress) low = t; else high = t;
        }
        double parameter = (low + high) / 2;
        double weight = parameter * parameter * (3 - 2 * parameter);
        Color Blend(Color start, Color end)
        {
            byte Channel(byte a, byte b) => (byte)Math.Floor(a + (b - a) * weight + .5);
            return Color.FromArgb(Channel(start.A, end.A), Channel(start.R, end.R),
                Channel(start.G, end.G), Channel(start.B, end.B));
        }
        ApplyFrameColors(new(
            Blend(frameTintStart.Background, frameTintEnd.Background),
            Blend(frameTintStart.Surface, frameTintEnd.Surface),
            Blend(frameTintStart.Muted, frameTintEnd.Muted),
            Blend(frameTintStart.Edge, frameTintEnd.Edge),
            Blend(frameTintStart.Selection, frameTintEnd.Selection),
            Blend(frameTintStart.Sidebar, frameTintEnd.Sidebar),
            Blend(frameTintStart.Player, frameTintEnd.Player),
            Blend(frameTintStart.White, frameTintEnd.White),
            Blend(frameTintStart.Text, frameTintEnd.Text)));
    }

    private void EndFrameTint()
    {
        if (frameTintAnimating) CompositionTarget.Rendering -= AnimateFrameTint;
        frameTintAnimating = false;
        ApplyFrameColors(frameTintEnd);
    }

    private void ApplyFrameColors(FrameColors colors)
    {
        frameBackground.Color = colors.Background;
        frameSurface.Color = colors.Surface;
        frameMuted.Color = colors.Muted;
        frameEdge.Color = colors.Edge;
        frameSelection.Color = colors.Selection;
        frameWhite.Color = colors.White;
        frameText.Color = colors.Text;
        UpdateLyricsWordColors();
        bool tinted = frameTintTarget?.Tinted == true;
        Color overlay = profileLight ? Microsoft.UI.Colors.Black : tinted ? Microsoft.UI.Colors.White : ArtistThemes.Color(Ui.P.Overlay);
        frameSurfaceHover.Color = ArtistThemes.Mix(colors.Surface, overlay, .08);
        frameSurfacePressed.Color = ArtistThemes.Mix(colors.Surface, overlay, .14);
        frameEdgeHover.Color = ArtistThemes.Mix(colors.Edge, overlay, .18);
        topbarFocusBorder.Color = tinted ? (Ui.IsClay ? ArtistThemes.Color(ClayVisuals.EffectivePalette(true).Focus) : colors.White) : ArtistThemes.Color(Ui.P.Focus);
        if (Ui.IsMinimal)
        {
            var raised = ArtistThemes.Color(Ui.P.Raised);
            frameSurfaceHover.Color = tinted ? ArtistThemes.Mix(colors.Surface, overlay, .08) : raised;
            frameSurfacePressed.Color = tinted ? ArtistThemes.Mix(colors.Surface, overlay, .14) : raised;
            topbarFocusBorder.Color = ArtistThemes.Color(tinted ? MinimalVisuals.Dark.Focus : Ui.P.Focus);
            sidePanelButtonBg.Color = Microsoft.UI.Colors.Transparent;
            sidePanelButtonHover.Color = queueHover.Color = queueSelectedHover.Color = frameSurfaceHover.Color;
            sidePanelButtonPressed.Color = queuePressed.Color = queueSelectedPressed.Color = frameSurfacePressed.Color;
            queueSelected.Color = Microsoft.UI.Colors.Transparent;
        }
        if (sidebarGlass != null) sidebarGlass.TintColor = sidebarGlass.FallbackColor = colors.Sidebar;
        sidebarSolid.Color = colors.Sidebar;
        sidebarArtistGlass.TintColor = sidebarArtistGlass.FallbackColor = colors.Sidebar;
        playbackFallback.Color = colors.Player;
        playerGlass.TintColor = playerGlass.FallbackColor = colors.Player;
        sidePanelGlass.TintColor = sidePanelGlass.FallbackColor = colors.Player;
        StateBrushes.Refresh();
    }

    private Button topbarBack = null!;
    private Button topbarImport = null!;
    private Button topbarAvatar = null!;
    private Grid topbarShortcut = null!;
    private Border? topbarScrollBackdrop;
    private StackPanel? topbarArtistMini;
    private Button? topbarArtistPlay;
    private TextBlock? topbarArtistName;
    private readonly SolidColorBrush topbarScrollFill = new(ArtistThemes.Color("#EC1C1E21"));
    private readonly SolidColorBrush topbarArtistPlayInk = new(ArtistThemes.Color("#101012"));
    private readonly SolidColorBrush topbarGlassFill = new();
    private readonly SolidColorBrush topbarGlassHover = new();
    private readonly SolidColorBrush topbarGlassPressed = new();
    private readonly SolidColorBrush topbarGlassBorder = Ui.Brush("#FFFFFF3D");
    private readonly SolidColorBrush topbarGlassPlaceholder = Ui.Brush("#FFFFFFD6");
    private bool topbarArtistScrolled;

    private void UpdateTopBarGlassColors(ArtistThemeColors? theme = null)
    {
        theme ??= artistTheme;
        var deep = ArtistThemes.Color(profileTint?.Edge ?? (theme ?? PendingArtistTheme).Deep);
        var baseColor = ArtistThemes.Color(profileTint?.Background ?? (theme ?? PendingArtistTheme).Base);
        var ink = ArtistThemes.Mix(deep, ArtistThemes.Color("#0C0D10"), .55);
        // Dark frosted glass guarantees >= 4.5:1 contrast even over bright white regions of artist photography.
        topbarGlassFill.Color = profileLight ? Color.FromArgb(0xD8, 255, 255, 255) : Color.FromArgb(0x96, ink.R, ink.G, ink.B);
        topbarGlassPlaceholder.Color = ArtistThemes.Color(profileLight ? "#3D4148" : "#FFFFFFD6");
        topbarGlassHover.Color = profileLight ? Microsoft.UI.Colors.White : Color.FromArgb(0xB8, ink.R, ink.G, ink.B);
        topbarGlassPressed.Color = profileLight ? ArtistThemes.Color("#DFE0E4") : Color.FromArgb(0xC8, ink.R, ink.G, ink.B);
        topbarScrollGlass.TintColor = topbarScrollGlass.FallbackColor = baseColor;
        topbarScrollFill.Color = Color.FromArgb(0xFF, baseColor.R, baseColor.G, baseColor.B);
        topbarArtistPlayInk.Color = profileLight ? ArtistThemes.Color("#14161a") : deep;
        if (Ui.IsClay && topbarScrollBackdrop != null && BannerTopBar)
            topbarScrollBackdrop.Background = Ui.Brush(ClayVisuals.ActiveTint?.Slab ?? (theme ?? PendingArtistTheme).Base);
        StateBrushes.Refresh();
    }

    private void UpdateTopBarScrollState(bool scrolled)
    {
        var heading = SocialPageOpen ? profileHeading : model.Heading;
        bool show = SocialPageOpen ? profileTint != null && profileScrolled && heading.Length > 0 :
            ArtistSurfacePage && model.Page == "artist" && scrolled && !string.IsNullOrWhiteSpace(heading);
        if (topbarArtistPlay != null) topbarArtistPlay.Visibility = SocialPageOpen && !profileCanPlay ? Visibility.Collapsed : Visibility.Visible;
        if (topbarArtistName != null && show)
        {
            topbarArtistName.Text = heading;
            topbarArtistName.Foreground = frameText;
            if (topbarArtistPlay != null)
            {
                topbarArtistPlay.IsEnabled = SocialPageOpen ? profileCanPlay : model.Songs.Count > 0;
                AutomationProperties.SetName(topbarArtistPlay, "Reproducir " + heading);
            }
        }
        if (topbarScrollBackdrop != null && !Ui.IsMinimal)
        {
            Ui.SetOpacity(topbarScrollBackdrop, show ? 1 : 0, PageEffects ? 180 : 0);
        }
        if (topbarArtistScrolled == show) return;
        topbarArtistScrolled = show;
        if (topbarArtistMini != null)
        {
            if (!Ui.IsMinimal && MotionUi.RichMotion)
                MotionUi.SetVisible(topbarArtistMini, show, durationMs: show ? 180 : 130, scaleFrom: 0.94f);
            else
                topbarArtistMini.Visibility = show ? Visibility.Visible : Visibility.Collapsed;
        }
        LayoutTopBarShortcut();
    }

    private void LayoutTopBarShortcut()
    {
        if (topbarShortcut == null) return;
        bool compact = root.ActualWidth < 1100;
        double inset = compact ? (Ui.IsMinimal ? 32 : 24) : root.ActualWidth >= 1400 ? 48 : 36;
        int backOffset = topbarBack?.Visibility == Visibility.Visible ? 54 : 0;
        int miniOffset = topbarArtistScrolled && topbarArtistMini?.Visibility == Visibility.Visible ? 240 : 0;
        double available = Ui.IsMinimal && pageScroll?.ActualWidth > 0 ? pageScroll.ActualWidth : root.ActualWidth - (compact ? 210 : 244);
        topbarShortcut.Width = Math.Clamp(available - 2 * inset - (root.ActualWidth < 900 ? 225 : 290) - backOffset - miniOffset, Ui.IsMinimal ? 64 : 120, 275);
    }

    // Local album filter: a new box on every build, so its overrides are fixed before it is shown and keep
    // pointing at the frame brushes, whose colours already follow the album tint.
    private void StyleTintedSearchBox(TextBox input)
    {
        if (Ui.IsMinimal)
        {
            StateBrushes.Register(input, SearchBoxStateKeys);
            Appearance.SetStyle(input, () => ApplySearchBoxStyle(input), preserveTemplate: true);
            return;
        }
        if (Ui.IsClay)
        {
            ClayVisuals.StyleInput(input, tinted: true);
            RegisterClayTintRepaint(input, () => ClayVisuals.StyleInput(input, tinted: true));
            return;
        }
        var borderBrush = Ui.IsClay ? Ui.Brush(ClayVisuals.DarkPalette.GlassBorder) : frameEdge;
        var hoverBorder = Ui.IsClay ? borderBrush : frameEdgeHover;
        StateBrushes.Register(input, SearchBoxStateKeys)
            .Follow(frameSurfaceHover, "TextControlBackgroundPointerOver")
            .Follow(frameSurface, "TextControlBackgroundFocused")
            .Follow(hoverBorder, "TextControlBorderBrushPointerOver")
            .Follow(topbarFocusBorder, "TextControlBorderBrushFocused")
            .Follow(frameWhite, "TextControlForegroundPointerOver", "TextControlForegroundFocused")
            .Follow(frameMuted, "TextControlPlaceholderForegroundPointerOver", "TextControlPlaceholderForegroundFocused");
        Appearance.SetStyle(input, () => {
            if (Ui.IsClay) input.CornerRadius = new(22);
            input.Background = frameSurface;
            input.BorderBrush = borderBrush;
            input.Foreground = frameWhite;
            input.PlaceholderForeground = frameMuted;
            if (Ui.IsClay) ClayVisuals.StyleFocus(input, tinted: true);
        }, preserveTemplate: true);
    }

    private static readonly string[] SearchBoxStateKeys = [
        "TextControlBackgroundPointerOver", "TextControlBackgroundFocused",
        "TextControlBorderBrushPointerOver", "TextControlBorderBrushFocused",
        "TextControlForegroundPointerOver", "TextControlForegroundFocused",
        "TextControlPlaceholderForegroundPointerOver", "TextControlPlaceholderForegroundFocused"];
    private static readonly string[] TopBarButtonStateKeys = [
        "ButtonBackgroundPointerOver", "ButtonBackgroundPressed",
        "ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed",
        "ButtonForegroundPointerOver", "ButtonForegroundPressed"];

    // The search box and top bar buttons live as long as the window and are often under the pointer or focused
    // when the page changes, so their state overrides are registered once (StyleTopBar) and only recoloured here.
    private void ApplySearchBoxStyle(TextBox input)
    {
        if (Ui.IsClay) { ClayVisuals.StyleInput(input, FrameTinted); return; }
        input.CornerRadius = new(Ui.IsMinimal ? MinimalVisuals.ControlRadius : Ui.IsClay ? 22 : 12);
        input.BorderThickness = new(1);
        bool glass = TopBarGlass;
        bool tinted = frameTintTarget?.Tinted == true;
        var restBorder = Ui.IsMinimal || Ui.IsClay ? topbarControlBorder : frameEdge;
        input.Background = Ui.IsMinimal ? frameBackground : glass ? topbarGlassFill : frameSurface;
        input.BorderBrush = glass ? topbarGlassBorder : restBorder;
        input.Foreground = frameWhite;
        input.PlaceholderForeground = glass ? topbarGlassPlaceholder : frameMuted;
        StateBrushes.Of(input)?
            .Follow(glass ? topbarGlassHover : frameSurfaceHover, "TextControlBackgroundPointerOver")
            .Follow(input.Background is SolidColorBrush solid ? solid : frameSurface, "TextControlBackgroundFocused")
            .Follow(glass ? topbarGlassBorder : (Ui.IsMinimal || Ui.IsClay ? topbarControlBorder : frameEdgeHover), "TextControlBorderBrushPointerOver")
            .Follow(glass ? frameWhite : topbarFocusBorder, "TextControlBorderBrushFocused")
            .Follow(frameWhite, "TextControlForegroundPointerOver", "TextControlForegroundFocused")
            .Follow(glass ? topbarGlassPlaceholder : frameMuted, "TextControlPlaceholderForegroundPointerOver", "TextControlPlaceholderForegroundFocused");
        if (Ui.IsMinimal) MinimalVisuals.Focus(input, color: topbarFocusBorder);
        else if (glass) ArtistFocus(input);
        else if (Ui.IsClay) ClayVisuals.StyleFocus(input, tinted);
        else ClearAlbumFocus(input);
    }

    private void ApplyTopBarButtonStyle(Button button)
    {
        bool settingsSelected = button == topbarAvatar && model.Page == "settings";
        if (button == topbarAvatar)
            AutomationProperties.SetItemStatus(button, settingsSelected ? I18n.T("settings.personalization.selectedState") : "");
        if (Ui.IsMinimal)
        {
            MinimalVisuals.Outline(button, selected: settingsSelected,
                border: settingsSelected ? queueAccent : topbarControlBorder, foreground: frameText,
                hover: frameSurfaceHover, press: frameSurfacePressed, pressedBorder: minimalPressedOutline, focus: topbarFocusBorder);
            return;
        }
        if (Ui.IsClay)
        {
            ClayVisuals.StyleButton(button, FrameTinted, selected: settingsSelected);
            if (button.Content is FrameworkElement content)
            {
                Ui.Tint(content, button.Foreground);
                if (content is StackPanel stack)
                    foreach (var label in stack.Children.OfType<TextBlock>()) label.Foreground = button.Foreground;
            }
            return;
        }
        button.CornerRadius = new(button == socialEntry ? 19 : button == topbarAvatar ? 18 : button == topbarBack ? 22 : Ui.IsClay ? 19 : 12);
        button.BorderThickness = new(1);
        bool glass = TopBarGlass;
        bool tinted = frameTintTarget?.Tinted == true;
        var restBorder = Ui.IsClay ? topbarControlBorder : frameEdge;
        button.Background = glass ? topbarGlassFill : settingsSelected ? frameSelection : frameSurface;
        button.BorderBrush = glass ? topbarGlassBorder : settingsSelected ? queueAccent : restBorder;
        button.Foreground = frameWhite;
        StateBrushes.Of(button)?
            .Follow(glass ? topbarGlassHover : frameSurfaceHover, "ButtonBackgroundPointerOver")
            .Follow(glass ? topbarGlassPressed : frameSurfacePressed, "ButtonBackgroundPressed")
            .Follow(glass ? topbarGlassBorder : (Ui.IsClay ? topbarControlBorder : frameEdgeHover), "ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed")
            .Follow(frameWhite, "ButtonForegroundPointerOver", "ButtonForegroundPressed");
        if (glass) ArtistFocus(button);
        else if (Ui.IsClay) ClayVisuals.StyleFocus(button, tinted);
        else ClearAlbumFocus(button);
    }

    private void ApplyTopBarStyle()
    {
        bool tinted = FrameTinted;
        UpdateClayTopbarChrome(tinted);
        if (Ui.IsClay)
        {
            var mutedBrush = Ui.Brush(ClayVisuals.EffectivePalette(tinted).TextMuted);
            if (topbarSearchIcon != null) Ui.Tint(topbarSearchIcon, mutedBrush);
            if (clearSearchButton?.Content is FrameworkElement clearIcon) Ui.Tint(clearIcon, mutedBrush);
        }
        if (search != null) ApplySearchBoxStyle(search);
        if (topbarImport != null) ApplyTopBarButtonStyle(topbarImport);
        if (topbarAvatar != null) ApplyTopBarButtonStyle(topbarAvatar);
        if (socialEntry != null) ApplyTopBarButtonStyle(socialEntry);
        if (topbarBack != null) ApplyTopBarButtonStyle(topbarBack);
    }

    private void UpdateTopBar()
    {
        if (topbarBack == null) return;
        topbarBack.Visibility = BannerTopBar ? Visibility.Visible : Visibility.Collapsed;
        AutomationProperties.SetName(topbarBack, SocialPageOpen ? I18n.T("common.back") : I18n.T("common.backTo", ("label", I18n.T("nav.search"))));
        LayoutTopBarShortcut();
        ApplyTopBarStyle();
    }

    private void StyleTopBar(TextBox input, Button import, Button avatar, Button back, Button friends)
    {
        topbarImport = import; topbarAvatar = avatar; topbarBack = back;
        if (!Ui.IsClay)
        {
            StateBrushes.Register(input, SearchBoxStateKeys);
            foreach (var button in new[] { import, avatar, back, friends }) StateBrushes.Register(button, TopBarButtonStateKeys);
        }
        UpdateTopBarGlassColors();
        Appearance.SetStyle(input, () => ApplySearchBoxStyle(input), preserveTemplate: true);
        foreach (var button in new[] { import, avatar, back, friends })
            Appearance.SetStyle(button, () => ApplyTopBarButtonStyle(button));
    }
}
