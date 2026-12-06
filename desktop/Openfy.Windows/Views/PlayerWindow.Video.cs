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
/// synchronized captions, docked queue panel, and poster/notice fallback when loading or failed.
/// </summary>
public sealed partial class PlayerWindow
{
    private const int VideoChromeFadeMs = 200;

    private Grid? videoStage;
    private Grid? videoMainGrid;
    private MusicVideoSurface? videoSurface;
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
    private Grid? videoTopBar;
    private Button? videoCloseButton;
    private TextBlock? videoTitleText;
    private TextBlock? videoArtistText;
    private StackPanel? videoModeStack;
    private RadioButton? videoModeSongRadio;
    private RadioButton? videoModeVideoRadio;
    private TextBlock? videoModeSongLabel;
    private TextBlock? videoModeVideoLabel;
    private Grid? videoBottomBar;
    private Slider? videoSeek;
    private Button? videoPrevButton;
    private Button? videoPlayButton;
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

    private Border? videoQueuePanel;
    private Button? videoQueueCloseButton;
    private TextBlock? videoQueueCurrentTitle;
    private TextBlock? videoQueueCurrentArtist;
    private TextBlock? videoQueueCurrentDuration;
    private TrackArtwork? videoQueueCurrentCover;
    private TextBlock? videoQueueEmptyText;
    private ListView? videoQueueList;

    private DispatcherQueueTimer? videoHideTimer;
    private DispatcherQueueTimer? videoTapTimer;
    private CompositionScopedBatch? videoChromeBatch;
    private TypedEventHandler<object, CompositionBatchCompletedEventArgs>? videoChromeBatchCompleted;
    private int videoChromeGeneration;
    private bool videoIdle;
    private bool videoChromeHidden;
    private bool videoOverControls;
    private bool videoPointerHeld;
    private bool videoQueueOpen;
    private bool videoCursorHidden;
    private bool videoPointerInside;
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

    private bool VideoStageOn => Full && model.VideoMode;
    private bool VideoCaptionsAvailable => model.Lyrics is { Status: "synced", Lines.Length: > 0 };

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

        videoStage = new Grid
        {
            Background = Ui.Brush("#000000"),
            Visibility = Visibility.Collapsed,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch
        };
        videoStage.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        videoStage.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        AutomationProperties.SetName(videoStage, I18n.T("player.videoPlayer"));

        videoMainGrid = new Grid
        {
            Background = Ui.Brush("#000000"),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch
        };
        Grid.SetColumn(videoMainGrid, 0);
        videoStage.Children.Add(videoMainGrid);

        // Layer 1: Win2D 16:9 letterboxed video canvas (kept Visible and faded via Opacity so Draw stays active).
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

        // Column 1: Docked queue panel.
        BuildVideoQueuePanel();
        Grid.SetColumn(videoQueuePanel!, 1);
        videoStage.Children.Add(videoQueuePanel!);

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

        WireVideoEvents(root);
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
        videoModeSongLabel = new TextBlock
        {
            Text = I18n.T("player.modeSong"),
            FontSize = 13,
            FontWeight = FontWeights.SemiBold,
            VerticalAlignment = VerticalAlignment.Center
        };
        videoModeVideoLabel = new TextBlock
        {
            Text = I18n.T("player.modeVideo"),
            FontSize = 13,
            FontWeight = FontWeights.SemiBold,
            VerticalAlignment = VerticalAlignment.Center
        };
        videoModeSongRadio = CreateModeRadioButton(videoModeSongLabel, I18n.T("player.modeSong"), () => SwitchVideoMode(false));
        videoModeVideoRadio = CreateModeRadioButton(videoModeVideoLabel, I18n.T("player.modeVideo"), () => SwitchVideoMode(true));

        videoModeStack = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 2
        };
        AutomationProperties.SetName(videoModeStack, I18n.T("player.playbackMode"));
        videoModeStack.Children.Add(videoModeSongRadio);
        videoModeStack.Children.Add(videoModeVideoRadio);

        KeyEventHandler modeKeyHandler = (_, args) =>
        {
            if (args.Key is VirtualKey.Left or VirtualKey.Right or VirtualKey.Up or VirtualKey.Down)
            {
                args.Handled = true;
                bool targetVideo = !model.VideoMode;
                SwitchVideoMode(targetVideo);
                (targetVideo ? videoModeVideoRadio : videoModeSongRadio)?.Focus(FocusState.Keyboard);
            }
        };
        videoModeStack.AddHandler(UIElement.KeyDownEvent, modeKeyHandler, true);
        Ui.OnRelease(videoModeStack, () => videoModeStack.RemoveHandler(UIElement.KeyDownEvent, modeKeyHandler));

        var modePill = new Border
        {
            Tag = ClayVisuals.KeepGeometryTag,
            Background = Ui.Brush("#0000009E"),
            BorderBrush = Ui.Brush("#FFFFFF42"),
            BorderThickness = new(1),
            CornerRadius = new(22),
            Padding = new(3),
            VerticalAlignment = VerticalAlignment.Center,
            HorizontalAlignment = HorizontalAlignment.Center,
            Child = videoModeStack
        };
        Grid.SetColumn(modePill, 1);
        videoTopBar.Children.Add(modePill);
    }

    private RadioButton CreateModeRadioButton(TextBlock label, string accessibleName, Action onSelected)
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
            GroupName = "VideoStagePlaybackMode",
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

        videoSeek = PlayerControls.Seek(model, Fixed);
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
        leftGroup.Children.Add(videoPlayButton);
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

    private void BuildVideoQueuePanel()
    {
        videoQueuePanel = new Border
        {
            Width = 360,
            Visibility = Visibility.Collapsed,
            Background = Ui.Brush("#151518"),
            BorderBrush = Ui.Brush("#FFFFFF1A"),
            BorderThickness = new(1, 0, 0, 0),
            HorizontalAlignment = HorizontalAlignment.Right,
            VerticalAlignment = VerticalAlignment.Stretch
        };

        var panelGrid = new Grid();
        panelGrid.RowDefinitions.Add(new() { Height = GridLength.Auto });
        panelGrid.RowDefinitions.Add(new() { Height = new GridLength(1, GridUnitType.Star) });

        var header = new Grid
        {
            Padding = new(20, 16, 12, 12),
            BorderBrush = Ui.Brush("#FFFFFF1A"),
            BorderThickness = new(0, 0, 0, 1)
        };
        header.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        var heading = Ui.Heading(I18n.T("player.queue"), 16);
        heading.Foreground = Ui.Brush("#FFFFFF");
        heading.VerticalAlignment = VerticalAlignment.Center;
        header.Children.Add(heading);
        videoQueueCloseButton = CreateVideoIconButton("close", I18n.T("player.closeQueue"), () => SetVideoQueueOpen(false), 18);
        Grid.SetColumn(videoQueueCloseButton, 1);
        header.Children.Add(videoQueueCloseButton);
        panelGrid.Children.Add(header);

        var body = new Grid { Padding = new(10, 8, 10, 12), RowSpacing = 6 };
        body.RowDefinitions.Add(new() { Height = GridLength.Auto });
        body.RowDefinitions.Add(new() { Height = GridLength.Auto });
        body.RowDefinitions.Add(new() { Height = GridLength.Auto });
        body.RowDefinitions.Add(new() { Height = new GridLength(1, GridUnitType.Star) });
        Grid.SetRow(body, 1);

        var nowLabel = Ui.Text(I18n.T("player.nowPlaying"), 12.5, bold: true, Fixed);
        nowLabel.Foreground = Ui.Brush("#A1A1AA");
        nowLabel.Margin = new(10, 6, 10, 2);
        body.Children.Add(nowLabel);

        videoQueueCurrentCover = new TrackArtwork { Tag = "dark-surface" };
        videoQueueCurrentTitle = PlayerControls.SingleLine("", 14, bold: true, Fixed);
        videoQueueCurrentTitle.Foreground = Ui.Brush("#1ED760");
        videoQueueCurrentArtist = PlayerControls.SingleLine("", 12.5, palette: Fixed);
        videoQueueCurrentArtist.Foreground = Ui.Brush("#A1A1AA");
        videoQueueCurrentDuration = PlayerControls.Time(TextAlignment.Right, Fixed);
        videoQueueCurrentDuration.FontSize = 12;
        videoQueueCurrentDuration.Foreground = Ui.Brush("#A1A1AA");

        var currentCopy = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        currentCopy.Children.Add(videoQueueCurrentTitle);
        currentCopy.Children.Add(videoQueueCurrentArtist);

        var currentRow = new Grid { ColumnSpacing = 12 };
        currentRow.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        currentRow.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        currentRow.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        currentRow.Children.Add(videoQueueCurrentCover);
        Grid.SetColumn(currentCopy, 1);
        currentRow.Children.Add(currentCopy);
        Grid.SetColumn(videoQueueCurrentDuration, 2);
        currentRow.Children.Add(videoQueueCurrentDuration);

        var currentCard = new Border
        {
            Tag = ClayVisuals.KeepGeometryTag,
            CornerRadius = new(10),
            Padding = new(10, 8, 10, 8),
            Background = Ui.Brush("#1ED76029"),
            BorderBrush = Ui.Brush("#1ED76040"),
            BorderThickness = new(1),
            Child = currentRow
        };
        Grid.SetRow(currentCard, 1);
        body.Children.Add(currentCard);

        var upNextLabel = Ui.Text(I18n.T("player.upNext"), 12.5, bold: true, Fixed);
        upNextLabel.Foreground = Ui.Brush("#A1A1AA");
        upNextLabel.Margin = new(10, 10, 10, 2);
        Grid.SetRow(upNextLabel, 2);
        body.Children.Add(upNextLabel);

        var upcomingHost = new Grid();
        Grid.SetRow(upcomingHost, 3);

        videoQueueEmptyText = Ui.Muted(I18n.T("player.queueEmptyHint"), 13, Fixed);
        videoQueueEmptyText.Margin = new(10, 12, 10, 0);
        videoQueueEmptyText.Visibility = Visibility.Collapsed;
        upcomingHost.Children.Add(videoQueueEmptyText);

        videoQueueList = new ListView
        {
            ItemsSource = model.Upcoming,
            IsItemClickEnabled = true,
            SelectionMode = ListViewSelectionMode.None,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Padding = new(0, 0, 6, 0)
        };
        videoQueueList.Resources["ListViewItemBackgroundPointerOver"] = Ui.Brush("#FFFFFF14");
        videoQueueList.Resources["ListViewItemBackgroundPressed"] = Ui.Brush("#FFFFFF22");
        videoQueueList.Resources["ListViewItemFocusBorderBrush"] = Ui.Brush("#FFFFFF");
        StyleVideoFocus(videoQueueList);
        videoQueueList.ItemContainerStyle = (Style)XamlReader.Load("""
            <Style xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TargetType="ListViewItem">
                <Setter Property="Padding" Value="10,4"/>
                <Setter Property="Margin" Value="0,1"/>
                <Setter Property="CornerRadius" Value="10"/>
                <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
                <Setter Property="MinHeight" Value="56"/>
            </Style>
            """);
        videoQueueList.ItemTemplate = (DataTemplate)XamlReader.Load("""
            <DataTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
                <Grid ColumnSpacing="12" Padding="0,4" Tag="dark-surface">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="44"/>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>
                    <ContentControl Content="{Binding}" ContentTemplate="{StaticResource TrackCoverTemplate}" IsTabStop="False"/>
                    <StackPanel Grid.Column="1" Spacing="2" VerticalAlignment="Center">
                        <TextBlock Text="{Binding Title}" FontSize="14" FontWeight="SemiBold" Foreground="#FFFFFF" TextTrimming="CharacterEllipsis"/>
                        <TextBlock Text="{Binding Artist}" FontSize="12.5" Foreground="#A1A1AA" TextTrimming="CharacterEllipsis"/>
                    </StackPanel>
                    <TextBlock Grid.Column="2" Text="{Binding Length}" FontSize="12" Foreground="#A1A1AA" VerticalAlignment="Center"/>
                </Grid>
            </DataTemplate>
            """);

        ItemClickEventHandler queueClick = (_, args) =>
        {
            if (args.ClickedItem is SongRow row)
            {
                int idx = -1;
                for (int i = 0; i < model.Queue.Count; i++)
                {
                    if (model.Queue[i].Entry.QueueId == row.Entry.QueueId)
                    {
                        idx = i;
                        break;
                    }
                }
                if (idx >= 0) _ = model.RunAsync(() => model.JumpAsync(idx));
            }
        };
        videoQueueList.ItemClick += queueClick;
        Ui.OnRelease(videoQueueList, () => videoQueueList.ItemClick -= queueClick);

        upcomingHost.Children.Add(videoQueueList);
        body.Children.Add(upcomingHost);
        panelGrid.Children.Add(body);
        videoQueuePanel.Child = panelGrid;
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

        PointerEventHandler stageEntered = (_, _) =>
        {
            videoPointerInside = true;
        };
        PointerEventHandler stageMoved = (_, args) =>
        {
            videoPointerInside = true;
            if (!VideoStageOn && !videoCheckActive) return;
            var pos = args.GetCurrentPoint(videoStage).Position;
            if (videoLastPointer == pos) return;
            videoLastPointer = pos;
            WakeVideoControls();
        };
        PointerEventHandler stagePressed = (_, _) =>
        {
            if (!VideoStageOn && !videoCheckActive) return;
            videoPointerHeld = true;
            WakeVideoControls();
        };
        PointerEventHandler stageReleased = (_, _) =>
        {
            videoPointerHeld = false;
            if (VideoStageOn || videoCheckActive) WakeVideoControls();
        };
        PointerEventHandler stageExited = (_, args) =>
        {
            var pos = args.GetCurrentPoint(videoStage).Position;
            if (pos.X >= 0 && pos.Y >= 0 && pos.X < videoStage.ActualWidth && pos.Y < videoStage.ActualHeight) return;
            videoPointerInside = false;
            videoOverControls = false;
            videoPointerHeld = false;
            SetVideoCursorHidden(false);
        };
        PointerEventHandler stageWheel = (_, _) => { if (VideoStageOn) WakeVideoControls(); };
        PointerEventHandler topEntered = (_, args) =>
        {
            if (args.Pointer.PointerDeviceType == PointerDeviceType.Mouse) videoOverControls = true;
            WakeVideoControls();
        };
        PointerEventHandler topExited = (_, args) =>
        {
            if (args.Pointer.PointerDeviceType == PointerDeviceType.Mouse) videoOverControls = false;
            EvaluateVideoHideTimer();
        };
        PointerEventHandler bottomEntered = (_, args) =>
        {
            if (args.Pointer.PointerDeviceType == PointerDeviceType.Mouse) videoOverControls = true;
            WakeVideoControls();
        };
        PointerEventHandler bottomExited = (_, args) =>
        {
            if (args.Pointer.PointerDeviceType == PointerDeviceType.Mouse) videoOverControls = false;
            EvaluateVideoHideTimer();
        };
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
                videoPointerInside = false;
                videoOverControls = false;
                videoPointerHeld = false;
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
        Action videoChanged = () => { if (!videoDisposed) UpdateVideoStage(); };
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

        Track(() => videoStage.AddHandler(UIElement.PointerEnteredEvent, stageEntered, true),
              () => videoStage.RemoveHandler(UIElement.PointerEnteredEvent, stageEntered));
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
        Track(() => videoTopBar.PointerEntered += topEntered, () => videoTopBar.PointerEntered -= topEntered);
        Track(() => videoTopBar.PointerExited += topExited, () => videoTopBar.PointerExited -= topExited);
        Track(() => videoBottomBar.PointerEntered += bottomEntered, () => videoBottomBar.PointerEntered -= bottomEntered);
        Track(() => videoBottomBar.PointerExited += bottomExited, () => videoBottomBar.PointerExited -= bottomExited);
        Track(() => videoHitArea.Tapped += screenTapped, () => videoHitArea.Tapped -= screenTapped);
        Track(() => videoHitArea.DoubleTapped += screenDoubleTapped, () => videoHitArea.DoubleTapped -= screenDoubleTapped);
        Track(() => root.Loaded += rootLoaded, () => root.Loaded -= rootLoaded);
        Track(() => AppWindow.Changed += appWindowChanged, () => AppWindow.Changed -= appWindowChanged);
        Track(() => Activated += windowActivated, () => Activated -= windowActivated);
        Track(() => model.PropertyChanged += modelPropertyChanged, () => model.PropertyChanged -= modelPropertyChanged);
        Track(() => model.VideoChanged += videoChanged, () => model.VideoChanged -= videoChanged);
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

    private void UpdateVideoStage()
    {
        if (videoDisposed || videoStage == null) return;

        bool on = VideoStageOn || videoCheckActive;
        if (!on)
        {
            if (videoQueueOpen) SetVideoQueueOpen(false);
            videoHideTimer?.Stop();
            videoTapTimer?.Stop();
            SetVideoCursorHidden(false);
            videoIdle = false;
            ApplyVideoChromeVisibility(false, immediate: true);
            RestoreFocusFromVideoStage();
            videoStage.Visibility = Visibility.Collapsed;
            ReleaseVideo();
            return;
        }

        videoStage.Visibility = Visibility.Visible;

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
        if (videoQueueOpen) UpdateVideoQueuePanel();

        if (!videoCheckActive)
        {
            bool minimized = AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Minimized };
            bool windowVisible = !hidden && !minimized && AppWindow.IsVisible && Visible;
            string? videoId = model.LoadedVideo?.VideoId;
            if (windowVisible && !model.VideoFailed && !string.IsNullOrEmpty(videoId))
            {
                if (!string.Equals(videoSurface?.VideoId, videoId, StringComparison.Ordinal))
                    videoSurface?.Load(videoId);
            }
            else
            {
                ReleaseVideo();
            }
        }

        UpdateVideoVisualState();
        EvaluateVideoHideTimer();
    }

    private void RestoreFocusFromVideoStage()
    {
        if (videoStage?.XamlRoot == null || layer.Visibility != Visibility.Visible || hidden) return;
        var focused = FocusManager.GetFocusedElement(videoStage.XamlRoot) as DependencyObject;
        DependencyObject? cursor = focused;
        bool inside = false;
        while (cursor != null)
        {
            if (ReferenceEquals(cursor, videoStage))
            {
                inside = true;
                break;
            }
            cursor = VisualTreeHelper.GetParent(cursor);
        }
        if (!inside) return;

        FocusState targetState = focused is Control { FocusState: FocusState.Keyboard }
            ? FocusState.Keyboard
            : FocusState.Programmatic;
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
        videoSurface?.Release();
        videoHideTimer?.Stop();
        videoTapTimer?.Stop();
        SetVideoCursorHidden(false);
        UpdateVideoVisualState();
    }

    private void DisposeVideo()
    {
        if (videoDisposed) return;
        videoDisposed = true;
        CancelVideoChromeBatch();
        SetVideoCursorHidden(false);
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
        if (key == VirtualKey.Escape || IsModifierOnlyKey(key)) return false;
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
        bool loading = !failed && (hasVideoTarget ? !ready : (!videoCheckActive && model.VideoResolvingCurrent));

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
            Ui.SetIcon(videoPlayButton, model.Playing ? "pause" : "play", 26);
            Ui.Tint((FrameworkElement)videoPlayButton.Content, videoPlayButton.Foreground);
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
        videoFullscreenButton.Content = isFull
            ? CreateVideoSvgIcon(["M4 14h6v6", "M20 10h-6V4", "M14 10l7-7", "M3 21l7-7"], 20, Ui.Brush("#FFFFFFF5"))
            : Ui.Icon("expand", 20, Fixed);
        Ui.Tint((FrameworkElement)videoFullscreenButton.Content, videoFullscreenButton.Foreground);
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

    private void ToggleVideoQueue() => SetVideoQueueOpen(!videoQueueOpen);

    private void SetVideoQueueOpen(bool open)
    {
        if (videoQueueOpen == open)
        {
            WakeVideoControls();
            return;
        }
        bool previous = videoQueueOpen;
        videoQueueOpen = open;
        if (videoQueuePanel != null)
            videoQueuePanel.Visibility = open ? Visibility.Visible : Visibility.Collapsed;
        PaintVideoToggleButton(videoQueueButton, open);
        if (videoChevronButton != null)
        {
            videoChevronButton.Background = Ui.Brush(open ? "#1ED76029" : "#FFFFFF14");
            videoChevronButton.BorderBrush = Ui.Brush(open ? "#1ED7606B" : "#FFFFFF29");
            videoChevronButton.Foreground = Ui.Brush(open ? "#1ED760" : "#FFFFFFE0");
            if (videoChevronIcon != null)
            {
                Ui.Tint(videoChevronIcon, videoChevronButton.Foreground);
                videoChevronIcon.RenderTransformOrigin = new(0.5, 0.5);
                videoChevronIcon.RenderTransform = new RotateTransform { Angle = open ? 180 : 0 };
            }
            if (FrameworkElementAutomationPeer.FromElement(videoChevronButton) is VideoChevronButton.ChevronAutomationPeer peer)
            {
                peer.RaisePropertyChangedEvent(
                    ExpandCollapsePatternIdentifiers.ExpandCollapseStateProperty,
                    previous ? ExpandCollapseState.Expanded : ExpandCollapseState.Collapsed,
                    open ? ExpandCollapseState.Expanded : ExpandCollapseState.Collapsed);
            }
        }
        if (open) UpdateVideoQueuePanel();
        WakeVideoControls();
    }

    private void UpdateVideoQueuePanel()
    {
        if (videoQueueCurrentTitle == null || videoQueueCurrentArtist == null || videoQueueCurrentDuration == null || videoQueueCurrentCover == null)
            return;
        var current = model.Current;
        videoQueueCurrentTitle.Text = current?.Title ?? model.Title;
        videoQueueCurrentArtist.Text = current?.Artist ?? model.Artist;
        videoQueueCurrentDuration.Text = current != null && current.Duration > 0 ? current.Length : model.DurationText;
        videoQueueCurrentCover.ArtworkUrl = current?.Artwork;
        if (videoQueueEmptyText != null)
            videoQueueEmptyText.Visibility = model.Upcoming.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private void WakeVideoControls()
    {
        if (videoDisposed) return;
        videoIdle = false;
        ApplyVideoChromeVisibility(false);
        EvaluateVideoHideTimer();
    }

    private void EvaluateVideoHideTimer()
    {
        if (videoHideTimer == null || videoDisposed) return;
        videoHideTimer.Stop();
        if (videoCheckActive || (!VideoStageOn) || !model.Playing || videoQueueOpen) return;
        videoHideTimer.Interval = TimeSpan.FromMilliseconds(MusicVideo.HideControlsMs);
        videoHideTimer.Start();
    }

    private void OnVideoHideTimerTick(DispatcherQueueTimer sender, object args)
    {
        sender.Stop();
        if (videoDisposed || videoCheckActive || !VideoStageOn) return;
        if (videoOverControls || videoPointerHeld || videoQueueOpen || !model.Playing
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
            if (ReferenceEquals(focused, videoTopBar) || ReferenceEquals(focused, videoBottomBar))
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

    private bool HasOpenVideoPopups() =>
        videoStage?.XamlRoot is { } root && VisualTreeHelper.GetOpenPopupsForXamlRoot(root).Count > 0;

    private void ApplyVideoChromeVisibility(bool hide, bool immediate = false)
    {
        if (videoTopBar == null || videoBottomBar == null) return;
        if (videoChromeHidden == hide && !immediate) return;
        videoChromeHidden = hide;

        int own = ++videoChromeGeneration;
        CancelVideoChromeBatch();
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
        bool target = hide && !videoDisposed && !videoCheckActive && VideoStageOn && IsPointerOverVideoStage();
        if (videoCursorHidden == target) return;
        videoCursorHidden = target;
        _ = ShowCursor(!target);
    }

    private bool IsPointerOverVideoStage()
    {
        if (videoStage == null || !Visible) return false;
        nint hwnd = WindowsIntegration.Handle(this);
        if (hwnd == 0 || !GetCursorPos(out var pt)) return false;
        nint hit = WindowFromPoint(pt);
        return hit != 0 && (hit == hwnd || GetAncestor(hit, 2) == hwnd) && (videoPointerInside || IsPointInStage(hwnd, pt));
    }

    private bool IsPointInStage(nint hwnd, CursorPoint pt)
    {
        if (!ScreenToClient(hwnd, ref pt) || videoStage == null) return false;
        double scale = videoStage.XamlRoot?.RasterizationScale ?? 1.0;
        double x = pt.X / scale;
        double y = pt.Y / scale;
        return x >= 0 && y >= 0 && x < videoStage.ActualWidth && y < videoStage.ActualHeight;
    }

    private static TimeSpan DoubleClickDelay()
    {
        uint ms = GetDoubleClickTime();
        return TimeSpan.FromMilliseconds(ms > 0 ? ms : 500);
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct CursorPoint
    {
        public int X;
        public int Y;
    }

    [DllImport("user32.dll")]
    private static extern int ShowCursor(bool bShow);

    [DllImport("user32.dll")]
    private static extern uint GetDoubleClickTime();

    [DllImport("user32.dll")]
    private static extern bool GetCursorPos(out CursorPoint lpPoint);

    [DllImport("user32.dll")]
    private static extern nint WindowFromPoint(CursorPoint point);

    [DllImport("user32.dll")]
    private static extern nint GetAncestor(nint hwnd, uint gaFlags);

    [DllImport("user32.dll")]
    private static extern bool ScreenToClient(nint hwnd, ref CursorPoint lpPoint);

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
        videoCheckCaption = "Yo estoy puesto pa uste', pa hacerlo otra ve', pero mi tiempo e' oro";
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
