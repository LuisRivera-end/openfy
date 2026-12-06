using System.ComponentModel;
using System.Numerics;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Data;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Openfy.Windows.Services;
using Openfy.Windows.ViewModels;
using Openfy.Core;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    private const double PlayerHeight = 72, PlayerMaxWidth = 880, PlayerMargin = 16, PlayerInset = PlayerHeight + PlayerMargin * 2;
    private static double ActivePlayerHeight => Ui.IsClay ? 78 : PlayerHeight;
    private static double ActivePlayerInset => ActivePlayerHeight + PlayerMargin * 2;
    private const double EmptyPlayerHeight = 64, EmptyPlayerWidth = 112;
    private readonly Border playerPill;
    private ClayVisuals.ShadowBinding? playerPillShadow;
    private Border? playerPillHighlight;

    private static readonly Lazy<ControlTemplate> modeSegmentTemplate = new(() => (ControlTemplate)XamlReader.Load("""
        <ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TargetType="RadioButton">
            <Border Background="{TemplateBinding Background}"
                    BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}"
                    CornerRadius="{TemplateBinding CornerRadius}"
                    Padding="{TemplateBinding Padding}">
                <ContentPresenter Content="{TemplateBinding Content}"
                                  HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"
                                  VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>
            </Border>
        </ControlTemplate>
        """));

    private Border PlayerBar(Grid main)
    {
        bool minimal = Ui.IsMinimal;
        var bar = new Border {
            Height = EmptyPlayerHeight, MaxWidth = PlayerMaxWidth, Width = EmptyPlayerWidth, BorderThickness = new(1),
            Margin = new(PlayerMargin, 0, PlayerMargin, PlayerMargin),
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Bottom
        };
        Appearance.SetStyle(bar, () => {
            bar.Background = PlaybackBackground(playerGlass);
            bar.BorderBrush = Ui.IsClay ? null : playerHairline;
            if (Ui.IsClay) bar.BorderThickness = new(0);
        });
        if (minimal)
        {
            bar.Height = PlayerHeight;
            bar.Width = double.NaN;
            bar.MaxWidth = double.PositiveInfinity;
            bar.Margin = new(0);
            bar.HorizontalAlignment = HorizontalAlignment.Stretch;
            MinimalVisuals.Hairline(bar, px => bar.BorderThickness = new(0, px, 0, 0));
        }
        var layout = new Grid { ColumnSpacing = 20 };
        layout.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        layout.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        layout.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        var pillSpecular = new Border { IsHitTestVisible = false, Tag = ClayVisuals.KeepGeometryTag };
        if (Ui.IsClay)
        {
            pillSpecular.BorderThickness = new(1);
            pillSpecular.BorderBrush = ClayVisuals.HighlightBorder(AlbumSurfacePage || ArtistSurfacePage);
            playerPillHighlight = pillSpecular;
        }
        var barContent = new Grid { Children = { layout, pillSpecular } };
        bar.Child = barContent;
        if (!minimal && !Ui.IsClay) MotionSpecular.Attach(bar, pillSpecular, cornerRadius: 36f, radius: 220f, peakAlpha: 0x26);

        var now = new Grid { ColumnSpacing = 12, VerticalAlignment = VerticalAlignment.Center };
        now.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        now.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        var emptyPictureStart = new GradientStop { Color = Ui.Brush(Ui.CustomPalette ? Ui.P.Raised : "#28483E").Color, Offset = 0 };
        var emptyPictureEnd = new GradientStop { Color = Ui.Brush(Ui.CustomPalette ? Ui.P.Tile : "#151B23").Color, Offset = 1 };
        var picture = new Grid { Background = new LinearGradientBrush { StartPoint = new(0, 0), EndPoint = new(1, 1), GradientStops = { emptyPictureStart, emptyPictureEnd } } };
        if (minimal) picture.Background = Ui.Brush(Ui.P.ArtworkFallback);
        var fallback = Ui.Icon("music", 20); Ui.Tint(fallback, frameMuted); picture.Children.Add(fallback); picture.Children.Add(cover);
        var artwork = new Border { Child = picture, IsHitTestVisible = false };
        now.Children.Add(artwork);
        var copy = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        var title = PlayerControls.SingleLine("", 14, true); title.Foreground = minimal ? frameText : frameWhite; title.IsHitTestVisible = false;
        Ui.Bind(title, TextBlock.TextProperty, model, nameof(model.Title)); copy.Children.Add(title);
        var artist = NewArtistLink(12, Ui.P.TextMuted); artist.SetPageForeground(frameMuted); copy.Children.Add(artist);
        void UpdateArtist() => artist.Set(model.Artist, ArtistTarget(model.Current));
        Grid.SetColumn(copy, 1); now.Children.Add(copy);
        // The open button lies underneath the cover and title (which ignore hits) so the artist link can sit on top of it.
        var open = Ui.Button("", () => openPlayer("fullscreen"), "Abrir reproductor ampliado");
        var transparent = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x00));
        open.Padding = new Thickness(0); open.MinHeight = 0; open.Background = transparent; open.BorderThickness = new Thickness(0);
        foreach (string state in Ui.IsMinimal ? new[] { "PointerOver", "Pressed", "Disabled" } : new[] { "PointerOver", "Pressed" }) open.Resources["ButtonBackground" + state] = transparent;
        open.HorizontalAlignment = HorizontalAlignment.Stretch; open.VerticalAlignment = VerticalAlignment.Stretch;
        var nowHost = new Grid { Children = { open, now } };
        var seek = PlayerControls.Seek(model);
        var display = new Grid { Children = { nowHost } };
        var updateTimelineBrushes = minimal ? StyleDockedTimeline(barContent, seek) : StylePlayerTimeline(display, nowHost, seek);
        TextBlock? dockedTime = null;
        if (minimal)
        {
            var time = dockedTime = PlayerControls.Time(TextAlignment.Right);
            time.Foreground = frameMuted;
            time.Text = model.PositionText + " / " + model.DurationText;
            time.Margin = new(8, 0, 8, 0);
            time.VerticalAlignment = VerticalAlignment.Center;
            time.HorizontalAlignment = HorizontalAlignment.Right;
            time.IsHitTestVisible = false;

        }

        Button Control(string icon, string label, Action action, double glyphSize = 18)
        {
            var button = Ui.IconButton(icon, label, action, 40);
            button.Foreground = frameWhite;
            if (!minimal)
            {
                button.Resources["ButtonBackgroundPointerOver"] = queueHover;
                button.Resources["ButtonBackgroundPressed"] = queuePressed;
                button.Resources["ButtonForegroundPointerOver"] = frameWhite;
                button.Resources["ButtonForegroundPressed"] = frameWhite;
            }
            if (minimal)
            {
                button.Foreground = frameText;
                MinimalVisuals.ButtonStates(button, frameSurfaceHover, frameSurfacePressed, text: frameText);
                MinimalVisuals.Focus(button, color: topbarFocusBorder);
            }
            Ui.SetIcon(button, icon, glyphSize);
            return button;
        }
        int pendingTrackSlideDir = 0;
        string? lastTrackKey = model.Current == null ? null : model.Current.Entry.Source + ":" + (model.Current.Entry.TrackId ?? model.Current.Entry.Song?.VideoId);
        void Previous() { pendingTrackSlideDir = -1; _ = model.RunAsync(() => model.AdvanceAsync(-1)); }
        void Next() { pendingTrackSlideDir = 1; _ = model.RunAsync(() => model.AdvanceAsync(1)); }
        var transport = Ui.Row(); transport.Spacing = 4;
        transport.VerticalAlignment = VerticalAlignment.Center; transport.HorizontalAlignment = HorizontalAlignment.Center;
        var shuffle = Control("shuffle", "Reproducción aleatoria", model.Shuffle, 17);
        var previous = Control("previous", "Canción anterior", Previous, 21);
        var play = Control("play", "Reproducir", () => _ = model.RunAsync(model.ToggleAsync), 26);
        const float EmptyPlaySize = 36, ClayPlaySize = 44;
        if (Ui.IsClay) play.Width = play.Height = play.MinWidth = play.MinHeight = EmptyPlaySize;
        var playStates = Ui.IsClay ? null : StateBrushes.Register(play, "ButtonBackgroundDisabled");
        var emptyPlayBackground = Ui.Brush(Ui.P.Text);
        var emptyPlayDisabledColor = Ui.Brush(Ui.CustomPalette ? Ui.P.Raised : Ui.P.Text).Color;
        var emptyPlayInk = Ui.Brush(Ui.CustomPalette ? Ui.P.TextMuted : Ui.P.OnAccent);
        // The empty player's play button is disabled; themes give its disabled state their own quiet colours.
        if (Ui.CustomPalette && !Ui.IsClay) play.Resources["ButtonForegroundDisabled"] = emptyPlayInk;
        var next = Control("next", "Canción siguiente", Next, 21);
        var repeat = Control("repeat", "Repetición desactivada", model.CycleRepeat, 17);
        Grid? pebbleHost = Ui.IsClay
            ? ClayVisuals.WrapCardWithShadow(play, EmptyPlaySize / 2, isChrome: true, blurRadius: 16f, offsetY: 6f, pebble: true)
            : null;
        transport.Children.Add(shuffle);
        transport.Children.Add(previous);
        transport.Children.Add(pebbleHost is null ? play : pebbleHost);
        transport.Children.Add(next);
        transport.Children.Add(repeat);
        layout.Children.Add(transport);
        layout.Children.Add(display);

        var tools = Ui.Row(); tools.Spacing = 2; tools.VerticalAlignment = VerticalAlignment.Center; tools.HorizontalAlignment = HorizontalAlignment.Right;
        void ToggleLyrics() => _ = model.RunAsync(async () => {
            lyricsVisible = !lyricsVisible; queueVisible = false; model.LyricsVisible = lyricsVisible; BuildSide(); if (lyricsVisible && model.NeedsLyricsRefresh) await model.LoadLyricsAsync();
        });
        void ToggleQueue() { queueVisible = !queueVisible; lyricsVisible = false; model.LyricsVisible = false; BuildSide(); }
        toggleLyricsPanel = ToggleLyrics;
        toggleQueuePanel = ToggleQueue;
        var lyrics = Control("lyrics", "Letras", ToggleLyrics);
        var queue = Control("queue", "Cola de reproducción", ToggleQueue);

        bool syncingMode = false;
        var modeRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 2 };
        MotionSelectionPill? modeSelectionPill = null;
        FrameworkElement modeRowHost = !minimal && !Ui.IsClay
            ? MotionSelectionPill.Wrap(modeRow, out modeSelectionPill, ArtistThemes.Color(Ui.P.ChipSelected), cornerRadius: 14f)
            : modeRow;
        var modeSwitch = new Border
        {
            Child = modeRowHost,
            Padding = new(2),
            CornerRadius = new(minimal ? MinimalVisuals.ControlRadius : Ui.IsClay ? ClayVisuals.PillRadius : 17),
            BorderThickness = new(Ui.IsClay ? ClayVisuals.Rim : 1),
            VerticalAlignment = VerticalAlignment.Center,
            Margin = new(0, 0, 6, 0),
            Visibility = Visibility.Collapsed,
        };
        AutomationProperties.SetName(modeSwitch, I18n.T("player.playbackMode"));
        ToolTipService.SetToolTip(modeSwitch, I18n.T("player.playbackMode"));

        var songModeText = Ui.Text(I18n.T("player.modeSong"), 12);
        var videoModeText = Ui.Text(I18n.T("player.modeVideo"), 12);
        bool songModeHover = false, songModePress = false, videoModeHover = false, videoModePress = false;

        RadioButton CreateModeSegment(TextBlock label, string text, int positionInSet, bool targetVideo)
        {
            label.VerticalAlignment = VerticalAlignment.Center;
            label.TextWrapping = TextWrapping.NoWrap;
            var radio = new RadioButton
            {
                Template = modeSegmentTemplate.Value,
                Content = label,
                GroupName = "PlayerPlaybackMode",
                Height = 28,
                MinHeight = 28,
                MinWidth = 56,
                Padding = new(11, 0, 11, 0),
                CornerRadius = new(minimal ? MinimalVisuals.ControlRadius : Ui.IsClay ? ClayVisuals.PillRadius : 14),
                BorderThickness = new(1),
                VerticalAlignment = VerticalAlignment.Center,
                HorizontalContentAlignment = HorizontalAlignment.Center,
                VerticalContentAlignment = VerticalAlignment.Center,
                UseSystemFocusVisuals = true,
            };
            AutomationProperties.SetName(radio, text);
            AutomationProperties.SetPositionInSet(radio, positionInSet);
            AutomationProperties.SetSizeOfSet(radio, 2);
            ToolTipService.SetToolTip(radio, text);
            if (!minimal) MotionUi.AttachTactile(radio, TactileKind.Button);
            return radio;
        }

        var songModeRadio = CreateModeSegment(songModeText, I18n.T("player.modeSong"), 1, targetVideo: false);
        var videoModeRadio = CreateModeSegment(videoModeText, I18n.T("player.modeVideo"), 2, targetVideo: true);
        modeRow.Children.Add(songModeRadio);
        modeRow.Children.Add(videoModeRadio);

        void PaintModeSwitch(bool tinted)
        {
            var transparentBrush = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x00));
            if (Ui.IsClay)
            {
                var cp = ClayVisuals.EffectivePalette(tinted);
                var ct = ClayVisuals.EffectiveTokens(tinted);
                modeSwitch.Background = ClayVisuals.WellFill(tinted);
                modeSwitch.BorderBrush = Ui.Brush(ct.Boundary);
                modeSwitch.BorderThickness = new(ClayVisuals.Rim);

                void PaintClaySegment(RadioButton radio, TextBlock text, bool selected, bool hovered, bool pressed)
                {
                    ClayVisuals.StyleFocus(radio, tinted);
                    text.FontWeight = selected ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal;
                    radio.Opacity = radio.IsEnabled ? 1.0 : 0.6;
                    if (!radio.IsEnabled)
                    {
                        radio.Background = selected ? Ui.Brush(ThemePalette.WithAlpha(cp.ChipSelected, 0x55)) : transparentBrush;
                        radio.BorderBrush = transparentBrush;
                        radio.Foreground = text.Foreground = Ui.Brush(cp.TextMuted);
                        return;
                    }
                    if (selected)
                    {
                        radio.Background = pressed
                            ? ClayVisuals.WellFill(tinted, pressed: true, fill: cp.ChipSelected)
                            : ClayVisuals.MoldedFill(cp.ChipSelected, tinted);
                        radio.BorderBrush = Ui.Brush(ct.Boundary);
                        radio.Foreground = text.Foreground = Ui.Brush(cp.OnChipSelected);
                    }
                    else if (pressed)
                    {
                        radio.Background = ClayVisuals.WellFill(tinted, pressed: true);
                        radio.BorderBrush = Ui.Brush(ct.Boundary);
                        radio.Foreground = text.Foreground = Ui.Brush(cp.Text);
                    }
                    else if (hovered)
                    {
                        radio.Background = ClayVisuals.MoldedFill(cp.Surface, tinted);
                        radio.BorderBrush = Ui.Brush(cp.GlassBorder);
                        radio.Foreground = text.Foreground = Ui.Brush(cp.Text);
                    }
                    else
                    {
                        radio.Background = transparentBrush;
                        radio.BorderBrush = transparentBrush;
                        radio.Foreground = text.Foreground = Ui.Brush(cp.TextMuted);
                    }
                }
                PaintClaySegment(songModeRadio, songModeText, !model.VideoMode, songModeHover, songModePress);
                PaintClaySegment(videoModeRadio, videoModeText, model.VideoMode, videoModeHover, videoModePress);
                return;
            }

            if (minimal)
            {
                var mp = tinted ? MinimalVisuals.Dark : Ui.P;
                modeSwitch.Background = frameSurface;
                modeSwitch.BorderBrush = topbarControlBorder;
                modeSwitch.BorderThickness = new(1);

                void PaintMinimalSegment(RadioButton radio, TextBlock text, bool selected, bool hovered, bool pressed)
                {
                    MinimalVisuals.Focus(radio, color: topbarFocusBorder);
                    text.FontWeight = selected ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal;
                    radio.Opacity = radio.IsEnabled ? 1.0 : 0.6;
                    if (!radio.IsEnabled)
                    {
                        radio.Background = selected ? frameSurface : MinimalVisuals.Clear;
                        radio.BorderBrush = topbarControlBorder;
                        radio.Foreground = text.Foreground = frameMuted;
                        return;
                    }
                    if (selected)
                    {
                        string bgHex = pressed ? mp.AccentPressed : hovered ? mp.AccentHover : mp.Accent;
                        radio.Background = Ui.Brush(bgHex);
                        radio.BorderBrush = Ui.Brush(bgHex);
                        radio.Foreground = text.Foreground = Ui.Brush(mp.OnAccent);
                    }
                    else
                    {
                        radio.Background = pressed ? frameSurfacePressed : hovered ? frameSurfaceHover : MinimalVisuals.Clear;
                        radio.BorderBrush = pressed ? minimalPressedOutline : hovered ? topbarControlBorder : MinimalVisuals.Clear;
                        radio.Foreground = text.Foreground = hovered || pressed ? frameText : frameMuted;
                    }
                }
                PaintMinimalSegment(songModeRadio, songModeText, !model.VideoMode, songModeHover, songModePress);
                PaintMinimalSegment(videoModeRadio, videoModeText, model.VideoMode, videoModeHover, videoModePress);
                return;
            }

            var lp = tinted && ThemeStartup.Light ? Themes.Get(ThemeStartup.Theme, "dark") : Ui.P;
            var chipBg = ArtistThemes.Color(lp.ChipSelected);
            bool pillCovers = modeSelectionPill?.IsActive == true;
            modeSelectionPill?.SetColor(chipBg);
            modeSwitch.Background = frameSelection;
            modeSwitch.BorderBrush = playerHairline;
            modeSwitch.BorderThickness = new(1);

            void PaintLiquidSegment(RadioButton radio, TextBlock text, bool selected, bool hovered, bool pressed)
            {
                radio.FocusVisualPrimaryBrush = Ui.Brush(lp.Focus);
                radio.FocusVisualSecondaryBrush = Ui.Brush(lp.Bg);
                radio.FocusVisualPrimaryThickness = new(2);
                radio.FocusVisualSecondaryThickness = new(1);
                radio.FocusVisualMargin = new(1);
                text.FontWeight = selected ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal;
                radio.Opacity = radio.IsEnabled ? 1.0 : 0.6;
                if (!radio.IsEnabled)
                {
                    radio.Background = selected && !pillCovers ? Ui.Brush(ThemePalette.WithAlpha(lp.ChipSelected, 0x55)) : transparentBrush;
                    radio.BorderBrush = transparentBrush;
                    radio.Foreground = text.Foreground = frameMuted;
                    return;
                }
                if (selected)
                {
                    radio.Background = pillCovers ? transparentBrush : Ui.Brush(lp.ChipSelected);
                    radio.BorderBrush = transparentBrush;
                    radio.Foreground = text.Foreground = Ui.Brush(lp.OnChipSelected);
                }
                else
                {
                    radio.Background = pressed ? queuePressed : hovered ? queueHover : transparentBrush;
                    radio.BorderBrush = transparentBrush;
                    radio.Foreground = text.Foreground = hovered || pressed ? frameWhite : frameMuted;
                }
            }
            PaintLiquidSegment(songModeRadio, songModeText, !model.VideoMode, songModeHover, songModePress);
            PaintLiquidSegment(videoModeRadio, videoModeText, model.VideoMode, videoModeHover, videoModePress);
            if (modeSwitch.Visibility == Visibility.Visible)
                modeSelectionPill?.Select(model.VideoMode ? videoModeRadio : songModeRadio);
        }

        void UpdatePanels()
        {
            PaintModeSwitch(AlbumSurfacePage || ArtistSurfacePage);
            if (minimal)
            {
                foreach (var (button, selected) in new[] { (lyrics, lyricsVisible), (queue, queueVisible) })
                {
                    button.BorderThickness = new(selected ? 1 : 0);
                    button.BorderBrush = frameText;
                    MinimalVisuals.ButtonStates(button, frameSurfaceHover, frameSurfacePressed,
                        frameText, minimalPressedOutline, frameText);
                }
                return;
            }
            lyrics.Background = lyricsVisible ? frameSurface : Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x00));
            queue.Background = queueVisible ? frameSurface : Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x00));
            if (Ui.IsClay)
            {
                bool tinted = AlbumSurfacePage || ArtistSurfacePage;
                var clayMuted = Ui.Brush(ClayVisuals.EffectivePalette(tinted).TextMuted);
                var clayStrong = Ui.Brush(ClayVisuals.EffectivePalette(tinted).TextStrong);
                foreach (var (button, selected) in new[] { (lyrics, lyricsVisible), (queue, queueVisible) })
                {
                    ClayVisuals.StyleButton(button, tinted, selected: selected, flat: !selected);
                    if (!selected)
                    {
                        button.Foreground = clayMuted;
                        button.Resources["ButtonForegroundPointerOver"] = clayStrong;
                        button.Resources["ButtonForegroundPressed"] = clayStrong;
                    }
                    if (button.Content is FrameworkElement icon) Ui.Tint(icon, button.Foreground);
                }
            }
        }
        var expand = Control("expand", "Pantalla completa", () => openPlayer("fullscreen"));
        var more = Control("more", "Más opciones de reproducción", () => { });
        var volumeIcon = Control("volume", "Volumen", () => { });
        var volumePopup = PlayerControls.Volume(150); Ui.Bind(volumePopup, Slider.ValueProperty, model, nameof(model.Volume), BindingMode.TwoWay); AutomationProperties.SetName(volumePopup, "Volumen");
        var volumeFlyout = new Flyout { Content = volumePopup, Placement = Microsoft.UI.Xaml.Controls.Primitives.FlyoutPlacementMode.Top };
        volumeIcon.Flyout = volumeFlyout;
        Ui.OnRelease(volumeIcon, () => Ui.ReleaseTree(volumePopup));
        var menu = new MenuFlyout();
        MenuFlyoutItem Menu(string label, Action action) { var item = new MenuFlyoutItem { Text = label }; RoutedEventHandler handler = (_, _) => action(); item.Click += handler; Ui.OnRelease(bar, () => item.Click -= handler); menu.Items.Add(item); return item; }
        var menuLyrics = Menu("Letras", ToggleLyrics);
        var menuQueue = Menu("Cola de reproducción", ToggleQueue);
        Menu("Minirreproductor", () => openPlayer("mini")); Menu("Widget de escritorio", () => openPlayer("widget"));
        var menuShuffle = Menu("Reproducción aleatoria", model.Shuffle);
        var menuRepeat = Menu("Cambiar repetición", model.CycleRepeat);
        var menuPrevious = Menu("Canción anterior", Previous);
        var menuNext = Menu("Canción siguiente", Next);
        var menuVolume = Menu("Volumen", () => DispatcherQueue.TryEnqueue(() => volumeIcon.Flyout.ShowAt(more)));
        var menuExpand = Menu("Pantalla completa", () => openPlayer("fullscreen"));
        var menuModeSong = new ToggleMenuFlyoutItem { Text = I18n.T("player.modeSong") };
        var menuModeVideo = new ToggleMenuFlyoutItem { Text = I18n.T("player.modeVideo") };
        void SyncModeSwitch()
        {
            syncingMode = true;
            try
            {
                bool isVideo = model.VideoMode;
                songModeRadio.IsChecked = !isVideo;
                videoModeRadio.IsChecked = isVideo;
                songModeRadio.IsTabStop = !isVideo;
                videoModeRadio.IsTabStop = isVideo;
                menuModeSong.IsChecked = !isVideo;
                menuModeVideo.IsChecked = isVideo;
            }
            finally { syncingMode = false; }
            PaintModeSwitch(AlbumSurfacePage || ArtistSurfacePage);
        }
        void ChoosePlaybackMode(bool video)
        {
            if (model.Current == null) { SyncModeSwitch(); return; }
            if (model.VideoMode != video)
                _ = model.RunAsync(() => model.SetVideoModeAsync(video, openPlayer: video));
            else
                SyncModeSwitch();
        }
        RoutedEventHandler menuSongClick = (_, _) => ChoosePlaybackMode(false);
        RoutedEventHandler menuVideoClick = (_, _) => ChoosePlaybackMode(true);
        menuModeSong.Click += menuSongClick;
        menuModeVideo.Click += menuVideoClick;
        Ui.OnRelease(bar, () => { menuModeSong.Click -= menuSongClick; menuModeVideo.Click -= menuVideoClick; });
        menu.Items.Add(menuModeSong);
        menu.Items.Add(menuModeVideo);
        more.Flyout = menu;
        expand.ContextFlyout = menu;
        foreach (var control in new FrameworkElement[] { modeSwitch, lyrics, queue, volumeIcon, expand, more }) tools.Children.Add(control);
        Slider? dockedVolume = null;
        if (minimal)
        {
            dockedVolume = PlayerControls.Volume(88);
            Ui.Bind(dockedVolume, Slider.ValueProperty, model, nameof(model.Volume), BindingMode.TwoWay);
            AutomationProperties.SetName(dockedVolume, "Volumen");
            tools.Children.Insert(4, dockedVolume);
            tools.Children.Insert(0, dockedTime!);
        }
        Grid.SetColumn(tools, 2); layout.Children.Add(tools);

        void WireModeSegment(RadioButton radio, bool targetVideo, Action<bool> setHover, Action<bool> setPress)
        {
            PointerEventHandler entered = (_, _) => { setHover(true); PaintModeSwitch(AlbumSurfacePage || ArtistSurfacePage); };
            PointerEventHandler exited = (_, _) => { setHover(false); setPress(false); PaintModeSwitch(AlbumSurfacePage || ArtistSurfacePage); };
            PointerEventHandler pressed = (_, args) =>
            {
                if (args.Pointer.PointerDeviceType == Microsoft.UI.Input.PointerDeviceType.Mouse && !args.GetCurrentPoint(radio).Properties.IsLeftButtonPressed) return;
                setPress(true); PaintModeSwitch(AlbumSurfacePage || ArtistSurfacePage);
            };
            PointerEventHandler released = (_, _) => { setPress(false); PaintModeSwitch(AlbumSurfacePage || ArtistSurfacePage); };
            DependencyPropertyChangedEventHandler enabledChanged = (_, _) => PaintModeSwitch(AlbumSurfacePage || ArtistSurfacePage);
            RoutedEventHandler checkedHandler = (_, _) => { if (!syncingMode) ChoosePlaybackMode(targetVideo); };
            KeyEventHandler keyDown = (_, args) =>
            {
                if (args.Key is not (global::Windows.System.VirtualKey.Left or global::Windows.System.VirtualKey.Right or global::Windows.System.VirtualKey.Home or global::Windows.System.VirtualKey.End)) return;
                bool nextVideo = args.Key switch
                {
                    global::Windows.System.VirtualKey.Home => false,
                    global::Windows.System.VirtualKey.End => true,
                    _ => !model.VideoMode
                };
                args.Handled = true;
                var target = nextVideo ? videoModeRadio : songModeRadio;
                target.Focus(FocusState.Keyboard);
                ChoosePlaybackMode(nextVideo);
            };
            radio.PointerEntered += entered;
            radio.PointerExited += exited;
            radio.PointerCanceled += exited;
            radio.PointerCaptureLost += exited;
            radio.PointerPressed += pressed;
            radio.PointerReleased += released;
            radio.IsEnabledChanged += enabledChanged;
            radio.Checked += checkedHandler;
            radio.KeyDown += keyDown;
            Ui.OnRelease(radio, () =>
            {
                radio.PointerEntered -= entered;
                radio.PointerExited -= exited;
                radio.PointerCanceled -= exited;
                radio.PointerCaptureLost -= exited;
                radio.PointerPressed -= pressed;
                radio.PointerReleased -= released;
                radio.IsEnabledChanged -= enabledChanged;
                radio.Checked -= checkedHandler;
                radio.KeyDown -= keyDown;
            });
        }
        WireModeSegment(songModeRadio, false, v => songModeHover = v, v => songModePress = v);
        WireModeSegment(videoModeRadio, true, v => videoModeHover = v, v => videoModePress = v);

        bool hasPlayback = false, wasPillPlayback = false;
        double lastPillWidth = EmptyPlayerWidth, lastPillHeight = EmptyPlayerHeight;
        void LayoutPlayer()
        {
            double available = main.ActualWidth;
            if (available <= 0) return;
            bool modeEligible = model.VideoOptionAvailable;
            if (minimal)
            {
                bool compact = available < (modeEligible ? 880 : 780);
                bool inlineVolume = available >= 1050;
                layout.Margin = new(16, 0, 16, 0);
                layout.ColumnSpacing = compact ? 8 : 16;
                layout.ColumnDefinitions[0].Width = new(1, GridUnitType.Star);
                layout.ColumnDefinitions[1].Width = GridLength.Auto;
                layout.ColumnDefinitions[2].Width = new(1, GridUnitType.Star);
                Grid.SetColumn(display, 0);
                Grid.SetColumn(transport, 1);
                picture.Width = picture.Height = cover.Width = cover.Height = 44;
                artwork.CornerRadius = new(MinimalVisuals.PanelRadius);
                nowHost.Margin = new(0);
                copy.Visibility = available >= 590 ? Visibility.Visible : Visibility.Collapsed;
                shuffle.Visibility = repeat.Visibility = compact ? Visibility.Collapsed : Visibility.Visible;
                lyrics.Visibility = queue.Visibility = expand.Visibility = volumeIcon.Visibility = compact ? Visibility.Collapsed : Visibility.Visible;
                modeSwitch.Visibility = modeEligible && !compact ? Visibility.Visible : Visibility.Collapsed;
                more.Visibility = compact ? Visibility.Visible : Visibility.Collapsed;
                menuLyrics.Visibility = menuQueue.Visibility = menuVolume.Visibility = menuExpand.Visibility =
                    menuShuffle.Visibility = menuRepeat.Visibility = more.Visibility;
                menuModeSong.Visibility = menuModeVideo.Visibility = modeEligible && compact ? Visibility.Visible : Visibility.Collapsed;
                menuPrevious.Visibility = menuNext.Visibility = Visibility.Collapsed;
                dockedVolume!.Visibility = inlineVolume ? Visibility.Visible : Visibility.Collapsed;
                dockedTime!.Visibility = available >= 1240 ? Visibility.Visible : Visibility.Collapsed;
                seek.IsEnabled = model.Current != null;
                return;
            }
            double width = Math.Min(PlayerMaxWidth, Math.Max(0, available - PlayerMargin * 2));
            bool narrow = available < 900, compactTools = width < (modeEligible ? 640 : 480);
            bool showExpand = width >= 405, showVolume = width >= 350, showAdjacent = width >= 300;
            double targetHeight = hasPlayback ? ActivePlayerHeight : EmptyPlayerHeight;
            double targetWidth = hasPlayback ? width : Math.Min(EmptyPlayerWidth, width);
            bar.Height = targetHeight;
            bar.CornerRadius = new(Ui.IsClay ? ClayVisuals.ContainerRadius : targetHeight / 2);
            bar.Width = targetWidth;
            if (Ui.IsClay)
            {
                pillSpecular.CornerRadius = new(ClayVisuals.ContainerRadius);
                playerPillShadow?.Sync();
            }
            bar.Visibility = width >= (hasPlayback ? 172 : EmptyPlayerWidth) ? Visibility.Visible : Visibility.Collapsed;
            layout.Margin = hasPlayback ? new(12, 0, 14, 0) : new(10, 0, 10, 0);
            if (hasPlayback != wasPillPlayback && MotionUi.RichMotion && bar.ActualWidth > 0 && targetWidth > 0 && targetHeight > 0)
            {
                var barVisual = MotionUi.EnsureVisual(bar, MotionUi.GetOrCreate(bar), center: true);
                float sx = (float)Math.Clamp(lastPillWidth / targetWidth, 0.12, 3.0);
                float sy = (float)Math.Clamp(lastPillHeight / targetHeight, 0.5, 2.0);
                barVisual.Scale = new System.Numerics.Vector3(sx, sy, 1f);
                using var spring = MotionTokens.SpringResponsiveVector3(barVisual.Compositor, System.Numerics.Vector3.One);
                barVisual.StartAnimation("Scale", spring);
            }
            wasPillPlayback = hasPlayback;
            lastPillWidth = targetWidth;
            lastPillHeight = targetHeight;
            layout.ColumnSpacing = hasPlayback ? width < 350 ? 8 : 20 : 4;
            double artworkSize = hasPlayback ? 44 : 40;
            if (Ui.IsClay)
            {
                layout.ColumnDefinitions[0].Width = hasPlayback ? GridLength.Auto : new(artworkSize);
                layout.ColumnDefinitions[1].Width = hasPlayback ? new(1, GridUnitType.Star) : GridLength.Auto;
            }
            Grid.SetColumn(display, hasPlayback ? 1 : 0);
            Grid.SetColumn(transport, hasPlayback ? 0 : 1);
            nowHost.VerticalAlignment = hasPlayback ? VerticalAlignment.Top : VerticalAlignment.Center;
            nowHost.Margin = new(0, hasPlayback ? (Ui.IsClay ? 10 : 9) : 0, 0, 0);
            artwork.CornerRadius = new(Ui.IsClay ? ClayVisuals.ArtRadius : hasPlayback ? 8 : 6);
            picture.Width = picture.Height = cover.Width = cover.Height = artworkSize;
            play.Width = play.Height = play.MinWidth = play.MinHeight = hasPlayback ? Ui.IsClay ? ClayPlaySize : 40 : EmptyPlaySize;
            if (pebbleHost != null)
            {
                pebbleHost.Width = pebbleHost.Height = play.Width;
                ClayVisuals.StylePebble(play, AlbumSurfacePage || ArtistSurfacePage);
            }
            else
            {
                play.CornerRadius = new(play.Width / 2);
                play.Background = hasPlayback ? transparent : emptyPlayBackground;
            }
            if (playStates != null)
            {
                if (hasPlayback) playStates.Set(transparent.Color, "ButtonBackgroundDisabled");
                else if (Ui.CustomPalette) playStates.Set(emptyPlayDisabledColor, "ButtonBackgroundDisabled");
            }

            shuffle.Visibility = repeat.Visibility = hasPlayback && !narrow ? Visibility.Visible : Visibility.Collapsed;
            previous.Visibility = next.Visibility = hasPlayback && showAdjacent ? Visibility.Visible : Visibility.Collapsed;
            seek.Visibility = open.Visibility = tools.Visibility =
                hasPlayback ? Visibility.Visible : Visibility.Collapsed;
            lyrics.Visibility = queue.Visibility = compactTools ? Visibility.Collapsed : Visibility.Visible;
            var previousModeVisibility = modeSwitch.Visibility;
            modeSwitch.Visibility = hasPlayback && modeEligible && !compactTools ? Visibility.Visible : Visibility.Collapsed;
            more.Visibility = compactTools ? Visibility.Visible : Visibility.Collapsed;
            expand.Visibility = showExpand ? Visibility.Visible : Visibility.Collapsed;
            volumeIcon.Visibility = showVolume ? Visibility.Visible : Visibility.Collapsed;
            menuLyrics.Visibility = menuQueue.Visibility = compactTools ? Visibility.Visible : Visibility.Collapsed;
            menuModeSong.Visibility = menuModeVideo.Visibility = modeEligible && compactTools ? Visibility.Visible : Visibility.Collapsed;
            if (previousModeVisibility != Visibility.Visible && modeSwitch.Visibility == Visibility.Visible)
                DispatcherQueue.TryEnqueue(() => { if (!released && modeSwitch.Visibility == Visibility.Visible) modeSelectionPill?.Select(model.VideoMode ? videoModeRadio : songModeRadio); });
            menuShuffle.Visibility = menuRepeat.Visibility = narrow ? Visibility.Visible : Visibility.Collapsed;
            menuPrevious.Visibility = menuNext.Visibility = showAdjacent ? Visibility.Collapsed : Visibility.Visible;
            menuExpand.Visibility = showExpand ? Visibility.Collapsed : Visibility.Visible;
            menuVolume.Visibility = showVolume ? Visibility.Collapsed : Visibility.Visible;
            copy.Visibility = hasPlayback && width >= 310 ? Visibility.Visible : Visibility.Collapsed;
            now.ColumnSpacing = copy.Visibility == Visibility.Visible ? 12 : 0;
        }
        void PaintToggle(Button toggle, bool active)
        {
            bool tinted = AlbumSurfacePage || ArtistSurfacePage;
            var brush = active ? queueAccent : (Ui.IsClay ? Ui.Brush(ClayVisuals.EffectivePalette(tinted).TextMuted) : frameMuted);
            toggle.Foreground = brush;
            if (Ui.IsClay)
            {
                ClayVisuals.StyleButton(toggle, tinted, selected: active, flat: !active);
                if (!active)
                {
                    var strong = Ui.Brush(ClayVisuals.EffectivePalette(tinted).TextStrong);
                    toggle.Foreground = brush;
                    toggle.Resources["ButtonForegroundPointerOver"] = strong;
                    toggle.Resources["ButtonForegroundPressed"] = strong;
                }
            }
            Ui.Tint((FrameworkElement)toggle.Content, Ui.IsClay ? toggle.Foreground : brush);
        }
        void UpdatePlayback()
        {
            bool enabled = model.Current != null;
            hasPlayback |= enabled;
            string? trackKey = model.Current == null ? null : model.Current.Entry.Source + ":" + (model.Current.Entry.TrackId ?? model.Current.Entry.Song?.VideoId);
            if (!minimal && trackKey != null && lastTrackKey != null && trackKey != lastTrackKey)
            {
                MotionUi.SlideSwap(copy, pendingTrackSlideDir < 0 ? -12f : 12f);
                pendingTrackSlideDir = 0;
            }
            lastTrackKey = trackKey;
            foreach (var control in new[] { open, shuffle, previous, play, next, repeat, lyrics }) control.IsEnabled = enabled;
            songModeRadio.IsEnabled = videoModeRadio.IsEnabled = menuModeSong.IsEnabled = menuModeVideo.IsEnabled = enabled;
            menuLyrics.IsEnabled = enabled;
            UpdateArtist();
            seek.IsEnabled = enabled;
            menuPrevious.IsEnabled = menuNext.IsEnabled = enabled;
            if (minimal) MinimalVisuals.Play(play, AlbumSurfacePage || ArtistSurfacePage ? MinimalVisuals.Dark : Ui.P);
            else if (!Ui.IsClay) play.Foreground = hasPlayback ? frameWhite : emptyPlayInk;
            Ui.SetIcon(play, model.Playing ? "pause" : "play", hasPlayback ? (Ui.IsClay ? 21 : 26) : 20);
            AutomationProperties.SetName(play, model.PlayLabel); ToolTipService.SetToolTip(play, model.PlayLabel);
            string shuffleIcon = model.ShuffleMode == "smart" ? "shuffleSmart" : "shuffle";
            if (!string.Equals(shuffle.Tag as string, shuffleIcon, StringComparison.Ordinal))
                Ui.SetIcon(shuffle, shuffleIcon, 17);
            Ui.SetActive(shuffle, model.ShuffleEnabled);
            string repeatIcon = model.RepeatMode == "one" ? "repeatOne" : "repeat";
            if (!string.Equals(repeat.Tag as string, repeatIcon, StringComparison.Ordinal))
                Ui.SetIcon(repeat, repeatIcon, 17);
            Ui.SetActive(repeat, model.RepeatMode != "off");
            PaintToggle(shuffle, model.ShuffleEnabled);
            PaintToggle(repeat, model.RepeatMode != "off");
            string shuffleModeText = model.ShuffleMode switch
            {
                "smart" => I18n.T("player.shuffleSmart"),
                "shuffle" => I18n.T("player.shuffleOn"),
                _ => I18n.T("player.shuffleOff"),
            };
            string shuffleLabel = I18n.T("player.shuffleState", ("mode", shuffleModeText));
            AutomationProperties.SetName(shuffle, shuffleLabel); ToolTipService.SetToolTip(shuffle, shuffleLabel);
            menuShuffle.Text = shuffleLabel; menuShuffle.IsEnabled = enabled;
            string repeatLabel = "Repetición: " + (model.RepeatMode == "off" ? "desactivada" : model.RepeatMode == "all" ? "toda la cola" : "una canción");
            AutomationProperties.SetName(repeat, repeatLabel); ToolTipService.SetToolTip(repeat, repeatLabel); SyncModeSwitch(); UpdatePanels(); LayoutPlayer();
        }
        void OnVideoChanged() { SyncModeSwitch(); LayoutPlayer(); }
        void OnModeMotionChanged() => PaintModeSwitch(AlbumSurfacePage || ArtistSurfacePage);
        PropertyChangedEventHandler changed = (_, args) => {
            if (args.PropertyName is nameof(model.Playing) or nameof(model.PlayLabel) or nameof(model.Current) or nameof(model.ShuffleMode) or nameof(model.ShuffleEnabled) or nameof(model.RepeatMode) or nameof(model.VideoMode)) UpdatePlayback();
            else if (args.PropertyName is nameof(model.Artist) or nameof(model.Library)) UpdateArtist();
            else if (dockedTime != null && args.PropertyName is nameof(model.PositionText) or nameof(model.DurationText))
                dockedTime.Text = model.PositionText + " / " + model.DurationText;
        };
        (bool Tinted, ClayTint? Tint)? volumeStyledTint = null;
        updateEmptyPlayerBrushes = tinted => {
            updateTimelineBrushes(tinted);
            if (minimal)
            {
                var palette = tinted ? MinimalVisuals.Dark : Ui.P;
                MinimalVisuals.Play(play, palette);
                if (dockedVolume != null) MinimalVisuals.PaintSlider(dockedVolume, palette, tinted);
                MinimalVisuals.PaintSlider(volumePopup, palette, tinted);
                return;
            }
            if (Ui.IsClay)
            {
                ClayVisuals.StylePebble(play, tinted);
                var clayBarPalette = ClayVisuals.EffectivePalette(tinted);
                var mutedBrush = Ui.Brush(clayBarPalette.TextMuted);
                var strongBrush = Ui.Brush(clayBarPalette.TextStrong);
                foreach (var ctrl in new[] { previous, next, volumeIcon, expand, more })
                {
                    ClayVisuals.StyleButton(ctrl, tinted, flat: true);
                    ctrl.Foreground = mutedBrush;
                    ctrl.Resources["ButtonForegroundPointerOver"] = strongBrush;
                    ctrl.Resources["ButtonForegroundPressed"] = strongBrush;
                    if (ctrl.Content is FrameworkElement icon) Ui.Tint(icon, mutedBrush);
                }
                var currentTint = (tinted, ClayVisuals.ActiveTint);
                if (volumeStyledTint != currentTint)
                {
                    volumeStyledTint = currentTint;
                    PlayerControls.StyleClaySlider(volumePopup, tinted);
                    volumeFlyout.FlyoutPresenterStyle = ClayVisuals.FlyoutSurface(tinted);
                }
                PaintToggle(shuffle, model.ShuffleEnabled);
                PaintToggle(repeat, model.RepeatMode != "off");
                UpdatePanels();
            }
            if (!Ui.CustomPalette) return;
            var clayPalette = Ui.IsClay && tinted ? ClayVisuals.EffectivePalette(true) : null;
            emptyPictureStart.Color = Ui.Brush(clayPalette != null ? clayPalette.Raised : tinted ? "#28483E" : Ui.P.Raised).Color;
            emptyPictureEnd.Color = Ui.Brush(clayPalette != null ? clayPalette.Surface : tinted ? "#151B23" : Ui.P.Tile).Color;
            if (playStates != null)
            {
                emptyPlayDisabledColor = ArtistThemes.Color(tinted ? "#FFFFFF20" : Ui.P.Raised);
                emptyPlayBackground.Color = ArtistThemes.Color(tinted ? ThemePalette.Classic.Text : Ui.P.Text);
                emptyPlayInk.Color = ArtistThemes.Color(tinted ? "#EDEDF0" : Ui.P.TextMuted);
                if (!hasPlayback) playStates.Set(emptyPlayDisabledColor, "ButtonBackgroundDisabled");
            }
            StateBrushes.Refresh();
        };
        updateEmptyPlayerBrushes(AlbumSurfacePage || ArtistSurfacePage);
        model.PropertyChanged += changed;
        model.VideoChanged += OnVideoChanged;
        MotionUi.Changed += OnModeMotionChanged;
        Ui.OnRelease(bar, () =>
        {
            model.PropertyChanged -= changed;
            model.VideoChanged -= OnVideoChanged;
            MotionUi.Changed -= OnModeMotionChanged;
            modeSelectionPill?.Dispose();
            modeSelectionPill = null;
            volumeIcon.Flyout = null;
            more.Flyout = null;
            expand.ContextFlyout = null;
            menu.Items.Clear();
        });
        UpdatePlayback();
        PanelsChanged += UpdatePanels; Ui.OnRelease(bar, () => PanelsChanged -= UpdatePanels);
        SizeChangedEventHandler responsive = (_, _) => LayoutPlayer();
        main.SizeChanged += responsive; Ui.OnRelease(bar, () => main.SizeChanged -= responsive);
        return bar;
    }

    private Action<bool> StyleDockedTimeline(Grid host, Slider seek)
    {
        seek.Name = "PillSeek";
        seek.MinHeight = 0;
        seek.Height = 20;
        seek.VerticalAlignment = VerticalAlignment.Top;
        seek.IsThumbToolTipEnabled = false;
        seek.Template = (ControlTemplate)XamlReader.Load("""
        <ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
                         xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="Slider">
            <Grid x:Name="SliderContainer" Background="Transparent">
                <Grid x:Name="HorizontalTemplate">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/>
                    </Grid.ColumnDefinitions>
                    <Rectangle x:Name="HorizontalTrackRect" Grid.ColumnSpan="3" Height="2" VerticalAlignment="Top" IsHitTestVisible="False"/>
                    <Rectangle x:Name="HorizontalDecreaseRect" Height="2" VerticalAlignment="Top" IsHitTestVisible="False"/>
                    <Thumb x:Name="HorizontalThumb" Grid.Column="1" Width="0" MinWidth="0" Opacity="0" IsHitTestVisible="False"/>
                </Grid>
            </Grid>
        </ControlTemplate>
        """);
        var trackBrush = Ui.Brush(Ui.P.GlassBorder);
        var fillBrush = Ui.Brush(Ui.P.Accent);
        void PaintParts(DependencyObject node)
        {
            if (node is Rectangle rectangle)
            {
                if (rectangle.Name == "HorizontalTrackRect") rectangle.Fill = trackBrush;
                if (rectangle.Name == "HorizontalDecreaseRect") rectangle.Fill = fillBrush;
            }
            for (int i = 0; i < VisualTreeHelper.GetChildrenCount(node); i++)
                PaintParts(VisualTreeHelper.GetChild(node, i));
        }
        RoutedEventHandler loaded = (_, _) => PaintParts(seek);
        seek.Loaded += loaded;
        Ui.OnRelease(seek, () => seek.Loaded -= loaded);
        MinimalVisuals.Focus(seek, inward: true, color: topbarFocusBorder);
        host.Children.Add(seek);
        return tinted =>
        {
            trackBrush.Color = ArtistThemes.Color(tinted ? MinimalVisuals.TintedOutline : Ui.P.GlassBorder);
            fillBrush.Color = ArtistThemes.Color((tinted ? MinimalVisuals.Dark : Ui.P).Accent);
        };
    }

    private Action<bool> StylePlayerTimeline(Grid display, Grid nowPlaying, Slider seek)
    {
        double trackHeight = PlayerControls.WellTrackHeight;
        double trackRadius = Math.Min(ClayVisuals.PillRadius, trackHeight / 2);
        seek.Name = "PillSeek";
        seek.MinHeight = 0;
        seek.Height = 22;
        seek.VerticalAlignment = VerticalAlignment.Bottom;
        seek.IsThumbToolTipEnabled = false;
        seek.FocusVisualMargin = new(0);
        var focusBrush = Ui.Brush(Ui.IsClay ? Ui.P.Focus : ThemePalette.WithAlpha(Ui.P.Overlay, 0xB3));
        seek.FocusVisualPrimaryBrush = focusBrush;
        seek.FocusVisualPrimaryThickness = new(Ui.IsClay ? 2 : 1);
        seek.FocusVisualSecondaryBrush = Ui.Brush(Ui.P.Bg);
        seek.FocusVisualSecondaryThickness = new(Ui.IsClay ? 1 : 0);
        if (Ui.IsClay) ClayVisuals.StyleFocus(seek, AlbumSurfacePage || ArtistSurfacePage);
        // Keep the Slider's tracker and range semantics. A zero-width thumb lets the native
        // decrease rectangle run all the way to either end of the display.
        seek.Template = (ControlTemplate)XamlReader.Load($"""
        <ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="Slider">
            <Grid x:Name="SliderContainer" Background="Transparent">
                <Grid x:Name="HorizontalTemplate">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="Auto"/>
                        <ColumnDefinition Width="Auto"/>
                        <ColumnDefinition Width="*"/>
                    </Grid.ColumnDefinitions>
                    <Rectangle x:Name="HorizontalTrackRect" Grid.ColumnSpan="3" Height="{trackHeight}" RadiusX="{trackRadius}" RadiusY="{trackRadius}" Margin="0,0,0,5" VerticalAlignment="Bottom" Fill="{Ui.Xaml(Ui.IsClay ? ClayVisuals.Tokens.Well : ThemePalette.WithAlpha(Ui.P.Overlay, 0x24))}" IsHitTestVisible="False"/>
                    <Rectangle x:Name="HorizontalDecreaseRect" Height="{trackHeight}" RadiusX="{trackRadius}" RadiusY="{trackRadius}" Margin="0,0,0,5" VerticalAlignment="Bottom" IsHitTestVisible="False"/>
                    <Thumb x:Name="HorizontalThumb" Grid.Column="1" Width="0" MinWidth="0" Opacity="0" IsHitTestVisible="False"/>
                </Grid>
                <Border Height="14" Margin="0,0,0,1" VerticalAlignment="Bottom" CornerRadius="6" IsHitTestVisible="False" Control.IsTemplateFocusTarget="True"/>
            </Grid>
        </ControlTemplate>
        """);

        var timeInk = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0xE6));
        var trackBrush = Ui.Brush(Ui.IsClay ? ClayVisuals.EffectiveTokens(AlbumSurfacePage || ArtistSurfacePage).Boundary : ThemePalette.WithAlpha(Ui.P.Overlay, 0x24));
        TextBlock Time(string name, TextAlignment alignment)
        {
            var text = PlayerControls.Time(alignment);
            text.Name = name;
            text.FontSize = 12;
            text.Foreground = timeInk;
            text.MinWidth = 0;
            text.TextTrimming = TextTrimming.CharacterEllipsis;
            return text;
        }
        var elapsed = Time("PillElapsed", TextAlignment.Left);
        var remaining = Time("PillRemaining", TextAlignment.Right);
        var times = new Grid { IsHitTestVisible = false, Opacity = 0, Margin = new(0, 28, 0, 0), VerticalAlignment = VerticalAlignment.Top };
        times.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        times.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        AutomationProperties.SetAccessibilityView(times, AccessibilityView.Raw);
        Grid.SetColumn(remaining, 1);
        times.Children.Add(elapsed);
        times.Children.Add(remaining);
        display.Children.Add(times);
        display.Children.Add(seek);

        static string Clock(double seconds)
        {
            var time = TimeSpan.FromSeconds(Math.Max(0, Math.Floor(seconds)));
            return $"{(int)time.TotalMinutes}:{time.Seconds:00}";
        }
        void UpdateTimes()
        {
            elapsed.Text = Clock(seek.Value);
            remaining.Text = "−" + Clock(seek.Maximum - seek.Value);
        }
        Microsoft.UI.Xaml.Controls.Primitives.RangeBaseValueChangedEventHandler valueChanged = (_, _) => UpdateTimes();
        seek.ValueChanged += valueChanged;
        long maximum = seek.RegisterPropertyChangedCallback(Slider.MaximumProperty, (_, _) => UpdateTimes());
        UpdateTimes();

        // Clásico draws the timeline in its text colour; other themes use the accent (Lila Glass mockups).
        const int ScrubDurationMs = 150;
        var compositor = ElementCompositionPreview.GetElementVisual(display).Compositor;
        var timesVisual = ElementCompositionPreview.GetElementVisual(times);
        var fillRest = Ui.Brush(Ui.Themed ? Ui.P.Accent : Ui.P.Text).Color;
        var fillLit = Ui.Brush(Ui.Themed ? Ui.P.AccentHover : Ui.P.TextStrong).Color;
        var fill = new AnimatedColorBrush(compositor, fillRest);
        var thickness = new ScaleTransform { ScaleY = .5 };
        Rectangle? trackRect = null, decreaseRect = null;
        Visual? trackVisual = null, decreaseVisual = null;
        ExpressionAnimation? trackCenterExpr = null, decreaseCenterExpr = null;

        (Rectangle Rect, Visual Visual, ExpressionAnimation Expr) AttachLineVisual(Rectangle line, ExpressionAnimation? previousExpr)
        {
            previousExpr?.Dispose();
            var visual = ElementCompositionPreview.GetElementVisual(line);
            var expr = compositor.CreateExpressionAnimation("Vector3(this.Target.Size.X * 0.5f, this.Target.Size.Y * 0.5f, 0f)");
            visual.StartAnimation("CenterPoint", expr);
            return (line, visual, expr);
        }

        void EnsureTrackVisuals()
        {
            if (Ui.Find<Grid>(seek)?.Children.FirstOrDefault() is not Grid horizontal) return;
            foreach (var line in horizontal.Children.OfType<Rectangle>())
            {
                if (!Ui.IsClay || line.Name == "HorizontalDecreaseRect")
                {
                    line.RenderTransformOrigin = new(.5, .5);
                    line.RenderTransform = thickness;
                }
                if (line.Name == "HorizontalTrackRect")
                {
                    line.Fill = Ui.IsClay ? ClayVisuals.WellFill(AlbumSurfacePage || ArtistSurfacePage) : trackBrush;
                    if (Ui.IsClay)
                    {
                        line.Stroke = trackBrush;
                        line.StrokeThickness = ClayVisuals.Rim;
                    }
                    if (!ReferenceEquals(trackRect, line))
                    {
                        if (Ui.IsClay) trackRect = line;
                        else (trackRect, trackVisual, trackCenterExpr) = AttachLineVisual(line, trackCenterExpr);
                    }
                }
                else if (line.Name == "HorizontalDecreaseRect")
                {
                    line.Fill = fill;
                    if (!ReferenceEquals(decreaseRect, line)) (decreaseRect, decreaseVisual, decreaseCenterExpr) = AttachLineVisual(line, decreaseCenterExpr);
                }
            }
        }

        var blur = Ui.IsClay || Ui.IsMinimal ? null : PlayerDetailsBlur.Attach(display, nowPlaying);

        bool pointerOver = false, dragging = false, scrubActive = false;
        int animationGeneration = 0;
        CompositionScopedBatch? activeBatch = null;
        global::Windows.Foundation.TypedEventHandler<object, CompositionBatchCompletedEventArgs>? activeCompleted = null;

        void CancelBatch()
        {
            if (activeBatch == null) return;
            if (activeCompleted != null) activeBatch.Completed -= activeCompleted;
            activeCompleted = null;
            activeBatch.Dispose();
            activeBatch = null;
        }

        void Snap(bool active)
        {
            timesVisual.StopAnimation("Opacity");
            timesVisual.Opacity = 1f;
            times.Opacity = active ? 1 : 0;

            thickness.ScaleY = active ? 1 : .5;
            if (trackVisual != null) { trackVisual.StopAnimation("Scale"); trackVisual.Scale = Vector3.One; }
            if (decreaseVisual != null) { decreaseVisual.StopAnimation("Scale"); decreaseVisual.Scale = Vector3.One; }

            fill.Set(active ? fillLit : fillRest, 0);
            if (blur is null)
            {
                var detailsVisual = ElementCompositionPreview.GetElementVisual(nowPlaying);
                detailsVisual.StopAnimation("Opacity");
                detailsVisual.Opacity = active ? .22f : 1f;
            }
            else
            {
                blur.SetImmediate(active);
            }
        }

        RoutedEventHandler seekLoaded = (_, _) => {
            EnsureTrackVisuals();
            if (activeBatch == null) Snap(scrubActive);
        };
        seek.Loaded += seekLoaded;

        void UpdateScrub()
        {
            bool next = seek.IsEnabled && (pointerOver || dragging || seek.FocusState == FocusState.Keyboard);
            if (scrubActive == next) return;
            scrubActive = next;
            int own = ++animationGeneration;
            CancelBatch();
            EnsureTrackVisuals();

            if (!PageEffects)
            {
                Snap(next);
                return;
            }

            var duration = TimeSpan.FromMilliseconds(ScrubDurationMs);
            using var ease = compositor.CreateCubicBezierEasingFunction(new(0.16f, 1f), new(0.3f, 1f));

            if (next)
            {
                if (times.Opacity < 0.99)
                {
                    timesVisual.StopAnimation("Opacity");
                    timesVisual.Opacity = 0f;
                    times.Opacity = 1;
                }
                if (thickness.ScaleY < 0.99)
                {
                    var initialScale = new Vector3(1f, (float)thickness.ScaleY, 1f);
                    if (trackVisual != null) { trackVisual.StopAnimation("Scale"); trackVisual.Scale = initialScale; }
                    if (decreaseVisual != null) { decreaseVisual.StopAnimation("Scale"); decreaseVisual.Scale = initialScale; }
                    thickness.ScaleY = 1;
                }
            }

            var batch = activeBatch = compositor.CreateScopedBatch(CompositionBatchTypes.Animation);
            activeCompleted = (_, _) => {
                if (own != animationGeneration) return;
                CancelBatch();
                Snap(next);
            };
            batch.Completed += activeCompleted;

            using var timesFade = compositor.CreateScalarKeyFrameAnimation();
            timesFade.InsertKeyFrame(1f, next ? 1f : 0f, ease);
            timesFade.Duration = duration;
            timesVisual.StartAnimation("Opacity", timesFade);

            var targetScale = new Vector3(1f, next ? 1f : 0.5f, 1f);
            if (trackVisual != null)
            {
                using var trackScale = compositor.CreateVector3KeyFrameAnimation();
                trackScale.InsertKeyFrame(1f, targetScale, ease);
                trackScale.Duration = duration;
                trackVisual.StartAnimation("Scale", trackScale);
            }
            if (decreaseVisual != null)
            {
                using var decreaseScale = compositor.CreateVector3KeyFrameAnimation();
                decreaseScale.InsertKeyFrame(1f, targetScale, ease);
                decreaseScale.Duration = duration;
                decreaseVisual.StartAnimation("Scale", decreaseScale);
            }

            fill.Set(next ? fillLit : fillRest, ScrubDurationMs, ease);

            if (blur is null)
            {
                var detailsVisual = ElementCompositionPreview.GetElementVisual(nowPlaying);
                using var detailsFade = compositor.CreateScalarKeyFrameAnimation();
                detailsFade.InsertKeyFrame(1f, next ? .22f : 1f, ease);
                detailsFade.Duration = duration;
                detailsVisual.StartAnimation("Opacity", detailsFade);
            }
            else
            {
                blur.Animate(next, duration, ease);
            }

            batch.End();
        }
        PointerEventHandler pointerEntered = (_, _) => { pointerOver = true; UpdateScrub(); };
        PointerEventHandler pointerExited = (_, _) => { pointerOver = false; UpdateScrub(); };
        RoutedEventHandler gotFocus = (_, _) => UpdateScrub();
        RoutedEventHandler lostFocus = (_, _) => UpdateScrub();
        DependencyPropertyChangedEventHandler enabledChanged = (_, _) => UpdateScrub();
        seek.PointerEntered += pointerEntered;
        seek.PointerExited += pointerExited;
        seek.GotFocus += gotFocus;
        seek.LostFocus += lostFocus;
        seek.IsEnabledChanged += enabledChanged;
        PointerEventHandler pressed = (_, args) => { dragging = args.GetCurrentPoint(seek).Properties.IsLeftButtonPressed; UpdateScrub(); };
        PointerEventHandler released = (_, args) => {
            dragging = false;
            // Pointer capture can defer the exit notification until after the drag ends.
            var point = args.GetCurrentPoint(seek).Position;
            pointerOver = pointerOver && point.X >= 0 && point.X < seek.ActualWidth && point.Y >= 0 && point.Y < seek.ActualHeight;
            UpdateScrub();
        };
        PointerEventHandler canceled = (_, _) => { pointerOver = dragging = false; UpdateScrub(); };
        seek.AddHandler(UIElement.PointerPressedEvent, pressed, true);
        seek.AddHandler(UIElement.PointerReleasedEvent, released, true);
        seek.AddHandler(UIElement.PointerCaptureLostEvent, released, true);
        seek.AddHandler(UIElement.PointerCanceledEvent, canceled, true);
        RoutedEventHandler seekUnloaded = (_, _) => { animationGeneration++; CancelBatch(); pointerOver = dragging = scrubActive = false; Snap(false); };
        seek.Unloaded += seekUnloaded;
        Ui.OnRelease(seek, () => {
            seek.ValueChanged -= valueChanged;
            seek.UnregisterPropertyChangedCallback(Slider.MaximumProperty, maximum);
            seek.Loaded -= seekLoaded;
            seek.PointerEntered -= pointerEntered;
            seek.PointerExited -= pointerExited;
            seek.GotFocus -= gotFocus;
            seek.LostFocus -= lostFocus;
            seek.IsEnabledChanged -= enabledChanged;
            seek.RemoveHandler(UIElement.PointerPressedEvent, pressed);
            seek.RemoveHandler(UIElement.PointerReleasedEvent, released);
            seek.RemoveHandler(UIElement.PointerCaptureLostEvent, released);
            seek.RemoveHandler(UIElement.PointerCanceledEvent, canceled);
            seek.Unloaded -= seekUnloaded;
            animationGeneration++;
            CancelBatch();
            if (trackVisual != null) { trackVisual.StopAnimation("CenterPoint"); trackVisual.StopAnimation("Scale"); trackVisual = null; }
            if (decreaseVisual != null) { decreaseVisual.StopAnimation("CenterPoint"); decreaseVisual.StopAnimation("Scale"); decreaseVisual = null; }
            trackCenterExpr?.Dispose(); trackCenterExpr = null;
            decreaseCenterExpr?.Dispose(); decreaseCenterExpr = null;
            trackRect = decreaseRect = null;
            fill.Dispose();
            blur?.Dispose();
        });
        var darkAccentPalette = ThemeStartup.Light && Ui.Themed ? Themes.Get(ThemeStartup.Theme, "dark") : null;
        return tinted => {
            if (Ui.IsClay)
            {
                if (trackRect != null) trackRect.Fill = ClayVisuals.WellFill(tinted);
                ClayVisuals.StyleFocus(seek, tinted);
                var p = ClayVisuals.EffectivePalette(tinted);
                trackBrush.Color = ArtistThemes.Color(ClayVisuals.EffectiveTokens(tinted).Boundary);
                focusBrush.Color = ArtistThemes.Color(tinted ? p.Focus : ThemeStartup.Light ? ThemePalette.WithAlpha(Ui.P.Overlay, 0xB3) : p.Focus);
                timeInk.Color = ArtistThemes.Color(tinted ? ThemePalette.WithAlpha(p.Overlay, 0xE6) : ThemeStartup.Light ? ThemePalette.WithAlpha(Ui.P.Overlay, 0xE6) : ThemePalette.WithAlpha(p.Overlay, 0xE6));
                fillRest = ArtistThemes.Color(p.Accent);
                fillLit = ArtistThemes.Color(p.AccentHover);
                fill.Set(scrubActive ? fillLit : fillRest, 0);
                return;
            }
            if (!ThemeStartup.Light) return;
            focusBrush.Color = ArtistThemes.Color(tinted ? "#FFFFFFB3" : ThemePalette.WithAlpha(Ui.P.Overlay, 0xB3));
            if (!Ui.IsClay) trackBrush.Color = ArtistThemes.Color(tinted ? "#FFFFFF2E" : ThemePalette.WithAlpha(Ui.P.Overlay, 0x24));
            timeInk.Color = ArtistThemes.Color(tinted ? "#FFFFFFE6" : ThemePalette.WithAlpha(Ui.P.Overlay, 0xE6));
            fillRest = ArtistThemes.Color(tinted ? (darkAccentPalette?.Accent ?? ThemePalette.Classic.Text) : (Ui.Themed ? Ui.P.Accent : Ui.P.Text));
            fillLit = ArtistThemes.Color(tinted ? (darkAccentPalette?.AccentHover ?? ThemePalette.Classic.TextStrong) : (Ui.Themed ? Ui.P.AccentHover : Ui.P.TextStrong));
            fill.Set(scrubActive ? fillLit : fillRest, 0);
        };
    }

    private sealed class AnimatedColorBrush(Compositor compositor, global::Windows.UI.Color initialColor) : XamlCompositionBrushBase
    {
        private CompositionColorBrush? brush;
        private global::Windows.UI.Color color = initialColor;

        public void Set(global::Windows.UI.Color next, int durationMs, CompositionEasingFunction? easing = null)
        {
            color = next;
            FallbackColor = next;
            if (brush == null) return;
            if (durationMs <= 0 || easing == null)
            {
                brush.StopAnimation("Color");
                brush.Color = next;
                return;
            }
            using var anim = compositor.CreateColorKeyFrameAnimation();
            anim.InterpolationColorSpace = CompositionColorSpace.Rgb;
            anim.InsertKeyFrame(1f, next, easing);
            anim.Duration = TimeSpan.FromMilliseconds(durationMs);
            brush.StartAnimation("Color", anim);
        }

        protected override void OnConnected()
        {
            if (CompositionBrush != null) return;
            FallbackColor = color;
            brush = compositor.CreateColorBrush(color);
            CompositionBrush = brush;
        }

        internal void Dispose() => OnDisconnected();

        protected override void OnDisconnected()
        {
            brush?.StopAnimation("Color");
            var current = CompositionBrush;
            CompositionBrush = null;
            brush = null;
            current?.Dispose();
        }
    }

    private void KeepAbovePlayer(FrameworkElement content, ScrollViewer viewport)
    {
        global::Windows.Foundation.TypedEventHandler<UIElement, BringIntoViewRequestedEventArgs> bringingIntoView = (_, args) => {
            double bottomInset = ActivePlayerInset;
            if (viewport.ViewportHeight <= bottomInset) return;
            var rect = args.TargetElement.TransformToVisual(viewport).TransformBounds(args.TargetRect);
            double covered = rect.Bottom - (viewport.ViewportHeight - bottomInset);
            if (covered > 0) { args.VerticalOffset -= Math.Min(covered, bottomInset); return; }
            if (Grid.GetRow(viewport) == 0)
            {
                double noticeHeight = shellNotices.Visibility == Visibility.Visible && shellNotices.ActualHeight > 0 ? shellNotices.ActualHeight : 0;
                double topInset = 82 + noticeHeight;
                double topCovered = topInset - rect.Top;
                if (topCovered > 0) args.VerticalOffset += Math.Min(topCovered, topInset);
            }
        };
        content.BringIntoViewRequested += bringingIntoView;
        Ui.OnRelease(content, () => content.BringIntoViewRequested -= bringingIntoView);
    }
}

internal static class PlayerControls
{
    internal const double WellTrackHeight = 6;
    public static Brush Glass() => Ui.IsLiquid
        ? new AcrylicBrush
        {
            TintColor = Ui.Brush(Ui.P.PlayerGlass).Color, TintOpacity = .86,
            FallbackColor = Ui.Brush(Ui.P.PlayerGlass).Color
        }
        : Ui.Brush(Ui.P.PlayerGlass);

    public static TextBlock SingleLine(string text, double size, bool bold = false, ThemePalette? palette = null)
    {
        var block = Ui.Text(text, size, bold, palette); block.TextWrapping = TextWrapping.NoWrap; block.TextTrimming = TextTrimming.CharacterEllipsis; block.MaxLines = 1; return block;
    }

    public static void StyleSlider(Slider slider, ThemePalette? palette = null)
    {
        var p = palette ?? Ui.P;
        bool clay = palette == null && Ui.IsClay;
        slider.Resources["SliderTrackThemeHeight"] = 3d;
        slider.Resources["SliderThumbThemeWidth"] = 10d;
        slider.Resources["SliderThumbThemeHeight"] = 10d;
        slider.Resources["SliderTrackFill"] = Ui.Brush(clay ? p.GlassBorder : ThemePalette.WithAlpha(p.Overlay, 0x30));
        // Clásico fills with its text colour and shows the accent on hover; other themes fill with the accent.
        bool themed = palette != null ? palette != ThemePalette.Classic : Ui.Themed;
        slider.Resources["SliderTrackValueFill"] = Ui.Brush(themed ? p.Accent : p.Text);
        slider.Resources["SliderTrackValueFillPointerOver"] = Ui.Brush(themed ? p.AccentHover : p.Accent);
        slider.Resources["SliderThumbBackground"] = Ui.Brush(themed ? p.Accent : p.Text);
        if (Ui.IsMinimal && palette == null) MinimalVisuals.PaintSlider(slider, p, tinted: false);
    }

    public static void StyleClaySlider(Slider slider, bool tinted)
    {
        slider.Resources["SliderTrackThemeHeight"] = WellTrackHeight;
        slider.CornerRadius = new(Math.Min(ClayVisuals.PillRadius, WellTrackHeight / 2));
        slider.Resources["SliderTrackFill"] = ClayVisuals.WellFill(tinted);
        slider.Resources["SliderTrackFillPointerOver"] = slider.Resources["SliderTrackFill"];
        slider.Resources["SliderTrackFillPressed"] = ClayVisuals.WellFill(tinted, pressed: true);
        slider.Resources["SliderTrackStroke"] = Ui.Brush(ClayVisuals.EffectiveTokens(tinted).Boundary);
        slider.Background = (Brush)slider.Resources["SliderTrackFill"];
        ClayVisuals.StyleFocus(slider, tinted);
        ApplyClaySliderTrack(slider);
    }

    private static void ApplyClaySliderTrack(Slider slider)
    {
        var template = Ui.Find<Grid>(slider);
        if (template?.FindName("HorizontalTrackRect") is Rectangle track)
        {
            track.Height = WellTrackHeight;
            track.Stroke = (Brush)slider.Resources["SliderTrackStroke"];
            track.StrokeThickness = ClayVisuals.Rim;
        }
        if (template?.FindName("HorizontalDecreaseRect") is Rectangle fill && fill.RenderTransform == null)
        {
            fill.RenderTransformOrigin = new(.5, .5);
            fill.RenderTransform = new ScaleTransform { ScaleY = .5 };
        }
    }

    /// <summary>
    /// Every player slider is exactly the WinUI template height (rows 14 / 3 / 14 inside MinHeight 32), so its
    /// track sits on the slider's centre line and lines up with neighbouring icons and times. A taller slider
    /// keeps the track in the top rows and floats it above whatever it is centred against.
    /// </summary>
    public const double TrackHeight = 32;
    public static Slider Track(ThemePalette? palette = null)
    {
        var slider = new Slider { Minimum = 0, MinWidth = 0, Height = TrackHeight, MinHeight = TrackHeight, VerticalAlignment = VerticalAlignment.Center };
        StyleSlider(slider, palette); return slider;
    }
    public static Slider Volume(double width, ThemePalette? palette = null)
    {
        var slider = Track(palette); slider.Maximum = 1; slider.StepFrequency = .01; slider.Width = width;
        if (Ui.IsClay && palette == null)
        {
            StyleClaySlider(slider, tinted: false);
            RoutedEventHandler loaded = (_, _) => ApplyClaySliderTrack(slider);
            slider.Loaded += loaded;
            Ui.OnRelease(slider, () => slider.Loaded -= loaded);
        }
        // The engine works in 0–1; people read volume as a whole percentage.
        slider.ThumbToolTipValueConverter = new PercentLabel();
        return slider;
    }
    private sealed partial class PercentLabel : Microsoft.UI.Xaml.Data.IValueConverter
    {
        public object Convert(object value, Type targetType, object parameter, string language) => $"{Math.Round(System.Convert.ToDouble(value) * 100):0} %";
        public object ConvertBack(object value, Type targetType, object parameter, string language) => throw new NotSupportedException();
    }
    private sealed partial class TimeLabel : Microsoft.UI.Xaml.Data.IValueConverter
    {
        public object Convert(object value, Type targetType, object parameter, string language) { var time = TimeSpan.FromSeconds(Math.Max(0, Math.Floor(System.Convert.ToDouble(value)))); return time.TotalHours >= 1 ? time.ToString(@"h\:mm\:ss") : time.ToString(@"m\:ss"); }
        public object ConvertBack(object value, Type targetType, object parameter, string language) => throw new NotSupportedException();
    }

    /// <summary>Elapsed/total time: tabular digits at a fixed width so the bar never shifts while playing.</summary>
    public static TextBlock Time(TextAlignment alignment, ThemePalette? palette = null)
    {
        var text = Ui.Muted("", 11, palette); text.VerticalAlignment = VerticalAlignment.Center; text.TextAlignment = alignment; text.MinWidth = 36;
        text.TextLineBounds = TextLineBounds.Tight; text.TextWrapping = TextWrapping.NoWrap;
        Microsoft.UI.Xaml.Documents.Typography.SetNumeralAlignment(text, FontNumeralAlignment.Tabular);
        return text;
    }

    public static Slider Seek(MainViewModel model, ThemePalette? palette = null)
    {
        var seek = Track(palette); seek.StepFrequency = .1; seek.ThumbToolTipValueConverter = new TimeLabel();
        // No OneWay binding on Value: a drag or arrow key writes Value locally, which would discard the binding
        // and freeze the bar for the rest of the session. Follow the model by hand instead, except while the
        // person is choosing a position or that seek is still reopening the track.
        bool holding = false; int pending = 0;
        void Sync() { if (holding || pending > 0) return; seek.Maximum = Math.Max(0, model.Duration); seek.Value = Math.Clamp(model.Position, 0, seek.Maximum); }
        async Task CommitAsync() {
            holding = false; pending++;
            try { await model.SeekAsync(seek.Value); } finally { pending--; Sync(); }
        }
        PropertyChangedEventHandler changed = (_, args) => { if (args.PropertyName is nameof(model.Position) or nameof(model.Duration)) Sync(); };
        PointerEventHandler pressed = (_, _) => holding = true;
        PointerEventHandler released = (_, _) => { if (holding) _ = model.RunAsync(CommitAsync); };
        PointerEventHandler lost = (_, _) => { if (holding) _ = model.RunAsync(CommitAsync); };
        model.PropertyChanged += changed;
        seek.AddHandler(UIElement.PointerPressedEvent, pressed, true); seek.AddHandler(UIElement.PointerReleasedEvent, released, true);
        seek.AddHandler(UIElement.PointerCaptureLostEvent, lost, true); seek.AddHandler(UIElement.PointerCanceledEvent, lost, true);
        Ui.OnRelease(seek, () => {
            model.PropertyChanged -= changed;
            seek.RemoveHandler(UIElement.PointerPressedEvent, pressed); seek.RemoveHandler(UIElement.PointerReleasedEvent, released);
            seek.RemoveHandler(UIElement.PointerCaptureLostEvent, lost); seek.RemoveHandler(UIElement.PointerCanceledEvent, lost);
        });
        Ui.KeyboardSeek(seek, () => holding = true, () => _ = model.RunAsync(CommitAsync));
        Sync(); return seek;
    }
}
