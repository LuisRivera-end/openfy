using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text.Json;
using Microsoft.UI.Composition;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Input;
using Microsoft.UI.Text;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Automation.Provider;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Data;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Openfy.Core;
using Openfy.Windows.Services;
using Openfy.Windows.ViewModels;
using Windows.Foundation;
using Windows.System;
using DispatcherQueueTimer = Microsoft.UI.Dispatching.DispatcherQueueTimer;
using Path = System.IO.Path;

namespace Openfy.Windows.Views;

/// <summary>
/// Fullscreen Big Picture music video stage (web twin: MusicVideoStage.vue).
/// Displays a 16:9 letterboxed muted video surface over pure black with auto-hiding overlay controls,
/// synchronized captions, continuous 1:1 vertical scroll into a responsive 16:9 queue grid,
/// and poster/notice fallback when loading or failed.
/// </summary>
public sealed partial class PlayerWindow
{
    private const int VideoChromeFadeMs = 200;
    private const int VideoQueueResolveThrottleMs = 250;
    private const double VideoQueueCardGap = 18;
    private const double VideoQueueSectionMaxWidth = 1360;
    private const double VideoQueueSectionPadX = 32;

    private sealed class VideoCursorGrid : Grid
    {
        public InputCursor? Cursor
        {
            get => ProtectedCursor;
            set => ProtectedCursor = value;
        }
    }

    private VideoCursorGrid? videoStage;
    private InputCursor? videoBlankCursor;
    private ScrollViewer? videoScrollViewer;
    private StackPanel? videoScrollContent;
    private Grid? videoHeroHost;
    private Grid? videoMainGrid;
    private MusicVideoSurface? videoSurface;
    internal MusicVideoSurface? BenchmarkSurface => videoSurface;
    private Border? videoHitArea;
    private Grid? videoPosterHost;
    private Border? videoPosterFrame;
    private Image? videoPosterImage;
    private FrameworkElement? videoPosterFallback;
    private StackPanel? videoLoadingHost;
    private ProgressRing? videoLoadingRing;
    private TextBlock? videoLoadingText;
    private Border? videoErrorBanner;
    private TextBlock? videoErrorText;
    private Border? videoConsentBanner;
    private Grid? videoTopBar;
    private Button? videoCloseButton;
    private TextBlock? videoTitleText;
    private TextBlock? videoArtistText;
    private StackPanel? videoModeStack;
    private RadioButton? videoModeSongRadio;
    private RadioButton? videoModeVideoRadio;
    private Grid? songModeHost;
    private Border? songModePill;
    private StackPanel? songModeStack;
    private RadioButton? songModeSongRadio;
    private RadioButton? songModeVideoRadio;
    private Grid? videoBottomBar;
    private Slider? videoSeek;
    private Button? videoPrevButton;
    private Button? videoPlayButton;
    private PlayLoadingRing? videoPlayRing;
    private Button? videoNextButton;
    private Slider? videoVolume;
    private TextBlock? videoTimeText;
    private VideoChevronButton? videoChevronButton;
    private FrameworkElement? videoChevronIcon;
    private Button? videoRepeatButton;
    private ToggleButton? videoCaptionsButton;
    private ToggleButton? videoQueueButton;
    private ToggleButton? videoFavoriteButton;
    private Button? videoFullscreenButton;
    private Border? videoCaptionContainer;
    private TextBlock? videoCaptionText;

    private readonly record struct VideoQueueCardEntry(FrameworkElement Card, Border Frame);

    private Border? videoBelowHost;
    private TextBlock? videoQueueCountText;
    private TextBlock? videoQueueEmptyText;
    private Grid? videoQueueGrid;
    private readonly Dictionary<string, VideoQueueCardEntry> videoQueueCards = new(StringComparer.Ordinal);
    private readonly List<FrameworkElement> videoQueueOrderedCards = [];
    private readonly List<Border> videoQueueFrames = [];
    private int videoQueueColumns = 3;
    private int videoQueueRealizedTarget;
    private string? videoQueueSignature;

    private DispatcherQueueTimer? videoHideTimer;
    private long lastVideoActivity;
    private DispatcherQueueTimer? videoTapTimer;
    private DispatcherQueueTimer? videoQueueResolveTimer;
    private long videoQueueResolveLastTick;
    private CompositionScopedBatch? videoChromeBatch;
    private TypedEventHandler<object, CompositionBatchCompletedEventArgs>? videoChromeBatchCompleted;
    private int videoChromeGeneration;
    private bool videoIdle;
    private bool videoChromeHidden;
    private bool videoPointerHeld;
    private bool videoMouseHeld;
    private bool videoQueueOpen;
    private bool videoCursorHidden;
    private bool videoErrorAnnounced;
    private bool videoCheckActive;
    private bool videoCheckForcePlay;
    private bool videoCheckForceError;
    private string? videoCheckCaption;
    private string? videoLastTrackToken;
    private Point? videoLastPointer;
    private bool videoDisposed;
    private bool videoInitialized;

    private readonly List<Action> videoDetach = [];

    private bool VideoStageOn => Full && model.VideoStageActive;
    private bool VideoCaptionsAvailable => model.Lyrics is { Status: "synced", Lines.Length: > 0 };
    private double VideoViewportHeight => Math.Max(240, videoStage?.ActualHeight is > 0 and var h ? h : 720);

    private void InitializeVideo(Grid root)
    {
        if (!Full || videoInitialized || pictureCapture == null) return;
        videoInitialized = true;
        TrackArtwork.Service ??= model.Artwork;

        videoSurface = new MusicVideoSurface(
            model,
            () => model.Engine.AudiblePosition,
            () => videoCheckForcePlay || model.Engine.Playing,
            () => model.Engine.Buffering);
        videoSurface.ReadyChanged += OnVideoSurfaceReadyChanged;
        videoSurface.Failed += OnVideoSurfaceFailed;
        videoSurface.IsOnScreen = () => VideoStageOn && !videoDisposed;

        videoStage = new VideoCursorGrid
        {
            Background = Ui.Brush("#000000"),
            Visibility = Visibility.Collapsed,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch
        };
        AutomationProperties.SetName(videoStage, I18n.T("player.videoPlayer"));

        videoScrollViewer = new ScrollViewer
        {
            Background = Ui.Brush("#000000"),
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            VerticalScrollMode = ScrollMode.Auto,
            HorizontalScrollMode = ScrollMode.Disabled,
            ZoomMode = ZoomMode.Disabled,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch
        };

        videoScrollContent = new StackPanel
        {
            Orientation = Orientation.Vertical,
            Background = Ui.Brush("#000000"),
            HorizontalAlignment = HorizontalAlignment.Stretch
        };
        videoScrollViewer.Content = videoScrollContent;

        videoHeroHost = new Grid
        {
            Background = Ui.Brush("#000000"),
            Height = VideoViewportHeight,
            HorizontalAlignment = HorizontalAlignment.Stretch
        };

        videoMainGrid = new Grid
        {
            Background = Ui.Brush("#000000"),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch
        };
        videoHeroHost.Children.Add(videoMainGrid);
        videoScrollContent.Children.Add(videoHeroHost);

        // Layer 1: Win2D 16:9 letterboxed video (swap chain panel, or canvas in check runs), first child so every
        // later layer (poster, chrome, bars, captions) stays above it. Kept Visible and faded via Opacity.
        if (videoSurface.View is FrameworkElement surfaceElement)
        {
            surfaceElement.HorizontalAlignment = HorizontalAlignment.Stretch;
            surfaceElement.VerticalAlignment = VerticalAlignment.Stretch;
            surfaceElement.Opacity = 0;
        }
        videoMainGrid.Children.Add(videoSurface.View);

        // Layer 2: Poster fallback on pure black while loading, without match, or failed.
        videoPosterHost = new Grid
        {
            Background = Ui.Brush("#000000"),
            IsHitTestVisible = false,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch
        };
        var posterArtGrid = new Grid { Background = Ui.Gradient("#28483E", "#151B23") };
        videoPosterFallback = Ui.Icon("disc", 84, Fixed);
        videoPosterFallback.Opacity = .45;
        posterArtGrid.Children.Add(videoPosterFallback);
        videoPosterImage = new Image
        {
            Stretch = Stretch.UniformToFill,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch
        };
        posterArtGrid.Children.Add(videoPosterImage);
        videoPosterFrame = new Border
        {
            Tag = ClayVisuals.KeepGeometryTag,
            Width = 420,
            Height = 420,
            CornerRadius = new(12),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            Child = posterArtGrid
        };
        videoPosterHost.Children.Add(videoPosterFrame);
        videoMainGrid.Children.Add(videoPosterHost);

        // Layer 3: Transparent click / double-click target over the video canvas.
        videoHitArea = new Border
        {
            Background = Ui.Brush("#00000000"),
            IsHitTestVisible = true,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch
        };
        AutomationProperties.SetAccessibilityView(videoHitArea, AccessibilityView.Raw);
        videoMainGrid.Children.Add(videoHitArea);

        // Layer 4: Loading indicator over poster while resolving or buffering first frame.
        videoLoadingRing = new ProgressRing
        {
            IsActive = false,
            Width = 36,
            Height = 36,
            Foreground = Ui.Brush("#FFFFFF"),
            HorizontalAlignment = HorizontalAlignment.Center
        };
        videoLoadingText = Ui.Text(I18n.T("player.videoLoading"), 14, bold: true, Fixed);
        videoLoadingText.Foreground = Ui.Brush("#FFFFFF");
        videoLoadingText.HorizontalAlignment = HorizontalAlignment.Center;
        var loadingPill = new Border
        {
            Tag = ClayVisuals.KeepGeometryTag,
            Background = Ui.Brush("#0A0A0CC4"),
            BorderBrush = Ui.Brush("#FFFFFF3D"),
            BorderThickness = new(1),
            CornerRadius = new(12),
            Padding = new(18, 12, 18, 12),
            Child = new StackPanel
            {
                Spacing = 10,
                HorizontalAlignment = HorizontalAlignment.Center,
                Children = { videoLoadingRing, videoLoadingText }
            }
        };
        videoLoadingHost = new StackPanel
        {
            Visibility = Visibility.Collapsed,
            IsHitTestVisible = false,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            Children = { loadingPill }
        };
        videoMainGrid.Children.Add(videoLoadingHost);

        var consentText = Ui.Text(I18n.T("player.videoConsent"), 14.5, bold: true, Fixed);
        consentText.Foreground = Ui.Brush("#FFFFFF");
        consentText.TextWrapping = TextWrapping.Wrap;
        AutomationProperties.SetLiveSetting(consentText, AutomationLiveSetting.Polite);
        var consentAllow = new Button { Content = I18n.T("player.videoAllow"), HorizontalAlignment = HorizontalAlignment.Center, RequestedTheme = ElementTheme.Dark };
        consentAllow.Click += (_, _) => _ = model.RunAsync(model.AuthorizeMeteredVideoAsync);
        videoConsentBanner = new Border
        {
            Tag = ClayVisuals.KeepGeometryTag,
            Visibility = Visibility.Collapsed,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            MaxWidth = 560,
            Margin = new(16),
            Padding = new(18, 14, 18, 14),
            CornerRadius = new(12),
            Background = Ui.Brush("#0A0A0CE0"),
            Child = new StackPanel { Spacing = 10, Children = { consentText, consentAllow } }
        };
        videoMainGrid.Children.Add(videoConsentBanner);

        // Layer 5: Polite error notice when video fails definitively.
        var errorIcon = CreateVideoSvgIcon(
            ["M12 2a10 10 0 1 0 0 20a10 10 0 1 0 0-20", "M12 8v4", "M12 16h.01"],
            20,
            Ui.Brush("#FF8A80"));
        videoErrorText = Ui.Text(I18n.T("player.videoFailed"), 14.5, bold: true, Fixed);
        videoErrorText.Foreground = Ui.Brush("#FFFFFF");
        videoErrorText.VerticalAlignment = VerticalAlignment.Center;
        AutomationProperties.SetLiveSetting(videoErrorText, AutomationLiveSetting.Polite);
        var errorRow = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 10,
            VerticalAlignment = VerticalAlignment.Center,
            Children = { errorIcon, videoErrorText }
        };
        videoErrorBanner = new Border
        {
            Tag = ClayVisuals.KeepGeometryTag,
            Visibility = Visibility.Collapsed,
            IsHitTestVisible = false,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Bottom,
            MaxWidth = 560,
            Margin = new(16, 0, 16, 132),
            Padding = new(18, 12, 18, 12),
            CornerRadius = new(12),
            Background = Ui.Brush("#0A0A0CE0"),
            BorderBrush = Ui.Brush("#FF8A807A"),
            BorderThickness = new(1),
            Child = errorRow
        };
        videoMainGrid.Children.Add(videoErrorBanner);

        // Layer 6: Synchronized caption pill (decorative; lyrics panel already exists).
        videoCaptionText = new TextBlock
        {
            FontSize = 22,
            FontWeight = FontWeights.Medium,
            Foreground = Ui.Brush("#FFFFFF"),
            TextAlignment = TextAlignment.Center,
            TextWrapping = TextWrapping.Wrap,
            LineHeight = 31
        };
        AutomationProperties.SetAccessibilityView(videoCaptionText, AccessibilityView.Raw);
        videoCaptionContainer = new Border
        {
            Visibility = Visibility.Collapsed,
            IsHitTestVisible = false,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Bottom,
            Margin = new(24, 0, 24, 118),
            MaxWidth = 860,
            Padding = new(14, 6, 14, 6),
            CornerRadius = new(6),
            Background = Ui.Brush("#080808DB"),
            Child = videoCaptionText
        };
        AutomationProperties.SetAccessibilityView(videoCaptionContainer, AccessibilityView.Raw);
        videoMainGrid.Children.Add(videoCaptionContainer);

        // Layer 7: Top bar with gradient scrim (>= 0.62 opacity under text).
        BuildVideoTopBar();
        videoMainGrid.Children.Add(videoTopBar!);

        // Layer 8: Bottom bar with gradient scrim (>= 3:1 icons/text).
        BuildVideoBottomBar();
        videoMainGrid.Children.Add(videoBottomBar!);

        // Section 2: Continuous below-hero queue grid.
        BuildVideoBelowSection();
        videoScrollContent.Children.Add(videoBelowHost!);
        videoStage.Children.Add(videoScrollViewer);

        pictureCapture.Children.Add(videoStage);

        // Timers and event hooks.
        videoHideTimer = DispatcherQueue.CreateTimer();
        videoHideTimer.Interval = TimeSpan.FromMilliseconds(MusicVideo.HideControlsMs);
        videoHideTimer.IsRepeating = false;
        videoHideTimer.Tick += OnVideoHideTimerTick;

        videoTapTimer = DispatcherQueue.CreateTimer();
        videoTapTimer.Interval = DoubleClickDelay();
        videoTapTimer.IsRepeating = false;
        videoTapTimer.Tick += OnVideoTapTimerTick;

        videoQueueResolveTimer = DispatcherQueue.CreateTimer();
        videoQueueResolveTimer.Interval = TimeSpan.FromMilliseconds(VideoQueueResolveThrottleMs);
        videoQueueResolveTimer.IsRepeating = false;
        videoQueueResolveTimer.Tick += OnVideoQueueResolveTimerTick;

        WireVideoEvents(root);
        InitializeSongModeSwitch();
        UpdateSongModeSwitch();
        UpdateVideoStage();
    }

    private void BuildVideoTopBar()
    {
        var topScrim = new LinearGradientBrush
        {
            StartPoint = new(0, 0),
            EndPoint = new(0, 1),
            GradientStops =
            {
                new() { Color = Ui.Brush("#000000DB").Color, Offset = 0.0 },
                new() { Color = Ui.Brush("#000000BD").Color, Offset = 0.50 },
                new() { Color = Ui.Brush("#0000009E").Color, Offset = 0.72 },
                new() { Color = Ui.Brush("#00000000").Color, Offset = 1.0 }
            }
        };

        videoTopBar = new Grid
        {
            Background = topScrim,
            VerticalAlignment = VerticalAlignment.Top,
            Padding = new(20, 18, 20, 48),
            ColumnSpacing = 12
        };
        videoTopBar.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        videoTopBar.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        videoTopBar.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });

        var leftGroup = new Grid { ColumnSpacing = 10, VerticalAlignment = VerticalAlignment.Center };
        leftGroup.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        leftGroup.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });

        videoCloseButton = CreateVideoIconButton("down", I18n.T("player.closeExpanded"), Close, 24);
        leftGroup.Children.Add(videoCloseButton);

        var metaStack = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        videoTitleText = PlayerControls.SingleLine(model.Title, 18, bold: true, Fixed);
        videoTitleText.Foreground = Ui.Brush("#FFFFFF");
        videoArtistText = PlayerControls.SingleLine(model.Artist, 13, palette: Fixed);
        videoArtistText.Foreground = Ui.Brush("#FFFFFFD8");
        metaStack.Children.Add(videoTitleText);
        metaStack.Children.Add(videoArtistText);
        Grid.SetColumn(metaStack, 1);
        leftGroup.Children.Add(metaStack);
        Grid.SetColumn(leftGroup, 0);
        videoTopBar.Children.Add(leftGroup);

        // Centered «Canción | Vídeo» segmented mode switch.
        var modePill = BuildPlaybackModePill(
            "VideoStagePlaybackMode",
            out videoModeStack,
            out videoModeSongRadio,
            out videoModeVideoRadio);
        Grid.SetColumn(modePill, 1);
        videoTopBar.Children.Add(modePill);
    }

    private void InitializeSongModeSwitch()
    {
        if (!Full || header is not Grid top || songModeHost != null) return;
        songModePill = BuildPlaybackModePill(
            "SongStagePlaybackMode",
            out songModeStack,
            out songModeSongRadio,
            out songModeVideoRadio);
        songModePill.Visibility = Visibility.Collapsed;
        songModeHost = new Grid
        {
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center
        };
        songModeHost.Children.Add(songModePill);
        Grid.SetColumn(songModeHost, 1);
        top.Children.Add(songModeHost);
    }

    private Border BuildPlaybackModePill(
        string groupName,
        out StackPanel modeStack,
        out RadioButton songRadio,
        out RadioButton videoRadio)
    {
        var songLabel = new TextBlock
        {
            Text = I18n.T("player.modeSong"),
            FontSize = 13,
            FontWeight = FontWeights.SemiBold,
            VerticalAlignment = VerticalAlignment.Center
        };
        var videoLabel = new TextBlock
        {
            Text = I18n.T("player.modeVideo"),
            FontSize = 13,
            FontWeight = FontWeights.SemiBold,
            VerticalAlignment = VerticalAlignment.Center
        };
        var songBtn = CreateModeRadioButton(songLabel, I18n.T("player.modeSong"), groupName, () => SwitchVideoMode(false));
        var videoBtn = CreateModeRadioButton(videoLabel, I18n.T("player.modeVideo"), groupName, () => SwitchVideoMode(true));
        Ui.PrepareVideoOnIntent(videoBtn, model, () => model.VideoMode ? null : model.CurrentClipId);

        var stack = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 2
        };
        AutomationProperties.SetName(stack, I18n.T("player.playbackMode"));
        stack.Children.Add(songBtn);
        stack.Children.Add(videoBtn);

        KeyEventHandler modeKeyHandler = (_, args) =>
        {
            if (args.Key is VirtualKey.Left or VirtualKey.Right or VirtualKey.Up or VirtualKey.Down)
            {
                args.Handled = true;
                bool targetVideo = !model.VideoMode;
                SwitchVideoMode(targetVideo);
                (targetVideo ? videoBtn : songBtn).Focus(FocusState.Keyboard);
            }
        };
        stack.AddHandler(UIElement.KeyDownEvent, modeKeyHandler, true);
        Ui.OnRelease(stack, () => stack.RemoveHandler(UIElement.KeyDownEvent, modeKeyHandler));

        modeStack = stack;
        songRadio = songBtn;
        videoRadio = videoBtn;
        return new Border
        {
            Tag = ClayVisuals.KeepGeometryTag,
            Background = Ui.Brush("#0000009E"),
            BorderBrush = Ui.Brush("#FFFFFF42"),
            BorderThickness = new(1),
            CornerRadius = new(22),
            Padding = new(3),
            VerticalAlignment = VerticalAlignment.Center,
            HorizontalAlignment = HorizontalAlignment.Center,
            Child = stack
        };
    }

    private RadioButton CreateModeRadioButton(TextBlock label, string accessibleName, string groupName, Action onSelected)
    {
        var template = (ControlTemplate)XamlReader.Load("""
            <ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TargetType="RadioButton">
                <ContentPresenter Content="{TemplateBinding Content}"
                                  HorizontalAlignment="Stretch"
                                  VerticalAlignment="Stretch"/>
            </ControlTemplate>
            """);

        label.HorizontalAlignment = HorizontalAlignment.Center;
        label.VerticalAlignment = VerticalAlignment.Center;
        var pill = new Border
        {
            Tag = ClayVisuals.KeepGeometryTag,
            MinWidth = 76,
            Height = 38,
            Padding = new(16, 0, 16, 0),
            CornerRadius = new(19),
            Child = label
        };

        var radio = new RadioButton
        {
            GroupName = groupName,
            Content = pill,
            Template = template,
            MinWidth = 76,
            Height = 38,
            MinHeight = 38,
            Padding = new(0),
            CornerRadius = new(19),
            BorderThickness = new(0),
            Background = Ui.Brush("#00000000"),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center
        };
        StyleVideoFocus(radio);
        AutomationProperties.SetName(radio, accessibleName);

        bool hovered = false;
        void Paint()
        {
            bool active = radio.IsChecked == true;
            pill.Background = Ui.Brush(active ? "#FFFFFF" : hovered ? "#FFFFFF24" : "#00000000");
            label.Foreground = Ui.Brush(active ? "#0B0B0C" : hovered ? "#FFFFFF" : "#FFFFFFE0");
        }

        RoutedEventHandler clicked = (_, _) => { Paint(); onSelected(); };
        RoutedEventHandler checkedChanged = (_, _) => Paint();
        PointerEventHandler entered = (_, _) => { hovered = true; Paint(); };
        PointerEventHandler exited = (_, _) => { hovered = false; Paint(); };
        radio.Click += clicked;
        radio.Checked += checkedChanged;
        radio.Unchecked += checkedChanged;
        radio.PointerEntered += entered;
        radio.PointerExited += exited;
        Ui.OnRelease(radio, () =>
        {
            radio.Click -= clicked;
            radio.Checked -= checkedChanged;
            radio.Unchecked -= checkedChanged;
            radio.PointerEntered -= entered;
            radio.PointerExited -= exited;
        });
        Paint();
        return radio;
    }

    private void SwitchVideoMode(bool on)
    {
        WakeVideoControls();
        _ = model.RunAsync(() => model.SetVideoModeAsync(on));
    }

    private void BuildVideoBottomBar()
    {
        var bottomScrim = new LinearGradientBrush
        {
            StartPoint = new(0, 0),
            EndPoint = new(0, 1),
            GradientStops =
            {
                new() { Color = Ui.Brush("#00000000").Color, Offset = 0.0 },
                new() { Color = Ui.Brush("#0000009E").Color, Offset = 0.24 },
                new() { Color = Ui.Brush("#000000C4").Color, Offset = 0.48 },
                new() { Color = Ui.Brush("#000000E0").Color, Offset = 1.0 }
            }
        };

        videoBottomBar = new Grid
        {
            Background = bottomScrim,
            VerticalAlignment = VerticalAlignment.Bottom,
            Padding = new(20, 48, 20, 14),
            RowSpacing = 6
        };
        videoBottomBar.RowDefinitions.Add(new() { Height = GridLength.Auto });
        videoBottomBar.RowDefinitions.Add(new() { Height = GridLength.Auto });

        videoSeek = PlayerControls.Seek(model, Fixed,
            scrub: value => videoSurface?.Scrub(TimeSpan.FromSeconds(value)),
            commit: value => videoSurface?.SeekHint(TimeSpan.FromSeconds(value)));
        StyleVideoSlider(videoSeek);
        AutomationProperties.SetName(videoSeek, I18n.T("player.expandedSeek"));
        Grid.SetRow(videoSeek, 0);
        videoBottomBar.Children.Add(videoSeek);

        var row = new Grid { ColumnSpacing = 12 };
        row.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        Grid.SetRow(row, 1);
        videoBottomBar.Children.Add(row);

        // Left group: transport, volume, time.
        var leftGroup = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 4,
            VerticalAlignment = VerticalAlignment.Center
        };
        videoPrevButton = CreateVideoIconButton("previous", I18n.T("player.expandedPrevious"), () => { WakeVideoControls(); _ = model.RunAsync(() => model.AdvanceAsync(-1)); }, 22);
        videoPlayButton = CreateVideoIconButton("play", I18n.T("player.expandedPlay"), () => { WakeVideoControls(); _ = model.RunAsync(model.ToggleAsync); }, 26);
        var videoPlayHost = PlayLoadingRing.Wrap(videoPlayButton, out videoPlayRing);
        videoNextButton = CreateVideoIconButton("next", I18n.T("player.expandedNext"), () => { WakeVideoControls(); _ = model.RunAsync(() => model.AdvanceAsync(1)); }, 22);

        var volIcon = Ui.Icon("volume", 19, Fixed);
        Ui.Tint(volIcon, Ui.Brush("#FFFFFFF5"));
        AutomationProperties.SetAccessibilityView(volIcon, AccessibilityView.Raw);
        videoVolume = PlayerControls.Volume(84, Fixed);
        StyleVideoSlider(videoVolume);
        Ui.Bind(videoVolume, Slider.ValueProperty, model, nameof(model.Volume), BindingMode.TwoWay);
        AutomationProperties.SetName(videoVolume, I18n.T("player.expandedVolume"));
        var volumeRow = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 8,
            Margin = new(8, 0, 8, 0),
            VerticalAlignment = VerticalAlignment.Center,
            Children = { volIcon, videoVolume }
        };

        videoTimeText = PlayerControls.Time(TextAlignment.Left, Fixed);
        videoTimeText.FontSize = 13;
        videoTimeText.Foreground = Ui.Brush("#FFFFFFF5");
        videoTimeText.Margin = new(4, 0, 0, 0);

        leftGroup.Children.Add(videoPrevButton);
        leftGroup.Children.Add(videoPlayHost);
        leftGroup.Children.Add(videoNextButton);
        leftGroup.Children.Add(volumeRow);
        leftGroup.Children.Add(videoTimeText);
        Grid.SetColumn(leftGroup, 0);
        row.Children.Add(leftGroup);

        // Center: queue peek chevron with ExpandCollapse UIA pattern.
        videoChevronIcon = CreateVideoSvgIcon(["M18 15 12 9 6 15"], 18, Ui.Brush("#FFFFFFE0"));
        videoChevronButton = new VideoChevronButton(() => videoQueueOpen, ToggleVideoQueue)
        {
            Width = 44,
            Height = 44,
            MinWidth = 44,
            MinHeight = 44,
            Padding = new(0),
            CornerRadius = new(22),
            BorderThickness = new(1),
            Background = Ui.Brush("#FFFFFF14"),
            BorderBrush = Ui.Brush("#FFFFFF29"),
            Foreground = Ui.Brush("#FFFFFFE0"),
            Content = videoChevronIcon,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center
        };
        StyleVideoFocus(videoChevronButton);
        StyleVideoButtonStates(videoChevronButton);
        AutomationProperties.SetName(videoChevronButton, I18n.T("player.showUpcoming"));
        ToolTipService.SetToolTip(videoChevronButton, I18n.T("player.showUpcoming"));
        RoutedEventHandler chevronClick = (_, _) => ToggleVideoQueue();
        videoChevronButton.Click += chevronClick;
        Ui.OnRelease(videoChevronButton, () => videoChevronButton.Click -= chevronClick);
        Grid.SetColumn(videoChevronButton, 1);
        row.Children.Add(videoChevronButton);

        // Right group: repeat, captions, queue, favorite, fullscreen.
        var rightGroup = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 4,
            VerticalAlignment = VerticalAlignment.Center,
            HorizontalAlignment = HorizontalAlignment.Right
        };

        videoRepeatButton = CreateVideoIconButton("repeat", I18n.T("player.expandedRepeat"), () => { WakeVideoControls(); model.CycleRepeat(); }, 20);
        videoCaptionsButton = CreateVideoToggleButton(
            CreateVideoSvgIcon(["M3 5H21V19H3Z", "M7 13h4", "M13 13h4", "M7 10h2", "M11 10h6"], 20, Ui.Brush("#FFFFFFF5")),
            I18n.T("player.captions"),
            () =>
            {
                if (!VideoCaptionsAvailable) return;
                model.VideoCaptions = videoCaptionsButton!.IsChecked == true;
                if (model.VideoCaptions && model.NeedsLyricsRefresh) _ = model.RunAsync(() => model.LoadLyricsAsync());
                UpdateVideoCaptionsButton();
                UpdateVideoCaption();
                WakeVideoControls();
            });
        videoQueueButton = CreateVideoToggleButton(
            Ui.Icon("queue", 20, Fixed),
            I18n.T("player.expandedQueue"),
            ToggleVideoQueue);
        videoFavoriteButton = CreateVideoToggleButton(
            Ui.Icon("heart", 20, Fixed),
            I18n.T("player.favorite"),
            () =>
            {
                WakeVideoControls();
                if (model.Current is { } current) _ = model.RunAsync(() => model.FavoriteAsync(current));
            },
            isHeart: true);
        videoFullscreenButton = CreateVideoIconButton("expand", I18n.T("player.fullscreen"), ToggleVideoFullscreen, 20);

        rightGroup.Children.Add(videoRepeatButton);
        rightGroup.Children.Add(videoCaptionsButton);
        rightGroup.Children.Add(videoQueueButton);
        rightGroup.Children.Add(videoFavoriteButton);
        rightGroup.Children.Add(videoFullscreenButton);
        Grid.SetColumn(rightGroup, 2);
        row.Children.Add(rightGroup);
    }

    private void BuildVideoBelowSection()
    {
        var belowBg = new LinearGradientBrush
        {
            StartPoint = new(0, 0),
            EndPoint = new(0, 1),
            GradientStops =
            {
                new() { Color = Ui.Brush("#000000").Color, Offset = 0.0 },
                new() { Color = Ui.Brush("#09090D").Color, Offset = 0.14 },
                new() { Color = Ui.Brush("#09090D").Color, Offset = 1.0 }
            }
        };

        var heading = Ui.Heading(I18n.T("player.upNext"), 20);
        heading.Foreground = Ui.Brush("#FFFFFF");
        heading.VerticalAlignment = VerticalAlignment.Center;

        videoQueueCountText = Ui.Text("", 13.5, palette: Fixed);
        videoQueueCountText.Foreground = Ui.Brush("#A1A1AA");
        videoQueueCountText.VerticalAlignment = VerticalAlignment.Center;
        videoQueueCountText.Margin = new(0, 2, 0, 0);

        var headerRow = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 12,
            VerticalAlignment = VerticalAlignment.Center,
            Children = { heading, videoQueueCountText }
        };

        videoQueueEmptyText = Ui.Muted(I18n.T("player.queueEmptyHint"), 14, Fixed);
        videoQueueEmptyText.Foreground = Ui.Brush("#A1A1AA");
        videoQueueEmptyText.TextWrapping = TextWrapping.Wrap;
        videoQueueEmptyText.Visibility = Visibility.Collapsed;

        videoQueueGrid = new Grid
        {
            ColumnSpacing = VideoQueueCardGap,
            RowSpacing = 22,
            HorizontalAlignment = HorizontalAlignment.Stretch
        };

        var inner = new StackPanel
        {
            MaxWidth = VideoQueueSectionMaxWidth,
            Spacing = 20,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            Children = { headerRow, videoQueueEmptyText, videoQueueGrid }
        };

        videoBelowHost = new Border
        {
            Background = belowBg,
            Padding = new(VideoQueueSectionPadX, 28, VideoQueueSectionPadX, 56),
            MinHeight = 360,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            Child = inner
        };
    }

    private double VideoQueueAvailableWidth()
    {
        double stageWidth = videoStage?.ActualWidth is > 0 and var w ? w : 1024;
        return Math.Max(220, Math.Min(VideoQueueSectionMaxWidth, stageWidth - VideoQueueSectionPadX * 2));
    }

    private static double ComputeVideoCardFrameHeight(int cols, double availableWidth)
    {
        double cardWidth = Math.Max(160, (availableWidth - (cols - 1) * VideoQueueCardGap) / cols);
        return Math.Round(cardWidth * 9.0 / 16.0);
    }

    private void UpdateVideoHeroAndGridSizing()
    {
        if (videoDisposed) return;
        double viewportHeight = VideoViewportHeight;
        if (videoHeroHost != null)
            videoHeroHost.Height = viewportHeight;

        double availableWidth = VideoQueueAvailableWidth();
        int cols = VideoScroll.GridColumns(availableWidth);
        if (cols != videoQueueColumns)
        {
            UpdateVideoQueuePanel();
        }
        else if (videoQueueFrames.Count > 0)
        {
            UpdateVideoQueueFrameHeights(ComputeVideoCardFrameHeight(cols, availableWidth));
        }

        if (videoScrollViewer != null)
        {
            UpdateVideoQueueRevealedState(VideoScroll.IsRevealed(videoScrollViewer.VerticalOffset, viewportHeight));
            MaybeRealizeMoreVideoQueueCards();
            RequestVisibleVideoQueueResolve();
        }
    }

    private void OnVideoScrollViewChanged(object? sender, ScrollViewerViewChangedEventArgs args)
    {
        if (videoDisposed || videoScrollViewer == null) return;
        bool revealed = VideoScroll.IsRevealed(videoScrollViewer.VerticalOffset, VideoViewportHeight);
        UpdateVideoQueueRevealedState(revealed);
        if (revealed)
            WakeVideoControls();
        MaybeRealizeMoreVideoQueueCards();
        RequestVisibleVideoQueueResolve();
    }

    private void MaybeRealizeMoreVideoQueueCards()
    {
        if (videoDisposed || videoScrollViewer == null || videoQueueGrid == null) return;
        int total = model.Upcoming.Count;
        if (videoQueueRealizedTarget >= total) return;
        double viewportHeight = videoScrollViewer.ViewportHeight > 0
            ? videoScrollViewer.ViewportHeight
            : VideoViewportHeight;
        if (!VideoScroll.ShouldRealizeMore(videoScrollViewer.VerticalOffset, videoScrollViewer.ScrollableHeight, viewportHeight))
            return;
        videoQueueRealizedTarget = Math.Min(
            total,
            Math.Max(VideoScroll.QueueBatchSize, videoQueueRealizedTarget) + VideoScroll.QueueBatchSize);
        UpdateVideoQueuePanel();
    }

    private static bool IsVideoQueueThumbnailUrl(string? url) =>
        MusicVideo.IsVideoThumbnailUrl(url);

    private QueueCardResult ResolveQueueCardState(SongRow row)
    {
        if (row.Entry is not { Source: "youtube", Song: { } song })
            return MusicVideo.QueueCardState(false, null, null, false, false, null, model.FailedVideoIds);

        string? matchVideoId = model.VideoMatches.TryGetValue(song.VideoId, out var raw)
            ? raw.VideoId
            : null;
        return MusicVideo.QueueCardState(
            isYouTube: true,
            videoType: song.VideoType,
            songVideoId: song.VideoId,
            artworkIsVideoThumbnail: IsVideoQueueThumbnailUrl(song.Artwork),
            resolved: model.IsVideoResolved(song),
            matchVideoId: matchVideoId,
            failedVideoIds: model.FailedVideoIds);
    }

    private string? ResolveQueueVideoThumbnail(SongRow row, QueueCardResult cardState)
    {
        if (cardState.Kind != QueueCardKind.Video || string.IsNullOrEmpty(cardState.VideoId))
            return null;

        if (row.Entry is { Source: "youtube", Song: { } song }
            && string.Equals(cardState.VideoId, song.VideoId, StringComparison.Ordinal)
            && IsVideoQueueThumbnailUrl(song.Artwork))
        {
            return song.Artwork;
        }

        return $"https://i.ytimg.com/vi/{Uri.EscapeDataString(cardState.VideoId)}/hqdefault.jpg";
    }

    private List<YouTubeSong> CollectVisibleQueueSongsToResolve()
    {
        var songs = new List<YouTubeSong>();
        if (videoScrollViewer == null || videoQueueGrid == null || videoScrollContent == null)
            return songs;

        int realizedCount = Math.Min(videoQueueOrderedCards.Count, model.Upcoming.Count);
        if (realizedCount <= 0) return songs;

        int cols = Math.Max(1, videoQueueColumns);
        int totalRows = (realizedCount + cols - 1) / cols;

        double scrollTop = videoScrollViewer.VerticalOffset;
        double viewportHeight = videoScrollViewer.ViewportHeight > 0
            ? videoScrollViewer.ViewportHeight
            : VideoViewportHeight;
        double scrollBottom = scrollTop + viewportHeight;

        double gridTop;
        try
        {
            gridTop = videoQueueGrid.ActualHeight > 0
                ? videoQueueGrid.TransformToVisual(videoScrollContent).TransformPoint(new Point(0, 0)).Y
                : VideoViewportHeight + 76;
        }
        catch
        {
            gridTop = VideoViewportHeight + 76;
        }

        double availableWidth = VideoQueueAvailableWidth();
        double frameHeight = ComputeVideoCardFrameHeight(cols, availableWidth);
        double rowSpacing = videoQueueGrid.RowSpacing;
        double estimatedRowHeight = frameHeight + 58;
        double estimatedRowStride = estimatedRowHeight + rowSpacing;

        int firstVisibleRow = -1;
        int lastVisibleRow = -1;
        for (int r = 0; r < totalRows; r++)
        {
            double rowTop;
            double rowBottom;
            var card = videoQueueOrderedCards[r * cols];
            if (card.ActualHeight > 0)
            {
                try
                {
                    double cardTop = card.TransformToVisual(videoQueueGrid).TransformPoint(new Point(0, 0)).Y;
                    rowTop = gridTop + cardTop;
                    rowBottom = rowTop + card.ActualHeight;
                }
                catch
                {
                    rowTop = gridTop + r * estimatedRowStride;
                    rowBottom = rowTop + estimatedRowHeight;
                }
            }
            else
            {
                rowTop = gridTop + r * estimatedRowStride;
                rowBottom = rowTop + estimatedRowHeight;
            }

            if (rowBottom > scrollTop && rowTop < scrollBottom)
            {
                if (firstVisibleRow < 0) firstVisibleRow = r;
                lastVisibleRow = r;
            }
            else if (rowTop >= scrollBottom)
            {
                break;
            }
        }

        if (firstVisibleRow < 0) return songs;

        int endRow = Math.Min(totalRows - 1, lastVisibleRow + 1);
        int startIndex = firstVisibleRow * cols;
        int endIndex = Math.Min(realizedCount - 1, (endRow + 1) * cols - 1);
        for (int i = startIndex; i <= endIndex; i++)
        {
            var row = model.Upcoming[i];
            if (row.Entry is not { Source: "youtube", Song: { } song }) continue;
            if (model.ShouldRequestVideo(song))
                songs.Add(song);
        }

        return songs;
    }

    private void RequestVisibleVideoQueueResolve()
    {
        if (videoDisposed) return;

        long now = Environment.TickCount64;
        long elapsed = now - videoQueueResolveLastTick;
        if (videoQueueResolveLastTick != 0 && elapsed < VideoQueueResolveThrottleMs)
        {
            if (videoQueueResolveTimer != null && !videoQueueResolveTimer.IsRunning)
            {
                videoQueueResolveTimer.Interval = TimeSpan.FromMilliseconds(Math.Max(16, VideoQueueResolveThrottleMs - elapsed));
                videoQueueResolveTimer.Start();
            }
            return;
        }

        videoQueueResolveTimer?.Stop();
        videoQueueResolveLastTick = now;
        ExecuteVisibleVideoQueueResolve();
    }

    private void OnVideoQueueResolveTimerTick(DispatcherQueueTimer sender, object args)
    {
        sender.Stop();
        if (videoDisposed) return;
        videoQueueResolveLastTick = Environment.TickCount64;
        ExecuteVisibleVideoQueueResolve();
    }

    private void ExecuteVisibleVideoQueueResolve()
    {
        if (!VideoStageOn && !videoCheckActive)
        {
            model.ResolveQueueVideos([]);
            return;
        }
        model.ResolveQueueVideos(CollectVisibleQueueSongsToResolve());
    }

    private int FindQueueIndex(string? queueId, string? fallbackKey)
    {
        for (int i = 0; i < model.Queue.Count; i++)
        {
            var item = model.Queue[i];
            if (queueId != null)
            {
                if (string.Equals(item.Entry.QueueId, queueId, StringComparison.Ordinal))
                    return i;
            }
            else if (fallbackKey != null && string.Equals(item.Key, fallbackKey, StringComparison.Ordinal))
            {
                return i;
            }
        }
        return -1;
    }

    private int FindUpcomingIndex(string? queueId, string? fallbackKey)
    {
        for (int i = 0; i < model.Upcoming.Count; i++)
        {
            var item = model.Upcoming[i];
            if (queueId != null)
            {
                if (string.Equals(item.Entry.QueueId, queueId, StringComparison.Ordinal))
                    return i;
            }
            else if (fallbackKey != null && string.Equals(item.Key, fallbackKey, StringComparison.Ordinal))
            {
                return i;
            }
        }
        return -1;
    }

    private void JumpToVideoQueueItem(string? queueId, string? fallbackKey)
    {
        int idx = FindQueueIndex(queueId, fallbackKey);
        if (idx >= 0)
        {
            _ = model.RunAsync(() => model.JumpAsync(idx));
            ScrollVideoTo(0, immediate: !PictureMotion);
            WakeVideoControls();
        }
    }

    private void ShowVideoQueueItemMenu(string? queueId, string? fallbackKey, FrameworkElement anchor)
    {
        int upcomingIndex = FindUpcomingIndex(queueId, fallbackKey);
        bool canMoveUp = queueId != null && upcomingIndex > 0;
        bool canMoveDown = queueId != null && upcomingIndex >= 0 && upcomingIndex < model.Upcoming.Count - 1;
        bool canRemove = FindQueueIndex(queueId, fallbackKey) >= 0;

        var menu = new MenuFlyout();
        var unhookItems = new List<Action>();
        void AddItem(string label, Action action, bool enabled = true)
        {
            var item = new MenuFlyoutItem { Text = label, IsEnabled = enabled };
            RoutedEventHandler handler = (_, _) => action();
            item.Click += handler;
            unhookItems.Add(() => item.Click -= handler);
            menu.Items.Add(item);
        }

        AddItem(I18n.T("player.moveUp"), () => { if (queueId != null) model.MoveUpcoming(queueId, -1); }, canMoveUp);
        AddItem(I18n.T("player.moveDown"), () => { if (queueId != null) model.MoveUpcoming(queueId, 1); }, canMoveDown);
        AddItem(I18n.T("player.removeFromQueue"), () =>
        {
            int idx = FindQueueIndex(queueId, fallbackKey);
            if (idx >= 0) model.RemoveQueue(idx);
        }, canRemove);
        EventHandler<object>? closed = null;
        closed = (_, _) =>
        {
            menu.Closed -= closed;
            closed = null;
            foreach (var unhook in unhookItems) unhook();
            unhookItems.Clear();
            menu.Items.Clear();
        };
        menu.Closed += closed;
        menu.ShowAt(anchor);
    }

    private VideoQueueCardEntry BuildVideoQueueCard(SongRow row, double frameHeight)
    {
        string? queueId = row.Entry.QueueId;
        string? fallbackKey = row.Key;
        string? fallbackArtwork = row.Artwork;
        var cardState = ResolveQueueCardState(row);
        string? thumbUrl = ResolveQueueVideoThumbnail(row, cardState);
        var frameContent = new Grid();

        var frame = new Border
        {
            Tag = ClayVisuals.KeepGeometryTag,
            Height = frameHeight,
            CornerRadius = new(10),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            Child = frameContent
        };

        if (cardState.Kind == QueueCardKind.Video && thumbUrl != null)
        {
            frame.Background = Ui.Gradient("#22262E", "#121418");
            var placeholder = Ui.Icon("disc", 32, Fixed);
            placeholder.HorizontalAlignment = HorizontalAlignment.Center;
            placeholder.VerticalAlignment = VerticalAlignment.Center;
            placeholder.Opacity = 0.45;
            frameContent.Children.Add(placeholder);

            var image = new Image
            {
                Stretch = Stretch.UniformToFill,
                HorizontalAlignment = HorizontalAlignment.Stretch,
                VerticalAlignment = VerticalAlignment.Stretch
            };
            frameContent.Children.Add(image);

            bool released = false;
            Ui.OnRelease(frame, () => released = true);

            RoutedEventHandler opened = (_, _) => placeholder.Visibility = Visibility.Collapsed;
            ExceptionRoutedEventHandler failed = (_, _) =>
            {
                if (released) return;
                _ = LoadFallbackArtworkAsync();
            };
            image.ImageOpened += opened;
            image.ImageFailed += failed;
            Ui.OnRelease(image, () =>
            {
                image.ImageOpened -= opened;
                image.ImageFailed -= failed;
                image.Source = null;
            });

            var thumb = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage
            {
                UriSource = new Uri(thumbUrl),
                DecodePixelWidth = 480
            };
            if (MemoryTrace.Enabled) MemoryTrace.TrackVideoQueueBitmap(thumb);
            image.Source = thumb;

            async Task LoadFallbackArtworkAsync()
            {
                if (string.IsNullOrEmpty(fallbackArtwork)) return;
                try
                {
                    var result = await model.Artwork.GetAsync(fallbackArtwork, 320);
                    if (released) return;
                    Ui.Cover(image, result.Path, 320, 180, result.Width, result.Height);
                    placeholder.Visibility = Visibility.Collapsed;
                }
                catch
                {
                    if (!released) placeholder.Visibility = Visibility.Visible;
                }
            }
        }
        else
        {
            frame.Background = Ui.Gradient("#1E242B", "#111318");
            frame.BorderBrush = Ui.Brush("#FFFFFF14");
            frame.BorderThickness = new(1);

            var art = new TrackArtwork
            {
                Tag = "dark-surface",
                ArtworkUrl = row.Artwork
            };
            var artBox = new Viewbox
            {
                Width = 76,
                Height = 76,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
                Child = art
            };
            frameContent.Children.Add(artBox);

            if (cardState.Kind == QueueCardKind.Audio)
            {
                var audioIcon = Ui.Icon("music", 12, Fixed);
                Ui.Tint(audioIcon, Ui.Brush("#FFFFFFE0"));
                var audioLabel = Ui.Text(I18n.T("player.audioOnly"), 11, bold: true, Fixed);
                audioLabel.Foreground = Ui.Brush("#FFFFFFE0");
                audioLabel.VerticalAlignment = VerticalAlignment.Center;
                var badge = new Border
                {
                    Tag = ClayVisuals.KeepGeometryTag,
                    Background = Ui.Brush("#000000B8"),
                    BorderBrush = Ui.Brush("#FFFFFF24"),
                    BorderThickness = new(1),
                    CornerRadius = new(6),
                    Padding = new(8, 3, 8, 3),
                    Margin = new(8, 8, 0, 0),
                    HorizontalAlignment = HorizontalAlignment.Left,
                    VerticalAlignment = VerticalAlignment.Top,
                    Child = new StackPanel
                    {
                        Orientation = Orientation.Horizontal,
                        Spacing = 5,
                        VerticalAlignment = VerticalAlignment.Center,
                        Children = { audioIcon, audioLabel }
                    }
                };
                frameContent.Children.Add(badge);
            }
        }

        if (!string.IsNullOrEmpty(row.Length))
        {
            var durationText = Ui.Text(row.Length, 11.5, bold: true, Fixed);
            durationText.Foreground = Ui.Brush("#FFFFFF");
            var durationPill = new Border
            {
                Tag = ClayVisuals.KeepGeometryTag,
                Background = Ui.Brush("#000000CC"),
                CornerRadius = new(4),
                Padding = new(6, 2, 6, 2),
                Margin = new(0, 0, 8, 8),
                HorizontalAlignment = HorizontalAlignment.Right,
                VerticalAlignment = VerticalAlignment.Bottom,
                Child = durationText
            };
            frameContent.Children.Add(durationPill);
        }

        var thumbButton = new Button
        {
            Content = frame,
            Padding = new(0),
            BorderThickness = new(0),
            CornerRadius = new(10),
            Background = Ui.Brush("#00000000"),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            VerticalContentAlignment = VerticalAlignment.Stretch
        };
        StyleVideoFocus(thumbButton);
        var thumbStates = StateBrushes.Register(thumbButton,
            "ButtonBackgroundPointerOver", "ButtonBackgroundPressed");
        thumbStates
            .Set(Ui.Brush("#FFFFFF14").Color, "ButtonBackgroundPointerOver")
            .Set(Ui.Brush("#FFFFFF24").Color, "ButtonBackgroundPressed");
        AutomationProperties.SetName(thumbButton, I18n.T("player.listenItem", ("title", row.Title)));
        RoutedEventHandler thumbClick = (_, _) => JumpToVideoQueueItem(queueId, fallbackKey);
        thumbButton.Click += thumbClick;
        Ui.OnRelease(thumbButton, () => thumbButton.Click -= thumbClick);

        var titleText = new TextBlock
        {
            Text = row.Title,
            FontSize = 14,
            FontWeight = FontWeights.SemiBold,
            Foreground = Ui.Brush("#FFFFFF"),
            MaxLines = 2,
            TextWrapping = TextWrapping.Wrap,
            TextTrimming = TextTrimming.CharacterEllipsis
        };
        var artistText = PlayerControls.SingleLine(row.Artist, 12.5, palette: Fixed);
        artistText.Foreground = Ui.Brush("#A1A1AA");

        var copyStack = new StackPanel
        {
            Spacing = 3,
            Background = Ui.Brush("#00000000"),
            Children = { titleText, artistText }
        };
        TappedEventHandler copyTap = (_, _) => JumpToVideoQueueItem(queueId, fallbackKey);
        copyStack.Tapped += copyTap;
        Ui.OnRelease(copyStack, () => copyStack.Tapped -= copyTap);

        var menuButton = new Button
        {
            Content = "⋯",
            Width = 34,
            Height = 34,
            MinWidth = 34,
            MinHeight = 34,
            Padding = new(0),
            CornerRadius = new(17),
            BorderThickness = new(0),
            Background = Ui.Brush("#00000000"),
            Foreground = Ui.Brush("#A1A1AA"),
            VerticalAlignment = VerticalAlignment.Top
        };
        StyleVideoButtonStates(menuButton);
        StyleVideoFocus(menuButton);
        AutomationProperties.SetName(menuButton, I18n.T("player.itemOptions", ("title", row.Title)));
        ToolTipService.SetToolTip(menuButton, I18n.T("player.moreOptions"));
        RoutedEventHandler menuClick = (_, _) => ShowVideoQueueItemMenu(queueId, fallbackKey, menuButton);
        menuButton.Click += menuClick;
        Ui.OnRelease(menuButton, () => menuButton.Click -= menuClick);

        var metaRow = new Grid
        {
            Margin = new(2, 8, 0, 0),
            ColumnSpacing = 6
        };
        metaRow.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        metaRow.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        metaRow.Children.Add(copyStack);
        Grid.SetColumn(menuButton, 1);
        metaRow.Children.Add(menuButton);

        var card = new Grid();
        card.RowDefinitions.Add(new() { Height = GridLength.Auto });
        card.RowDefinitions.Add(new() { Height = GridLength.Auto });
        card.Children.Add(thumbButton);
        Grid.SetRow(metaRow, 1);
        card.Children.Add(metaRow);
        return new VideoQueueCardEntry(card, frame);
    }

    private Button CreateVideoIconButton(string icon, string label, Action action, double iconSize)
    {
        var button = Ui.IconButton(icon, label, action, 44, Fixed);
        Ui.SetIcon(button, icon, iconSize);
        button.Foreground = Ui.Brush("#FFFFFFF5");
        Ui.Tint((FrameworkElement)button.Content, button.Foreground);
        StyleVideoButtonStates(button);
        StyleVideoFocus(button);
        return button;
    }

    private ToggleButton CreateVideoToggleButton(FrameworkElement icon, string label, Action onToggle, bool isHeart = false)
    {
        var dot = new Ellipse
        {
            Width = 4,
            Height = 4,
            Fill = Ui.Brush("#1ED760"),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Bottom,
            RenderTransform = new TranslateTransform { Y = 5 },
            Visibility = Visibility.Collapsed
        };
        var content = new Grid
        {
            IsHitTestVisible = false,
            Padding = new Thickness(0, 6, 0, 6),
            Children = { icon, dot }
        };
        var button = new ToggleButton
        {
            Width = 44,
            Height = 44,
            MinWidth = 44,
            MinHeight = 44,
            Padding = new(0),
            CornerRadius = new(22),
            BorderThickness = new(1),
            Background = Ui.Brush("#00000000"),
            BorderBrush = Ui.Brush("#00000000"),
            Foreground = Ui.Brush("#FFFFFFF5"),
            Content = content,
            Tag = (icon, dot, isHeart)
        };
        AutomationProperties.SetName(button, label);
        ToolTipService.SetToolTip(button, label);

        var states = StateBrushes.Register(button,
            "ToggleButtonBackgroundPointerOver", "ToggleButtonBackgroundPressed",
            "ToggleButtonBackgroundChecked", "ToggleButtonBackgroundCheckedPointerOver", "ToggleButtonBackgroundCheckedPressed",
            "ToggleButtonBorderBrushPointerOver", "ToggleButtonBorderBrushPressed",
            "ToggleButtonBorderBrushChecked", "ToggleButtonBorderBrushCheckedPointerOver", "ToggleButtonBorderBrushCheckedPressed",
            "ToggleButtonForegroundPointerOver", "ToggleButtonForegroundPressed",
            "ToggleButtonForegroundChecked", "ToggleButtonForegroundCheckedPointerOver", "ToggleButtonForegroundCheckedPressed");
        states
            .Set(Ui.Brush("#FFFFFF24").Color, "ToggleButtonBackgroundPointerOver", "ToggleButtonBackgroundCheckedPointerOver")
            .Set(Ui.Brush("#FFFFFF3D").Color, "ToggleButtonBackgroundPressed", "ToggleButtonBackgroundCheckedPressed")
            .Set(Ui.Brush("#1ED76029").Color, "ToggleButtonBackgroundChecked")
            .Set(Ui.Brush("#00000000").Color, "ToggleButtonBorderBrushPointerOver", "ToggleButtonBorderBrushPressed")
            .Set(Ui.Brush("#1ED7606B").Color, "ToggleButtonBorderBrushChecked", "ToggleButtonBorderBrushCheckedPointerOver", "ToggleButtonBorderBrushCheckedPressed")
            .Set(Ui.Brush("#FFFFFF").Color, "ToggleButtonForegroundPointerOver", "ToggleButtonForegroundPressed")
            .Set(Ui.Brush("#1ED760").Color, "ToggleButtonForegroundChecked", "ToggleButtonForegroundCheckedPointerOver", "ToggleButtonForegroundCheckedPressed");

        StyleVideoFocus(button);

        RoutedEventHandler clickHandler = (_, _) => onToggle();
        button.Click += clickHandler;
        Ui.OnRelease(button, () => button.Click -= clickHandler);
        PaintVideoToggleButton(button, false);
        return button;
    }

    private static void PaintVideoToggleButton(ToggleButton? button, bool active)
    {
        if (button == null) return;
        button.IsChecked = active;
        var brush = Ui.Brush(active ? "#1ED760" : "#FFFFFFF5");
        button.Foreground = brush;
        if (button.Tag is ValueTuple<FrameworkElement, Ellipse, bool> meta)
        {
            Ui.Tint(meta.Item1, brush);
            meta.Item2.Visibility = active ? Visibility.Visible : Visibility.Collapsed;
            if (meta.Item3 && meta.Item1 is Viewbox box && box.Child is Panel shapes)
            {
                foreach (var shape in shapes.Children.OfType<Shape>())
                    shape.Fill = active ? brush : null;
            }
        }
    }

    private static void StyleVideoButtonStates(ButtonBase button)
    {
        var states = StateBrushes.Register(button,
            "ButtonBackgroundPointerOver", "ButtonBackgroundPressed",
            "ButtonForegroundPointerOver", "ButtonForegroundPressed");
        states
            .Set(Ui.Brush("#FFFFFF24").Color, "ButtonBackgroundPointerOver")
            .Set(Ui.Brush("#FFFFFF3D").Color, "ButtonBackgroundPressed")
            .Set(Ui.Brush("#FFFFFF").Color, "ButtonForegroundPointerOver", "ButtonForegroundPressed");
    }

    private static void StyleVideoSlider(Slider slider)
    {
        slider.Resources["SliderTrackThemeHeight"] = 4d;
        slider.Resources["SliderThumbThemeWidth"] = 14d;
        slider.Resources["SliderThumbThemeHeight"] = 14d;
        slider.Resources["SliderTrackFill"] = Ui.Brush("#FFFFFF6B");
        slider.Resources["SliderTrackFillPointerOver"] = Ui.Brush("#FFFFFF8C");
        slider.Resources["SliderTrackFillPressed"] = Ui.Brush("#FFFFFF8C");
        slider.Resources["SliderTrackValueFill"] = Ui.Brush("#FFFFFF");
        slider.Resources["SliderTrackValueFillPointerOver"] = Ui.Brush("#FFFFFF");
        slider.Resources["SliderTrackValueFillPressed"] = Ui.Brush("#FFFFFF");
        slider.Resources["SliderThumbBackground"] = Ui.Brush("#FFFFFF");
        slider.Resources["SliderThumbBackgroundPointerOver"] = Ui.Brush("#FFFFFF");
        slider.Resources["SliderThumbBackgroundPressed"] = Ui.Brush("#FFFFFF");
        StyleVideoFocus(slider);
    }

    private static void StyleVideoFocus(Control control)
    {
        control.UseSystemFocusVisuals = true;
        control.FocusVisualPrimaryBrush = Ui.Brush("#FFFFFF");
        control.FocusVisualPrimaryThickness = new(2);
        control.FocusVisualSecondaryBrush = Ui.Brush("#0E7A34");
        control.FocusVisualSecondaryThickness = new(2);
        control.FocusVisualMargin = new(-2);
    }

    private static FrameworkElement CreateVideoSvgIcon(string[] paths, double size, Brush stroke)
    {
        var canvas = new Canvas { Width = 24, Height = 24 };
        foreach (string data in paths)
        {
            var path = (Microsoft.UI.Xaml.Shapes.Path)XamlReader.Load(
                "<Path xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\" Data=\"" + data + "\" />");
            path.Stroke = stroke;
            path.StrokeThickness = 1.9;
            path.StrokeStartLineCap = PenLineCap.Round;
            path.StrokeEndLineCap = PenLineCap.Round;
            path.StrokeLineJoin = PenLineJoin.Round;
            canvas.Children.Add(path);
        }
        return new Viewbox { Child = canvas, Width = size, Height = size, IsHitTestVisible = false };
    }

    private void WireVideoEvents(Grid root)
    {
        if (videoStage == null || videoTopBar == null || videoBottomBar == null || videoHitArea == null) return;

        void Track(Action subscribe, Action unsubscribe)
        {
            subscribe();
            videoDetach.Add(unsubscribe);
        }

        PointerEventHandler stageMoved = (_, args) =>
        {
            if (!VideoStageOn && !videoCheckActive) return;
            var pos = args.GetCurrentPoint(videoStage).Position;
            if (videoLastPointer == pos) return;
            videoLastPointer = pos;
            videoSurface?.NotePointerMove();
            // Already awake with the hide timer armed: only refresh the activity timestamp, no other work.
            if (!videoIdle && !videoChromeHidden && videoHideTimer?.IsRunning == true)
            {
                lastVideoActivity = Environment.TickCount64;
                return;
            }
            WakeVideoControls();
        };
        PointerEventHandler stagePressed = (_, args) =>
        {
            if (!VideoStageOn && !videoCheckActive) return;
            videoPointerHeld = true;
            videoMouseHeld = args.Pointer.PointerDeviceType == PointerDeviceType.Mouse;
            WakeVideoControls();
        };
        PointerEventHandler stageReleased = (_, _) =>
        {
            videoPointerHeld = false;
            videoMouseHeld = false;
            if (VideoStageOn || videoCheckActive) WakeVideoControls();
        };
        PointerEventHandler stageExited = (_, args) =>
        {
            var pos = args.GetCurrentPoint(videoStage).Position;
            if (pos.X >= 0 && pos.Y >= 0 && pos.X < videoStage.ActualWidth && pos.Y < videoStage.ActualHeight) return;
            videoPointerHeld = false;
            videoMouseHeld = false;
        };
        PointerEventHandler stageWheel = (_, _) => { if (VideoStageOn) WakeVideoControls(); };
        TappedEventHandler screenTapped = (_, args) =>
        {
            if (!VideoStageOn) return;
            WakeVideoControls();
            if (args.PointerDeviceType == PointerDeviceType.Mouse)
            {
                if (videoTapTimer != null)
                {
                    videoTapTimer.Stop();
                    videoTapTimer.Interval = DoubleClickDelay();
                    videoTapTimer.Start();
                }
            }
            else
            {
                _ = model.RunAsync(model.ToggleAsync);
            }
        };
        DoubleTappedEventHandler screenDoubleTapped = (_, args) =>
        {
            if (!VideoStageOn) return;
            videoTapTimer?.Stop();
            if (args.PointerDeviceType == PointerDeviceType.Mouse) ToggleVideoFullscreen();
        };
        RoutedEventHandler rootLoaded = (_, _) => UpdateVideoStage();
        TypedEventHandler<AppWindow, AppWindowChangedEventArgs> appWindowChanged = (_, args) =>
        {
            if (videoDisposed) return;
            if (args.DidPresenterChange) UpdateVideoFullscreenButton();
            if (args.DidVisibilityChange || args.DidPresenterChange || args.DidSizeChange) UpdateVideoStage();
        };
        TypedEventHandler<object, WindowActivatedEventArgs> windowActivated = (_, args) =>
        {
            if (videoDisposed) return;
            if (args.WindowActivationState == WindowActivationState.Deactivated)
            {
                videoPointerHeld = false;
                videoMouseHeld = false;
                SetVideoCursorHidden(false);
                UpdateVideoStage();
            }
            else
            {
                UpdateVideoStage();
                if (VideoStageOn && !videoCheckActive) WakeVideoControls();
            }
        };

        PropertyChangedEventHandler modelPropertyChanged = (_, args) => OnVideoModelPropertyChanged(args);
        Action lyricsChanged = () =>
        {
            if (videoDisposed || (!VideoStageOn && !videoCheckActive)) return;
            UpdateVideoCaptionsButton();
            UpdateVideoCaption();
        };
        Action artworkChanged = () =>
        {
            if (videoDisposed || (!VideoStageOn && !videoCheckActive)) return;
            UpdateVideoPoster();
        };
        Action queueChanged = () =>
        {
            if (videoDisposed || (!VideoStageOn && !videoCheckActive)) return;
            UpdateVideoQueuePanel();
        };

        Track(() => videoStage.AddHandler(UIElement.PointerMovedEvent, stageMoved, true),
              () => videoStage.RemoveHandler(UIElement.PointerMovedEvent, stageMoved));
        Track(() => videoStage.AddHandler(UIElement.PointerPressedEvent, stagePressed, true),
              () => videoStage.RemoveHandler(UIElement.PointerPressedEvent, stagePressed));
        Track(() => videoStage.AddHandler(UIElement.PointerReleasedEvent, stageReleased, true),
              () => videoStage.RemoveHandler(UIElement.PointerReleasedEvent, stageReleased));
        Track(() => videoStage.AddHandler(UIElement.PointerCanceledEvent, stageReleased, true),
              () => videoStage.RemoveHandler(UIElement.PointerCanceledEvent, stageReleased));
        Track(() => videoStage.AddHandler(UIElement.PointerCaptureLostEvent, stageReleased, true),
              () => videoStage.RemoveHandler(UIElement.PointerCaptureLostEvent, stageReleased));
        Track(() => videoStage.AddHandler(UIElement.PointerExitedEvent, stageExited, true),
              () => videoStage.RemoveHandler(UIElement.PointerExitedEvent, stageExited));
        Track(() => videoStage.AddHandler(UIElement.PointerWheelChangedEvent, stageWheel, true),
              () => videoStage.RemoveHandler(UIElement.PointerWheelChangedEvent, stageWheel));
        SizeChangedEventHandler stageSized = (_, _) => UpdateVideoHeroAndGridSizing();
        Track(() => videoStage.SizeChanged += stageSized, () => videoStage.SizeChanged -= stageSized);
        if (videoScrollViewer != null)
            Track(() => videoScrollViewer.ViewChanged += OnVideoScrollViewChanged, () => videoScrollViewer.ViewChanged -= OnVideoScrollViewChanged);
        Track(() => videoHitArea.Tapped += screenTapped, () => videoHitArea.Tapped -= screenTapped);
        Track(() => videoHitArea.DoubleTapped += screenDoubleTapped, () => videoHitArea.DoubleTapped -= screenDoubleTapped);
        Track(() => root.Loaded += rootLoaded, () => root.Loaded -= rootLoaded);
        Track(() => AppWindow.Changed += appWindowChanged, () => AppWindow.Changed -= appWindowChanged);
        Track(() => Activated += windowActivated, () => Activated -= windowActivated);
        Track(() => model.PropertyChanged += modelPropertyChanged, () => model.PropertyChanged -= modelPropertyChanged);
        Track(() => model.LyricsChanged += lyricsChanged, () => model.LyricsChanged -= lyricsChanged);
        Track(() => model.ArtworkChanged += artworkChanged, () => model.ArtworkChanged -= artworkChanged);
        Track(() => model.QueueChanged += queueChanged, () => model.QueueChanged -= queueChanged);
    }

    private void OnVideoModelPropertyChanged(PropertyChangedEventArgs args)
    {
        if (videoDisposed || (!VideoStageOn && !videoCheckActive)) return;
        switch (args.PropertyName)
        {
            case nameof(model.Position):
            case nameof(model.Duration):
                UpdateVideoTime();
                UpdateVideoCaption();
                break;
            case nameof(model.Playing):
            case nameof(model.Buffering):
            case nameof(model.PlayLabel):
            case nameof(model.RepeatMode):
                UpdateVideoPlaybackControls();
                EvaluateVideoHideTimer();
                break;
            case nameof(model.Current):
            case nameof(model.Title):
            case nameof(model.Artist):
                UpdateVideoStage();
                break;
            case nameof(model.Library):
                UpdateVideoFavoriteButton();
                break;
        }
    }

    internal (bool StageActive, int QueueCards, int QueueGridChildren, int QueueRealizedTarget, uint FrameWidth, uint FrameHeight, bool SourceAttached) GetVideoMemorySnapshot() =>
        (videoStage?.Visibility == Visibility.Visible,
         videoQueueCards.Count,
         videoQueueGrid?.Children.Count ?? 0,
         videoQueueRealizedTarget,
         videoSurface?.FrameWidth ?? 0,
         videoSurface?.FrameHeight ?? 0,
         videoSurface?.SourceAttached ?? false);

    private void UpdateVideoStage()
    {
        if (videoDisposed || videoStage == null) return;

        bool wasOn = videoStage.Visibility == Visibility.Visible;
        bool on = VideoStageOn || videoCheckActive;
        if (!on)
        {
            ScrollVideoTo(0, immediate: true);
            UpdateVideoQueueRevealedState(false);
            videoHideTimer?.Stop();
            videoTapTimer?.Stop();
            videoQueueResolveTimer?.Stop();
            model.ResolveQueueVideos([]);
            SetVideoCursorHidden(false);
            videoIdle = false;
            ApplyVideoChromeVisibility(false, immediate: true);
            RestoreFocusFromVideoStage();
            videoStage.Visibility = Visibility.Collapsed;
            ReleaseVideo();
            if (wasOn && MemoryTrace.Enabled) MemoryTrace.RecordStage(false);
            return;
        }

        videoStage.Visibility = Visibility.Visible;
        if (videoHeroHost != null) videoHeroHost.Height = VideoViewportHeight;

        string? token = model.Current?.Entry.QueueId ?? model.Current?.Key;
        if (!string.Equals(token, videoLastTrackToken, StringComparison.Ordinal))
        {
            videoLastTrackToken = token;
            videoErrorAnnounced = false;
        }
        if (!model.VideoFailed) videoErrorAnnounced = false;

        if (videoTitleText != null) videoTitleText.Text = model.Title;
        if (videoArtistText != null) videoArtistText.Text = model.Artist;

        UpdateVideoModeSwitch();
        UpdateVideoPlaybackControls();
        UpdateVideoTime();
        UpdateVideoCaptionsButton();
        UpdateVideoCaption();
        UpdateVideoFavoriteButton();
        UpdateVideoFullscreenButton();
        UpdateVideoPoster();
        UpdateVideoQueuePanel();

        if (!videoCheckActive)
        {
            bool minimized = AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Minimized };
            bool windowVisible = !hidden && !minimized && AppWindow.IsVisible && Visible;
            string? videoId = model.LoadedVideo?.VideoId;
            if (windowVisible && !model.VideoFailed && !string.IsNullOrEmpty(videoId))
            {
                videoSurface?.Load(videoId);
            }
            else
            {
                ReleaseVideo();
            }
            // A counterpart may be waiting for its own audio deck to be selected.
            model.VideoWindowVisible = windowVisible;
        }

        UpdateVideoVisualState();
        EvaluateVideoHideTimer();
        if (!wasOn && MemoryTrace.Enabled) MemoryTrace.RecordStage(true);
    }

    private static bool IsFocusInside(DependencyObject? focused, DependencyObject? container)
    {
        if (focused == null || container == null) return false;
        DependencyObject? cursor = focused;
        while (cursor != null)
        {
            if (ReferenceEquals(cursor, container)) return true;
            cursor = VisualTreeHelper.GetParent(cursor);
        }
        return false;
    }

    private FocusState? GetSongModeFocusState()
    {
        if (songModeStack?.XamlRoot == null || hidden) return null;
        var focused = FocusManager.GetFocusedElement(songModeStack.XamlRoot) as DependencyObject;
        if (!IsFocusInside(focused, songModeStack)) return null;
        return focused is Control { FocusState: FocusState.Keyboard }
            ? FocusState.Keyboard
            : FocusState.Programmatic;
    }

    private void RestoreFocusToVideoStage(FocusState? targetState)
    {
        if (targetState is not { } state || videoStage?.Visibility != Visibility.Visible || hidden) return;
        (model.VideoMode ? videoModeVideoRadio : videoModeSongRadio)?.Focus(state);
    }

    private void RestoreFocusFromVideoStage()
    {
        if (videoStage?.XamlRoot == null || layer.Visibility != Visibility.Visible || hidden) return;
        var focused = FocusManager.GetFocusedElement(videoStage.XamlRoot) as DependencyObject;
        if (!IsFocusInside(focused, videoStage)) return;

        FocusState targetState = focused is Control { FocusState: FocusState.Keyboard }
            ? FocusState.Keyboard
            : FocusState.Programmatic;
        if (IsFocusInside(focused, videoModeStack) && songModePill?.Visibility == Visibility.Visible)
        {
            (model.VideoMode ? songModeVideoRadio : songModeSongRadio)?.Focus(targetState);
            return;
        }
        if (play.IsEnabled && play.Visibility == Visibility.Visible)
        {
            play.Focus(targetState);
            return;
        }
        if (header is Grid headerGrid)
        {
            var closeButton = headerGrid.Children.OfType<Control>()
                .FirstOrDefault(control => control.IsEnabled && control.Visibility == Visibility.Visible);
            closeButton?.Focus(targetState);
        }
    }

    private void ReleaseVideo()
    {
        if (videoDisposed) return;
        model.VideoWindowVisible = false;
        videoSurface?.Release();
        videoHideTimer?.Stop();
        videoTapTimer?.Stop();
        SetVideoCursorHidden(false);
        UpdateVideoVisualState();
    }

    private void DisposeVideo()
    {
        if (videoDisposed) return;
        model.VideoWindowVisible = false;
        videoDisposed = true;
        videoQueueSignature = null;
        videoQueueRealizedTarget = 0;
        videoQueueResolveLastTick = 0;
        model.ResolveQueueVideos([]);
        ClearVideoQueueGrid();
        CancelVideoChromeBatch();
        SetVideoCursorHidden(false);
        videoBlankCursor?.Dispose();
        videoBlankCursor = null;
        if (videoHideTimer != null)
        {
            videoHideTimer.Stop();
            videoHideTimer.Tick -= OnVideoHideTimerTick;
            videoHideTimer = null;
        }
        if (videoTapTimer != null)
        {
            videoTapTimer.Stop();
            videoTapTimer.Tick -= OnVideoTapTimerTick;
            videoTapTimer = null;
        }
        if (videoQueueResolveTimer != null)
        {
            videoQueueResolveTimer.Stop();
            videoQueueResolveTimer.Tick -= OnVideoQueueResolveTimerTick;
            videoQueueResolveTimer = null;
        }
        foreach (var detach in videoDetach)
        {
            try { detach(); } catch { }
        }
        videoDetach.Clear();
        if (videoSurface != null)
        {
            videoSurface.ReadyChanged -= OnVideoSurfaceReadyChanged;
            videoSurface.Failed -= OnVideoSurfaceFailed;
            videoSurface.Dispose();
            videoSurface = null;
        }
    }

    private void ToggleVideoCaptions()
    {
        if (!VideoStageOn || !VideoCaptionsAvailable) return;
        model.VideoCaptions = !model.VideoCaptions;
        if (model.VideoCaptions && model.NeedsLyricsRefresh) _ = model.RunAsync(() => model.LoadLyricsAsync());
        UpdateVideoCaptionsButton();
        UpdateVideoCaption();
        WakeVideoControls();
    }

    private bool HandleVideoKey(VirtualKey key)
    {
        if (!VideoStageOn) return false;
        if (key == VirtualKey.Escape)
        {
            if (videoQueueOpen)
            {
                SetVideoQueueOpen(false);
                return true;
            }
            return false;
        }
        if (IsModifierOnlyKey(key)) return false;
        if (IsPassthroughMediaKey(key))
        {
            WakeVideoControls();
            return false;
        }

        if (videoChromeHidden)
        {
            WakeVideoControls();
            videoCloseButton?.Focus(FocusState.Keyboard);
            return true;
        }

        WakeVideoControls();
        return false;
    }

    private static bool IsPassthroughMediaKey(VirtualKey key) =>
        key == VirtualKey.F11 || (int)key is >= 0xAD and <= 0xB3;

    private static bool IsModifierOnlyKey(VirtualKey key) => key is
        VirtualKey.Shift or VirtualKey.LeftShift or VirtualKey.RightShift or
        VirtualKey.Control or VirtualKey.LeftControl or VirtualKey.RightControl or
        VirtualKey.Menu or VirtualKey.LeftMenu or VirtualKey.RightMenu or
        VirtualKey.LeftWindows or VirtualKey.RightWindows;

    private void OnVideoSurfaceReadyChanged()
    {
        if (videoDisposed) return;
        UpdateVideoVisualState();
    }

    private void OnVideoSurfaceFailed(string videoId)
    {
        if (videoDisposed || videoCheckActive) return;
        _ = MarkVideoFailedAndRefreshAsync(videoId);
    }

    private async Task MarkVideoFailedAndRefreshAsync(string videoId)
    {
        try
        {
            await model.RunAsync(() => model.MarkVideoFailedAsync(videoId));
        }
        finally
        {
            if (!videoDisposed) UpdateVideoVisualState();
        }
    }

    private void UpdateVideoVisualState()
    {
        if (videoSurface == null || videoPosterHost == null || videoLoadingHost == null || videoLoadingRing == null || videoErrorBanner == null)
            return;

        bool failed = videoCheckActive ? videoCheckForceError : model.VideoFailed;
        bool hasVideoTarget = videoCheckActive
            ? !string.IsNullOrEmpty(videoSurface.VideoId)
            : !string.IsNullOrEmpty(model.LoadedVideo?.VideoId);
        bool ready = !failed && videoSurface.Ready;
        bool loading = !failed && (hasVideoTarget ? !ready : (!videoCheckActive && model.VideoAccess == "stream" && (model.VideoResolvingCurrent || model.HasPendingVideoTarget)));

        videoSurface.View.Opacity = failed || !hasVideoTarget ? 0 : 1;
        videoPosterHost.Visibility = !ready ? Visibility.Visible : Visibility.Collapsed;
        if (videoPosterFrame != null) videoPosterFrame.Opacity = failed || loading ? 0.55 : 0.9;
        if (videoPosterFallback != null)
            videoPosterFallback.Visibility = !failed && string.IsNullOrEmpty(model.Cover) ? Visibility.Visible : Visibility.Collapsed;

        if (loading)
        {
            videoLoadingHost.Visibility = Visibility.Visible;
            videoLoadingRing.IsActive = true;
        }
        else
        {
            videoLoadingRing.IsActive = false;
            videoLoadingHost.Visibility = Visibility.Collapsed;
        }

        if (videoConsentBanner != null)
            videoConsentBanner.Visibility = !videoCheckActive && model.VideoAccess == "consent" ? Visibility.Visible : Visibility.Collapsed;
        videoErrorBanner.Margin = new(16, 0, 16, videoChromeHidden ? 48 : 132);
        videoErrorBanner.Visibility = failed ? Visibility.Visible : Visibility.Collapsed;
        if (failed && !videoErrorAnnounced && videoErrorText != null)
        {
            videoErrorAnnounced = true;
            FrameworkElementAutomationPeer.FromElement(videoErrorText)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
        }
    }

    private void UpdateVideoPoster()
    {
        if (videoPosterImage == null) return;
        bool hasCover = !string.IsNullOrEmpty(model.Cover);
        if (hasCover)
            Ui.Cover(videoPosterImage, model.Cover, 420, 420);
        else
            videoPosterImage.Source = null;
        bool failed = videoCheckActive ? videoCheckForceError : model.VideoFailed;
        if (videoPosterFallback != null)
            videoPosterFallback.Visibility = !failed && !hasCover ? Visibility.Visible : Visibility.Collapsed;
    }

    private void UpdateSongModeSwitch()
    {
        if (songModePill == null || songModeSongRadio == null || songModeVideoRadio == null) return;
        bool available = model.VideoOptionAvailable;
        songModePill.Visibility = available ? Visibility.Visible : Visibility.Collapsed;
        bool videoOn = model.VideoMode;
        songModeSongRadio.IsChecked = !videoOn;
        songModeVideoRadio.IsChecked = videoOn;
        songModeSongRadio.IsTabStop = available && !videoOn;
        songModeVideoRadio.IsTabStop = available && videoOn;
    }

    private void UpdateVideoModeSwitch()
    {
        if (videoModeSongRadio == null || videoModeVideoRadio == null) return;
        bool videoOn = model.VideoMode || videoCheckActive;
        videoModeSongRadio.IsChecked = !videoOn;
        videoModeVideoRadio.IsChecked = videoOn;
        if (!videoChromeHidden)
        {
            videoModeSongRadio.IsTabStop = !videoOn;
            videoModeVideoRadio.IsTabStop = videoOn;
        }
    }

    private void UpdateVideoPlaybackControls()
    {
        bool hasTrack = model.Current != null;
        if (videoPlayButton != null)
        {
            videoPlayButton.IsEnabled = hasTrack;
            bool activeIcon = model.Playing || model.Buffering;
            string playIcon = activeIcon ? "pause" : "play";
            if (!string.Equals(videoPlayButton.Tag as string, playIcon, StringComparison.Ordinal))
            {
                Ui.SetIcon(videoPlayButton, playIcon, 26);
                Ui.Tint((FrameworkElement)videoPlayButton.Content, videoPlayButton.Foreground);
            }
            videoPlayRing?.Update(
                model.Buffering && hasTrack,
                44,
                22,
                global::Windows.UI.Color.FromArgb(255, 255, 255, 255),
                ringOutset: -2,
                stroke: 2.2);
            string label = I18n.T(model.Playing ? "player.expandedPause" : "player.expandedPlay");
            AutomationProperties.SetName(videoPlayButton, label);
            ToolTipService.SetToolTip(videoPlayButton, label);
        }
        if (videoPrevButton != null) videoPrevButton.IsEnabled = hasTrack;
        if (videoNextButton != null) videoNextButton.IsEnabled = hasTrack;
        if (videoRepeatButton != null)
        {
            string repeatIcon = model.RepeatMode == "one" ? "repeatOne" : "repeat";
            if (!string.Equals(videoRepeatButton.Tag as string, repeatIcon, StringComparison.Ordinal))
                Ui.SetIcon(videoRepeatButton, repeatIcon, 20);
            Ui.SetActive(videoRepeatButton, model.RepeatMode != "off", Fixed);
            if (model.RepeatMode == "off")
            {
                videoRepeatButton.Foreground = Ui.Brush("#FFFFFFF5");
                Ui.Tint((FrameworkElement)videoRepeatButton.Content, videoRepeatButton.Foreground);
            }
            string modeText = I18n.T(model.RepeatMode switch
            {
                "all" => "player.repeatModeAll",
                "one" => "player.repeatModeOne",
                _ => "player.repeatModeOff"
            });
            string status = I18n.T("player.repeatStatus", ("mode", modeText));
            AutomationProperties.SetName(videoRepeatButton, I18n.T("player.expandedRepeat"));
            AutomationProperties.SetItemStatus(videoRepeatButton, status);
            ToolTipService.SetToolTip(videoRepeatButton, status);
        }
        UpdateVideoFavoriteButton();
    }

    private void UpdateVideoTime()
    {
        if (videoTimeText != null)
            videoTimeText.Text = $"{model.PositionText} / {model.DurationText}";
    }

    private void UpdateVideoCaptionsButton()
    {
        if (videoCaptionsButton == null) return;
        bool available = VideoCaptionsAvailable;
        videoCaptionsButton.Visibility = available ? Visibility.Visible : Visibility.Collapsed;
        PaintVideoToggleButton(videoCaptionsButton, available && model.VideoCaptions);
    }

    private void UpdateVideoCaption()
    {
        if (videoCaptionContainer == null || videoCaptionText == null) return;
        string caption = videoCheckCaption ?? ResolveActiveVideoCaption();
        bool show = !string.IsNullOrEmpty(caption);
        videoCaptionText.Text = caption;
        videoCaptionContainer.Visibility = show ? Visibility.Visible : Visibility.Collapsed;
    }

    private string ResolveActiveVideoCaption()
    {
        if (!model.VideoCaptions || !VideoCaptionsAvailable) return "";
        var lines = model.Lyrics!.Lines;
        var entry = model.Current?.Entry;
        var clip = model.LoadedVideo;
        double position = model.Position;
        if (clip?.Kind == "counterpart" && entry is { Source: "youtube", Song: { } song })
        {
            double? songDuration = model.Library.AudioFor(entry)?.Duration is > 0 and var localDur
                ? localDur
                : song.Duration;
            position = MusicVideo.MapPosition(position, clip.Duration, songDuration);
        }
        double? time = RenderPolicy.ActiveLyricsTime(lines, position);
        if (time == null) return "";
        foreach (var line in lines)
            if (line.Time == time.Value)
                return line.Text.Trim();
        return "";
    }

    private void UpdateVideoFavoriteButton()
    {
        if (videoFavoriteButton == null) return;
        var current = model.Current;
        bool isFav = current != null && model.Library.IsFavorite(current.Entry);
        bool connected = current?.Entry.Source == "local" || model.Host.Connected;
        videoFavoriteButton.IsEnabled = current != null && connected;
        PaintVideoToggleButton(videoFavoriteButton, isFav);
        string label = I18n.T(isFav ? "player.unfavorite" : "player.favorite");
        AutomationProperties.SetName(videoFavoriteButton, label);
        ToolTipService.SetToolTip(videoFavoriteButton, label);
    }

    private void UpdateVideoFullscreenButton()
    {
        if (videoFullscreenButton == null) return;
        bool isFull = AppWindow.Presenter.Kind == AppWindowPresenterKind.FullScreen;
        string iconKey = isFull ? "compress" : "expand";
        if (!string.Equals(videoFullscreenButton.Tag as string, iconKey, StringComparison.Ordinal))
        {
            videoFullscreenButton.Tag = iconKey;
            videoFullscreenButton.Content = isFull
                ? CreateVideoSvgIcon(["M4 14h6v6", "M20 10h-6V4", "M14 10l7-7", "M3 21l7-7"], 20, Ui.Brush("#FFFFFFF5"))
                : Ui.Icon("expand", 20, Fixed);
            Ui.Tint((FrameworkElement)videoFullscreenButton.Content, videoFullscreenButton.Foreground);
        }
        string label = I18n.T(isFull ? "player.exitFullscreen" : "player.fullscreen");
        AutomationProperties.SetName(videoFullscreenButton, label);
        ToolTipService.SetToolTip(videoFullscreenButton, label);
    }

    private void ToggleVideoFullscreen()
    {
        WakeVideoControls();
        var next = AppWindow.Presenter.Kind == AppWindowPresenterKind.FullScreen
            ? AppWindowPresenterKind.Overlapped
            : AppWindowPresenterKind.FullScreen;
        AppWindow.SetPresenter(next);
        if (next == AppWindowPresenterKind.Overlapped && AppWindow.Presenter is OverlappedPresenter overlapped)
            overlapped.SetBorderAndTitleBar(false, false);
        UpdateVideoFullscreenButton();
    }

    private void ScrollVideoTo(double offset, bool immediate) =>
        videoScrollViewer?.ChangeView(null, offset, null, disableAnimation: immediate);

    private void ToggleVideoQueue()
    {
        double offset = videoScrollViewer?.VerticalOffset ?? 0;
        int target = VideoScroll.ToggleTarget(offset, VideoViewportHeight);
        bool immediate = !PictureMotion;
        ScrollVideoTo(target, immediate);
        if (immediate || videoScrollViewer == null || videoScrollViewer.ScrollableHeight <= 0)
            UpdateVideoQueueRevealedState(target > 0);
        WakeVideoControls();
    }

    private void SetVideoQueueOpen(bool open, bool immediate = false)
    {
        double target = open ? VideoScroll.RevealOffset(VideoViewportHeight) : 0;
        bool instant = immediate || !PictureMotion;
        ScrollVideoTo(target, instant);
        if (instant || videoScrollViewer == null || videoScrollViewer.ScrollableHeight <= 0)
            UpdateVideoQueueRevealedState(open);
        WakeVideoControls();
    }

    private void UpdateVideoQueueRevealedState(bool revealed)
    {
        if (videoQueueOpen == revealed) return;
        bool previous = videoQueueOpen;
        videoQueueOpen = revealed;
        PaintVideoToggleButton(videoQueueButton, revealed);
        if (videoChevronButton != null)
        {
            videoChevronButton.Background = Ui.Brush(revealed ? "#1ED76029" : "#FFFFFF14");
            videoChevronButton.BorderBrush = Ui.Brush(revealed ? "#1ED7606B" : "#FFFFFF29");
            videoChevronButton.Foreground = Ui.Brush(revealed ? "#1ED760" : "#FFFFFFE0");
            string chevronLabel = I18n.T(revealed ? "player.hideUpcoming" : "player.showUpcoming");
            AutomationProperties.SetName(videoChevronButton, chevronLabel);
            ToolTipService.SetToolTip(videoChevronButton, chevronLabel);
            if (videoChevronIcon != null)
            {
                Ui.Tint(videoChevronIcon, videoChevronButton.Foreground);
                videoChevronIcon.RenderTransformOrigin = new(0.5, 0.5);
                videoChevronIcon.RenderTransform = new RotateTransform { Angle = revealed ? 180 : 0 };
            }
            if (FrameworkElementAutomationPeer.FromElement(videoChevronButton) is VideoChevronButton.ChevronAutomationPeer peer)
            {
                peer.RaisePropertyChangedEvent(
                    ExpandCollapsePatternIdentifiers.ExpandCollapseStateProperty,
                    previous ? ExpandCollapseState.Expanded : ExpandCollapseState.Collapsed,
                    revealed ? ExpandCollapseState.Expanded : ExpandCollapseState.Collapsed);
            }
        }
        EvaluateVideoHideTimer();
    }

    private string BuildVideoQueueRowKey(SongRow row)
    {
        var cardState = ResolveQueueCardState(row);
        string id = row.Entry.QueueId ?? row.Key ?? "";
        string title = row.Title ?? "";
        string artist = row.Artist ?? "";
        string length = row.Length ?? "";
        string artwork = row.Artwork ?? "";
        string kind = cardState.Kind switch
        {
            QueueCardKind.Video => "video",
            QueueCardKind.Pending => "pending",
            _ => "audio"
        };
        string thumbUrl = ResolveQueueVideoThumbnail(row, cardState) ?? "";
        return string.Concat(
            id.Length, ":", id, "\u001e",
            title.Length, ":", title, "\u001e",
            artist.Length, ":", artist, "\u001e",
            length.Length, ":", length, "\u001e",
            artwork.Length, ":", artwork, "\u001e",
            kind.Length, ":", kind, "\u001e",
            thumbUrl.Length, ":", thumbUrl);
    }

    private void UpdateVideoQueueFrameHeights(double frameHeight)
    {
        foreach (var frame in videoQueueFrames)
            frame.Height = frameHeight;
    }

    private void ClearVideoQueueGrid()
    {
        if (videoQueueGrid != null)
        {
            foreach (var child in videoQueueGrid.Children)
                Ui.ReleaseTree(child, permanent: true);
            videoQueueGrid.Children.Clear();
            videoQueueGrid.RowDefinitions.Clear();
            videoQueueGrid.ColumnDefinitions.Clear();
        }
        videoQueueCards.Clear();
        videoQueueOrderedCards.Clear();
        videoQueueFrames.Clear();
    }

    private void UpdateVideoQueuePanel()
    {
        if (videoQueueGrid == null) return;
        int count = model.Upcoming.Count;
        if (videoQueueCountText != null)
        {
            videoQueueCountText.Text = count > 0 ? I18n.Tp("player.pendingSongs", count) : "";
            videoQueueCountText.Visibility = count > 0 ? Visibility.Visible : Visibility.Collapsed;
        }
        if (videoQueueEmptyText != null)
            videoQueueEmptyText.Visibility = count == 0 ? Visibility.Visible : Visibility.Collapsed;

        int realizedCount = VideoScroll.TargetRealizedCount(count, videoQueueRealizedTarget);
        videoQueueRealizedTarget = realizedCount;

        double availableWidth = VideoQueueAvailableWidth();
        int cols = VideoScroll.GridColumns(availableWidth);
        string[] rowKeys = new string[realizedCount];
        for (int i = 0; i < realizedCount; i++)
            rowKeys[i] = BuildVideoQueueRowKey(model.Upcoming[i]);
        string signature = VideoScroll.QueueSignature(cols, rowKeys);
        double frameHeight = ComputeVideoCardFrameHeight(cols, availableWidth);

        if (string.Equals(signature, videoQueueSignature, StringComparison.Ordinal))
        {
            videoQueueColumns = cols;
            UpdateVideoQueueFrameHeights(frameHeight);
            RequestVisibleVideoQueueResolve();
            return;
        }

        // Invalidate before mutating so a mid-update exception forces the next call to retry.
        videoQueueSignature = null;

        var plan = VideoScroll.PlanQueueReuse(videoQueueCards.Keys, rowKeys);
        foreach (string removedKey in plan.RemovedKeys)
        {
            if (videoQueueCards.Remove(removedKey, out var removed))
            {
                Ui.ReleaseTree(removed.Card, permanent: true);
                videoQueueGrid.Children.Remove(removed.Card);
            }
        }

        if (realizedCount == 0)
        {
            videoQueueGrid.RowDefinitions.Clear();
            videoQueueGrid.ColumnDefinitions.Clear();
            videoQueueOrderedCards.Clear();
            videoQueueFrames.Clear();
            videoQueueColumns = cols;
            videoQueueSignature = signature;
            RequestVisibleVideoQueueResolve();
            return;
        }

        while (videoQueueGrid.ColumnDefinitions.Count > cols)
            videoQueueGrid.ColumnDefinitions.RemoveAt(videoQueueGrid.ColumnDefinitions.Count - 1);
        while (videoQueueGrid.ColumnDefinitions.Count < cols)
            videoQueueGrid.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });

        int rows = (realizedCount + cols - 1) / cols;
        while (videoQueueGrid.RowDefinitions.Count > rows)
            videoQueueGrid.RowDefinitions.RemoveAt(videoQueueGrid.RowDefinitions.Count - 1);
        while (videoQueueGrid.RowDefinitions.Count < rows)
            videoQueueGrid.RowDefinitions.Add(new() { Height = GridLength.Auto });

        videoQueueOrderedCards.Clear();
        videoQueueFrames.Clear();
        for (int i = 0; i < realizedCount; i++)
        {
            string slotKey = plan.OrderedKeys[i];
            if (!videoQueueCards.TryGetValue(slotKey, out var entry))
            {
                entry = BuildVideoQueueCard(model.Upcoming[i], frameHeight);
                videoQueueCards[slotKey] = entry;
                videoQueueGrid.Children.Add(entry.Card);
            }
            else
            {
                entry.Frame.Height = frameHeight;
            }

            Grid.SetRow(entry.Card, i / cols);
            Grid.SetColumn(entry.Card, i % cols);
            videoQueueOrderedCards.Add(entry.Card);
            videoQueueFrames.Add(entry.Frame);
        }

        videoQueueColumns = cols;
        videoQueueSignature = signature;
        RequestVisibleVideoQueueResolve();
    }

    private void WakeVideoControls()
    {
        if (videoDisposed) return;
        videoIdle = false;
        ApplyVideoChromeVisibility(false);
        EvaluateVideoHideTimer();
    }

    // Records activity and arms the hide timer only when it is idle: restarting a DispatcherQueueTimer on every
    // pointer move floods the UI thread. The tick reschedules itself for the remaining time instead.
    private void EvaluateVideoHideTimer()
    {
        if (videoHideTimer == null || videoDisposed) return;
        lastVideoActivity = Environment.TickCount64;
        if (videoCheckActive || (!VideoStageOn) || !model.Playing || videoQueueOpen)
        {
            videoHideTimer.Stop();
            return;
        }
        if (videoHideTimer.IsRunning) return;
        videoHideTimer.Interval = TimeSpan.FromMilliseconds(MusicVideo.HideControlsMs);
        videoHideTimer.Start();
    }

    private void OnVideoHideTimerTick(DispatcherQueueTimer sender, object args)
    {
        sender.Stop();
        if (videoDisposed || videoCheckActive || !VideoStageOn) return;
        long idleMs = Environment.TickCount64 - lastVideoActivity;
        if (idleMs < MusicVideo.HideControlsMs)
        {
            sender.Interval = TimeSpan.FromMilliseconds(Math.Max(1, MusicVideo.HideControlsMs - idleMs));
            sender.Start();
            return;
        }
        // Reconcile a mouse release that happened outside this window.
        if (videoPointerHeld && videoMouseHeld && !WindowsIntegration.PointerButtonsDown)
        {
            videoPointerHeld = false;
            videoMouseHeld = false;
        }
        if (videoPointerHeld || videoQueueOpen || !model.Playing
            || HasVideoControlKeyboardFocus() || IsVideoScreenReaderActive() || HasOpenVideoPopups())
        {
            EvaluateVideoHideTimer();
            return;
        }
        videoIdle = true;
        bool hide = MusicVideo.ControlsHidden(true, videoIdle, model.Playing, videoQueueOpen);
        ApplyVideoChromeVisibility(hide);
    }

    private void OnVideoTapTimerTick(DispatcherQueueTimer sender, object args)
    {
        sender.Stop();
        if (videoDisposed || !VideoStageOn) return;
        _ = model.RunAsync(model.ToggleAsync);
    }

    private bool HasVideoControlKeyboardFocus()
    {
        if (videoStage?.XamlRoot == null) return false;
        var focused = FocusManager.GetFocusedElement(videoStage.XamlRoot) as DependencyObject;
        if (focused is not Control { FocusState: FocusState.Keyboard }) return false;
        while (focused != null)
        {
            if (ReferenceEquals(focused, videoTopBar)
                || ReferenceEquals(focused, videoBottomBar)
                || ReferenceEquals(focused, videoBelowHost))
                return true;
            focused = VisualTreeHelper.GetParent(focused);
        }
        return false;
    }

    private static bool IsVideoScreenReaderActive()
    {
        try { return AutomationPeer.ListenerExists(AutomationEvents.LiveRegionChanged); }
        catch { return false; }
    }

    private bool HasOpenVideoPopups()
    {
        if (videoStage?.XamlRoot is not { } root) return false;
        foreach (var popup in VisualTreeHelper.GetOpenPopupsForXamlRoot(root))
        {
            // Hover tooltips are transient hints and must not prevent idle chrome hiding.
            if (popup.Child is not ToolTip) return true;
        }
        return false;
    }

    private void DismissVideoTooltips()
    {
        if (videoStage?.XamlRoot is not { } root) return;
        foreach (var popup in VisualTreeHelper.GetOpenPopupsForXamlRoot(root))
        {
            if (popup.Child is ToolTip tip) tip.IsOpen = false;
        }
    }

    private void ApplyVideoChromeVisibility(bool hide, bool immediate = false)
    {
        if (videoTopBar == null || videoBottomBar == null) return;
        if (videoChromeHidden == hide && !immediate) return;
        videoChromeHidden = hide;

        int own = ++videoChromeGeneration;
        CancelVideoChromeBatch();
        if (hide) DismissVideoTooltips();
        SetVideoCursorHidden(hide);

        if (videoCaptionContainer != null)
            videoCaptionContainer.Margin = new(24, 0, 24, hide ? 36 : 118);
        if (videoErrorBanner != null)
            videoErrorBanner.Margin = new(16, 0, 16, hide ? 48 : 132);

        SetVideoControlsTabAndHitTest(!hide);

        bool motion = !immediate && PictureMotion && !videoDisposed;
        if (!motion)
        {
            StopVideoBarOpacity(videoTopBar, hide ? 0f : 1f);
            StopVideoBarOpacity(videoBottomBar, hide ? 0f : 1f);
            var visibility = hide ? Visibility.Collapsed : Visibility.Visible;
            videoTopBar.Visibility = visibility;
            videoBottomBar.Visibility = visibility;
            return;
        }

        videoTopBar.Visibility = Visibility.Visible;
        videoBottomBar.Visibility = Visibility.Visible;

        var topVisual = ElementCompositionPreview.GetElementVisual(videoTopBar);
        var bottomVisual = ElementCompositionPreview.GetElementVisual(videoBottomBar);
        var compositor = topVisual.Compositor;
        var ease = compositor.CreateCubicBezierEasingFunction(new(0.2f, 0f), new(0.2f, 1f));
        float target = hide ? 0f : 1f;

        var batch = videoChromeBatch = compositor.CreateScopedBatch(CompositionBatchTypes.Animation);
        videoChromeBatchCompleted = (_, _) =>
        {
            CancelVideoChromeBatch();
            if (videoDisposed || own != videoChromeGeneration) return;
            StopVideoBarOpacity(videoTopBar, target);
            StopVideoBarOpacity(videoBottomBar, target);
            if (hide)
            {
                videoTopBar.Visibility = Visibility.Collapsed;
                videoBottomBar.Visibility = Visibility.Collapsed;
            }
        };
        batch.Completed += videoChromeBatchCompleted;

        var topAnim = compositor.CreateScalarKeyFrameAnimation();
        topAnim.InsertKeyFrame(1f, target, ease);
        topAnim.Duration = TimeSpan.FromMilliseconds(VideoChromeFadeMs);
        topVisual.StartAnimation("Opacity", topAnim);

        var bottomAnim = compositor.CreateScalarKeyFrameAnimation();
        bottomAnim.InsertKeyFrame(1f, target, ease);
        bottomAnim.Duration = TimeSpan.FromMilliseconds(VideoChromeFadeMs);
        bottomVisual.StartAnimation("Opacity", bottomAnim);

        batch.End();
    }

    private void CancelVideoChromeBatch()
    {
        if (videoChromeBatch == null) return;
        if (videoChromeBatchCompleted != null) videoChromeBatch.Completed -= videoChromeBatchCompleted;
        videoChromeBatchCompleted = null;
        videoChromeBatch.Dispose();
        videoChromeBatch = null;
    }

    private static void StopVideoBarOpacity(FrameworkElement bar, float opacity)
    {
        var visual = ElementCompositionPreview.GetElementVisual(bar);
        visual.StopAnimation("Opacity");
        visual.Opacity = opacity;
        bar.Opacity = opacity;
    }

    private void SetVideoControlsTabAndHitTest(bool enabled)
    {
        if (videoTopBar != null) videoTopBar.IsHitTestVisible = enabled;
        if (videoBottomBar != null) videoBottomBar.IsHitTestVisible = enabled;
        Control?[] controls =
        [
            videoCloseButton, videoSeek, videoPrevButton, videoPlayButton, videoNextButton,
            videoVolume, videoChevronButton, videoRepeatButton, videoCaptionsButton,
            videoQueueButton, videoFavoriteButton, videoFullscreenButton
        ];
        foreach (var control in controls)
            if (control != null) control.IsTabStop = enabled;

        if (videoModeSongRadio != null && videoModeVideoRadio != null)
        {
            videoModeSongRadio.IsTabStop = enabled && !model.VideoMode;
            videoModeVideoRadio.IsTabStop = enabled && model.VideoMode;
        }
    }

    private void SetVideoCursorHidden(bool hide)
    {
        bool target = hide && !videoDisposed && !videoCheckActive && VideoStageOn;
        if (videoCursorHidden == target) return;
        videoCursorHidden = target;
        if (videoStage != null)
            videoStage.Cursor = target ? GetOrCreateBlankVideoCursor() : null;
    }

    private InputCursor? GetOrCreateBlankVideoCursor()
    {
        if (videoBlankCursor != null) return videoBlankCursor;
        videoBlankCursor = CreateBlankInputCursor();
        return videoBlankCursor;
    }

    private static unsafe InputCursor? CreateBlankInputCursor()
    {
        int width = GetSystemMetrics(SmCxCursor);
        int height = GetSystemMetrics(SmCyCursor);
        if (width <= 0 || height <= 0) { width = 32; height = 32; }
        int byteCount = ((width + 7) / 8) * height;
        var andMask = new byte[byteCount];
        Array.Fill(andMask, (byte)0xFF);
        var xorMask = new byte[byteCount];
        nint hCursor = CreateCursor(0, 0, 0, width, height, andMask, xorMask);
        if (hCursor == 0) return null;
        try
        {
            using var factory = WinRT.ActivationFactory.Get("Microsoft.UI.Input.InputCursor");
            int qiHr = factory.TryAs(InputCursorStaticsInteropIid, out nint interopPtr);
            if (qiHr < 0 || interopPtr == 0) return null;
            try
            {
                nint vtable = *(nint*)interopPtr;
                var createFromHCursor = (delegate* unmanaged[Stdcall]<nint, nint, out nint, int>)(*(nint*)(vtable + 6 * nint.Size));
                int hr = createFromHCursor(interopPtr, hCursor, out nint cursorAbi);
                if (hr < 0 || cursorAbi == 0) return null;
                try
                {
                    return WinRT.MarshalInspectable<InputCursor>.FromAbi(cursorAbi);
                }
                finally
                {
                    Marshal.Release(cursorAbi);
                }
            }
            finally
            {
                Marshal.Release(interopPtr);
            }
        }
        catch
        {
            return null;
        }
        finally
        {
            _ = DestroyCursor(hCursor);
        }
    }

    private static TimeSpan DoubleClickDelay()
    {
        uint ms = GetDoubleClickTime();
        return TimeSpan.FromMilliseconds(ms > 0 ? ms : 500);
    }

    private const int SmCxCursor = 13;
    private const int SmCyCursor = 14;
    private static readonly Guid InputCursorStaticsInteropIid = new("ac6f5065-90c4-46ce-beb7-05e138e54117");

    [DllImport("user32.dll")]
    private static extern int GetSystemMetrics(int nIndex);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern nint CreateCursor(nint hInst, int xHotSpot, int yHotSpot, int nWidth, int nHeight, byte[] pvANDPlane, byte[] pvXORPlane);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool DestroyCursor(nint hCursor);

    [DllImport("user32.dll")]
    private static extern uint GetDoubleClickTime();

    /// <summary>
    /// Isolated opt-in QA verification driven by --video-check. Loads a local MP4 URI directly into
    /// <see cref="MusicVideoSurface"/>, samples sync drift while audio plays, captures the four stage states,
    /// and writes <c>video-check.json</c> without logging file paths or URLs.
    /// </summary>
    internal async Task VerifyVideoAsync(string directory, Uri source)
    {
        if (!Full || videoStage == null || videoSurface == null)
            throw new InvalidOperationException("La comprobación de vídeo requiere la ventana Big Picture inicializada.");

        directory = Path.GetFullPath(directory);
        Directory.CreateDirectory(directory);

        const string checkId = "videocheck01";
        videoCheckActive = true;
        videoCheckForceError = false;
        videoCheckCaption = null;
        videoErrorAnnounced = false;
        SetVideoQueueOpen(false);
        UpdateVideoStage();
        ApplyVideoChromeVisibility(false, immediate: true);
        UpdateVideoVisualState();

        // Let the freshly opened fullscreen PlayerWindow finish its initial UI/D3D pass before timing first-frame load.
        await Task.Delay(50);
        for (int i = 0; i < 100 && !videoStage.IsLoaded; i++)
            await Task.Delay(40);

        bool audioPlaying = model.Engine.Playing;
        videoCheckForcePlay = !audioPlaying;

        var stopwatch = Stopwatch.StartNew();
        videoSurface.Load(checkId, source);
        UpdateVideoVisualState();
        while (!videoSurface.Ready && stopwatch.ElapsedMilliseconds < 10_000)
            await Task.Delay(40);

        bool ready = videoSurface.Ready;
        double firstFrameMs = ready ? Math.Round(stopwatch.Elapsed.TotalMilliseconds, 1) : -1;
        SessionLog.Write("video.check", ready ? "ready" : "timeout", checkId, elapsedMs: ready ? firstFrameMs : null);

        List<double>? driftSamplesMs = null;
        if (ready && model.Engine.Playing)
        {
            driftSamplesMs = [];
            for (int i = 0; i < 20; i++)
            {
                if (ReadVideoSurfacePosition() is { } videoSec)
                {
                    double deltaMs = Math.Abs(model.Engine.AudiblePosition - videoSec) * 1000.0;
                    driftSamplesMs.Add(Math.Round(deltaMs, 1));
                }
                if (i < 19) await Task.Delay(250);
            }
        }

        videoCheckForcePlay = false;

        async Task<object> SnapAsync(string fileName)
        {
            videoStage.UpdateLayout();
            var result = await CaptureAsync(Path.Combine(directory, fileName));
            return new { file = fileName, result };
        }

        var captures = new List<object>();

        // 1. Controls visible.
        ApplyVideoChromeVisibility(false, immediate: true);
        UpdateVideoVisualState();
        UpdateVideoCaption();
        captures.Add(await SnapAsync("video-visible.png"));

        // 2. Controls forced hidden.
        ApplyVideoChromeVisibility(true, immediate: true);
        captures.Add(await SnapAsync("video-hidden.png"));

        // 3. Captions enabled with a test line.
        ApplyVideoChromeVisibility(false, immediate: true);
        videoCheckCaption = "Subtítulo de prueba: la línea sincronizada de la letra";
        if (videoCaptionsButton != null)
        {
            videoCaptionsButton.Visibility = Visibility.Visible;
            PaintVideoToggleButton(videoCaptionsButton, true);
        }
        UpdateVideoCaption();
        captures.Add(await SnapAsync("video-captions.png"));

        // 4. Forced error state (without calling MarkVideoFailedAsync).
        videoCheckCaption = null;
        UpdateVideoCaption();
        videoCheckForceError = true;
        UpdateVideoVisualState();
        captures.Add(await SnapAsync("video-failed.png"));

        var report = new
        {
            ready,
            firstFrameMs,
            retries = videoSurface.RetryCount,
            lastRetryReason = videoSurface.LastRetryReason,
            driftSamplesMs,
            outputLatencyMs = Math.Round(model.Engine.OutputLatency * 1000.0, 1),
            captures
        };
        await File.WriteAllTextAsync(
            Path.Combine(directory, "video-check.json"),
            JsonSerializer.Serialize(report, Contracts.Json));

        videoCheckActive = false;
        videoCheckForcePlay = false;
        videoCheckForceError = false;
        videoCheckCaption = null;
        UpdateVideoStage();

        if (!ready)
            throw new InvalidOperationException("El escenario de vídeo no alcanzó Ready en 10 s.");
    }

    private double? ReadVideoSurfacePosition() => videoSurface?.Position;

    private sealed partial class VideoChevronButton(Func<bool> isExpanded, Action toggle) : Button
    {
        internal bool Expanded => isExpanded();
        internal void Toggle() => toggle();

        protected override AutomationPeer OnCreateAutomationPeer() => new ChevronAutomationPeer(this);

        internal sealed partial class ChevronAutomationPeer(VideoChevronButton owner) : ButtonAutomationPeer(owner), IExpandCollapseProvider
        {
            public ExpandCollapseState ExpandCollapseState =>
                owner.Expanded ? ExpandCollapseState.Expanded : ExpandCollapseState.Collapsed;

            public void Expand() { if (!owner.Expanded) owner.Toggle(); }
            public void Collapse() { if (owner.Expanded) owner.Toggle(); }

            protected override object GetPatternCore(PatternInterface patternInterface) =>
                patternInterface == PatternInterface.ExpandCollapse ? this : base.GetPatternCore(patternInterface);
        }
    }
}
