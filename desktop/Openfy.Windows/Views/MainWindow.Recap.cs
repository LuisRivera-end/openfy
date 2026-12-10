using System.Diagnostics;
using System.Numerics;
using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.Effects;
using Microsoft.Graphics.Canvas.UI.Xaml;
using Microsoft.UI.Composition;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Input;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Openfy.Core;
using Openfy.Windows.Services;
using Openfy.Windows.ViewModels;
using Windows.Graphics.DirectX;
using Windows.Graphics.Imaging;
using Color = global::Windows.UI.Color;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    private sealed record StoryTonePalette(
        string BgTop,
        string BgMid,
        string BgBot,
        string BgOrb,
        string Surface,
        string SurfaceRaised,
        string Border,
        string TextMuted,
        string Accent,
        string AccentAlt,
        string BarMuted,
        string OnAccent);

    private static readonly Dictionary<string, StoryTonePalette> StoryPalettes = new(StringComparer.Ordinal)
    {
        ["emerald"] = new("#166B5B", "#0C3D38", "#081C22", "#472882", "#0F3B37", "#15524C", "#6EE7C8", "#DCF7EF", "#6CF5BA", "#D5C4FF", "#76C9B4", "#062216"),
        ["violet"] = new("#5829A8", "#2D1666", "#11092B", "#14635C", "#281557", "#391F78", "#B99EFF", "#EBE3FF", "#6CF5BA", "#D9C8FF", "#B4A1F5", "#0A1F15"),
        ["indigo"] = new("#2841B8", "#16246E", "#090F33", "#4D228F", "#172469", "#203187", "#8CB2FF", "#E0EBFF", "#8CE5FF", "#D5C4FF", "#80A5FF", "#081C29"),
        ["crimson"] = new("#912147", "#4F1128", "#1D0610", "#5E1966", "#451124", "#611833", "#FF9BB8", "#FFE0E8", "#FFB8A1", "#FFD6E4", "#F58CB0", "#29090D"),
        ["forest"] = new("#1B6B33", "#0F3D1E", "#061A0D", "#124C5C", "#113B1E", "#185229", "#7EE695", "#DFFAE5", "#C2F768", "#78F5AD", "#72CF89", "#0C2105"),
        ["amber"] = new("#943C14", "#542009", "#210B03", "#701F3B", "#471C09", "#66280D", "#FFAB73", "#FFE5D4", "#FFCB77", "#FFE2B3", "#F29A63", "#291403"),
        ["ocean"] = new("#106482", "#0C3852", "#181445", "#4E2A8C", "#0D384F", "#144D6B", "#73D7F5", "#DCF4FC", "#5EF2CB", "#D0BFFF", "#7CC4EB", "#05241C"),
        ["signature"] = new("#166B5B", "#103242", "#1B1140", "#5528A3", "#123E42", "#164F4D", "#78F0C8", "#DCF7EF", "#6CF5BA", "#D5C4FF", "#76C9B4", "#062216"),
    };

    private static readonly string[] TrackGradientFallbacks = ["#166B5B", "#4D228F", "#7A5210", "#2B4F6E", "#106482"];

    private Grid? recapOverlay;
    private RecapStorySession? recapSession;

    public async Task OpenRecapAsync(string periodId)
    {
        if (recapOverlay != null) return;
        var summary = await model.LoadRecapSummaryAsync(periodId);
        if (summary == null)
        {
            return;
        }
        await OpenRecapOverlayAsync(summary, checkMode: false);
    }

    private async Task OpenRecapOverlayAsync(RecapSummary summary, bool checkMode)
    {
        if (recapOverlay != null || root.XamlRoot == null) return;
        await model.LoadRecapSeenAsync();
        await model.RecapAudio.InitializeAsync();

        var previousFocus = FocusManager.GetFocusedElement(root.XamlRoot) as Control;
        var session = new RecapStorySession(this, model, summary, checkMode, previousFocus);
        recapSession = session;
        recapOverlay = session.Root;
        root.Children.Add(session.Root);
        session.Start();
    }

    private void CloseRecapOverlay()
    {
        var session = recapSession;
        var overlay = recapOverlay;
        recapSession = null;
        recapOverlay = null;
        if (session != null) session.Dispose();
        if (overlay != null)
        {
            Ui.ReleaseTree(overlay, permanent: true);
            root.Children.Remove(overlay);
        }
        session?.RestoreFocus();
    }

    private sealed class RecapStorySession : IDisposable
    {
        private readonly MainWindow window;
        private readonly MainViewModel model;
        private readonly RecapSummary summary;
        private readonly IReadOnlyList<RecapSlideSpec> slides;
        private readonly bool checkMode;
        private readonly Control? previousFocus;
        private readonly string periodLabel;
        private readonly string periodLower;

        private readonly Grid backdropTint = new() { IsHitTestVisible = false };
        private readonly TextBlock cornerCardCounter;
        private readonly Button prevNavBtn;
        private readonly Button nextNavBtn;
        private readonly Border stageShell;
        private readonly Grid stage;
        private readonly Grid stageBodyHost = new();
        private readonly Grid ambientHost = new() { IsHitTestVisible = false };
        private readonly Grid tracksBgHost = new() { IsHitTestVisible = false };
        private readonly Grid arcsLayer = new() { IsHitTestVisible = false };
        private readonly Grid progressGrid = new() { ColumnSpacing = 4, Height = 4 };
        private readonly TextBlock brandTitle;
        private readonly TextBlock brandSubtitle;
        private readonly Button muteBtn;
        private readonly Button closeBtn;
        private readonly TextBlock kbdPauseLabel;
        private readonly TextBlock liveAnnouncement = new() { Width = 1, Height = 1, Opacity = 0.001, IsHitTestVisible = false };

        private readonly List<Border> progressFillSegments = [];
        private readonly List<Border> progressTrackSegments = [];
        private readonly List<Task> pendingArtworkTasks = [];
        private string[]? topTrackGradientColors;

        private DispatcherQueueTimer? timer;
        private DispatcherQueueTimer? holdTimer;
        private DispatcherQueueTimer? spotlightTimer;
        private Action? cancelAmbientFade;
        private CanvasControl? ambientCanvas;
        private CanvasBitmap? ambientBitmap;
        private byte[]? ambientGradedPixels;
        private LoopingVideo? activeLoopingVideo;
        private bool ambientPlaying;
        private double ambientPhase;
        private long lastAmbientTick;

        private int currentIndex;
        private bool manualPaused;
        private bool holdPaused;
        private bool holdTriggered;
        private double pointerStartX;
        private double pointerStartY;
        private bool pointerTracking;
        private double elapsedMs;
        private long lastTickTimestamp;
        private bool disposed;
        private int slideGeneration;

        public Grid Root { get; }
        public int SlideCount => slides.Count;
        public int CurrentIndex => currentIndex;
        public RecapSlideSpec CurrentSlide => slides[currentIndex];
        public bool IsPaused => manualPaused || holdPaused;

        public RecapStorySession(
            MainWindow window,
            MainViewModel model,
            RecapSummary summary,
            bool checkMode,
            Control? previousFocus)
        {
            this.window = window;
            this.model = model;
            this.summary = summary;
            this.checkMode = checkMode;
            this.previousFocus = previousFocus;
            slides = RecapRules.BuildStorySlides(summary);
            periodLabel = RecapRules.FormatPeriodLabel(summary.PeriodId, summary.Partial, I18n.CurrentLocale, I18n.T);
            periodLower = RecapRules.FormatPeriodReadySubject(summary.PeriodId, I18n.CurrentLocale);

            Root = new Grid
            {
                Background = Ui.Brush("#07080A"),
                IsTabStop = true,
                RequestedTheme = ElementTheme.Dark,
            };
            Grid.SetRow(Root, 0);
            Grid.SetColumn(Root, 0);
            Grid.SetRowSpan(Root, 99);
            Grid.SetColumnSpan(Root, 99);
            Canvas.SetZIndex(Root, 950);
            Root.Clip = new RectangleGeometry();
            Root.SizeChanged += (_, args) => { if (Root.Clip is RectangleGeometry g) g.Rect = new(0, 0, args.NewSize.Width, args.NewSize.Height); };
            AutomationProperties.SetName(Root, I18n.T("recap.story.dialogAria", ("period", periodLabel)));

            Root.Children.Add(backdropTint);

            // Top-left desktop corner indicator (matches RecapStoryModal.vue .desktop-stage-corner).
            var cornerBrand = new TextBlock
            {
                Text = I18n.T("recap.title"),
                FontFamily = Ui.FontForSize(14),
                FontSize = 14,
                FontWeight = FontWeights.Bold,
                Foreground = Ui.Brush("#F4F7F5"),
            };
            var cornerPeriod = new TextBlock
            {
                Text = periodLabel,
                FontFamily = Ui.FontForSize(14),
                FontSize = 14,
                Foreground = Ui.Brush("#C2D1CC"),
            };
            cornerCardCounter = new TextBlock
            {
                FontFamily = Ui.FontForSize(14),
                FontSize = 14,
                Foreground = Ui.Brush("#C2D1CC"),
            };
            var cornerRow = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                Spacing = 10,
                HorizontalAlignment = HorizontalAlignment.Left,
                VerticalAlignment = VerticalAlignment.Top,
                Margin = new(32, 26, 0, 0),
                IsHitTestVisible = false,
                Children = { cornerBrand, cornerPeriod, cornerCardCounter },
            };
            AutomationProperties.SetAccessibilityView(cornerRow, AccessibilityView.Raw);
            Root.Children.Add(cornerRow);

            // Live announcement for screen readers.
            AutomationProperties.SetLiveSetting(liveAnnouncement, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);
            Root.Children.Add(liveAnnouncement);

            // Center layout: carousel row + bottom keyboard hints.
            var centerContainer = new Grid
            {
                HorizontalAlignment = HorizontalAlignment.Stretch,
                VerticalAlignment = VerticalAlignment.Stretch,
                Padding = new(24, 24, 24, 20),
            };
            centerContainer.RowDefinitions.Add(new() { Height = new(1, GridUnitType.Star) });
            centerContainer.RowDefinitions.Add(new() { Height = GridLength.Auto });

            var carousel = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                Spacing = 36,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
            };

            prevNavBtn = CreateDesktopNavButton("back", I18n.T("recap.actions.previousCard"), PrevSlide);
            nextNavBtn = CreateDesktopNavButton("forward", I18n.T("recap.actions.nextCard"), () => NextSlide(manual: true));

            // 9:16 stage card.
            stage = new Grid { Clip = new RectangleGeometry() };
            stage.SizeChanged += (_, args) => { if (stage.Clip is RectangleGeometry g) g.Rect = new(0, 0, args.NewSize.Width, args.NewSize.Height); };
            tracksBgHost.Clip = new RectangleGeometry();
            tracksBgHost.SizeChanged += (_, args) => { if (tracksBgHost.Clip is RectangleGeometry g) g.Rect = new(0, 0, args.NewSize.Width, args.NewSize.Height); };
            arcsLayer.Clip = new RectangleGeometry();
            arcsLayer.SizeChanged += (_, args) => { if (arcsLayer.Clip is RectangleGeometry g) g.Rect = new(0, 0, args.NewSize.Width, args.NewSize.Height); };
            stage.Children.Add(ambientHost);
            stage.Children.Add(tracksBgHost);
            stage.Children.Add(arcsLayer);

            // Chrome + body inside stage.
            var stageContent = new Grid();
            stageContent.RowDefinitions.Add(new() { Height = GridLength.Auto });
            stageContent.RowDefinitions.Add(new() { Height = new(1, GridUnitType.Star) });

            // Segmented progress bar + topbar.
            for (int i = 0; i < slides.Count; i++)
            {
                progressGrid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
                var fill = new Border
                {
                    Height = 3.5,
                    CornerRadius = new(2),
                    Background = Ui.Brush("#FFFFFF"),
                    HorizontalAlignment = HorizontalAlignment.Left,
                    Width = 0,
                };
                var track = new Border
                {
                    Height = 3.5,
                    CornerRadius = new(2),
                    Background = Ui.Brush("#FFFFFF45"),
                    Child = fill,
                };
                Grid.SetColumn(track, i);
                progressGrid.Children.Add(track);
                progressTrackSegments.Add(track);
                progressFillSegments.Add(fill);
            }
            AutomationProperties.SetName(progressGrid, I18n.T("recap.story.progressAria"));

            brandTitle = new TextBlock
            {
                FontFamily = Ui.FontForSize(13.5),
                FontSize = 13.5,
                FontWeight = FontWeights.Bold,
                Foreground = Ui.Brush("#FFFFFF"),
            };
            brandSubtitle = new TextBlock
            {
                FontFamily = Ui.FontForSize(12),
                FontSize = 12,
                Foreground = Ui.Brush("#DCF7EF"),
                TextTrimming = TextTrimming.CharacterEllipsis,
            };
            var brandStack = new StackPanel
            {
                Spacing = 1,
                VerticalAlignment = VerticalAlignment.Center,
                Children = { brandTitle, brandSubtitle },
            };
            var brandRow = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                Spacing = 9,
                VerticalAlignment = VerticalAlignment.Center,
                Children = { CreateBrandMark(26), brandStack },
            };

            muteBtn = CreateStageIconButton(model.RecapAudio.Muted ? "volumeMute" : "volume",
                I18n.T(model.RecapAudio.Muted ? "recap.actions.unmute" : "recap.actions.mute"), ToggleMute);
            closeBtn = CreateStageIconButton("close", I18n.T("common.close"), () => window.CloseRecapOverlay());

            var controlsRow = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                Spacing = 6,
                Children = { muteBtn, closeBtn },
            };

            var topbar = new Grid { MinHeight = 44 };
            topbar.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            topbar.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
            topbar.Children.Add(brandRow);
            Grid.SetColumn(controlsRow, 1);
            topbar.Children.Add(controlsRow);

            var chrome = new StackPanel
            {
                Spacing = 10,
                Padding = new(16, 14, 16, 8),
                Children = { progressGrid, topbar },
            };
            Canvas.SetZIndex(chrome, 5);
            stageContent.Children.Add(chrome);

            Grid.SetRow(stageBodyHost, 1);
            Canvas.SetZIndex(stageBodyHost, 2);
            stageContent.Children.Add(stageBodyHost);
            stage.Children.Add(stageContent);

            stageShell = new Border
            {
                Width = 416,
                Height = 740,
                CornerRadius = new(24),
                BorderThickness = new(2),
                Child = stage,
            };

            carousel.Children.Add(prevNavBtn);
            carousel.Children.Add(stageShell);
            carousel.Children.Add(nextNavBtn);
            centerContainer.Children.Add(carousel);

            // Bottom keyboard bar.
            kbdPauseLabel = new TextBlock
            {
                Text = I18n.T("recap.story.kbdHintPause"),
                FontFamily = Ui.FontForSize(13),
                FontSize = 13,
                Foreground = Ui.Brush("#D4E0DC"),
                VerticalAlignment = VerticalAlignment.Center,
            };
            var kbdBar = new Border
            {
                HorizontalAlignment = HorizontalAlignment.Center,
                Margin = new(0, 14, 0, 0),
                Padding = new(18, 8, 18, 8),
                CornerRadius = new(18),
                Background = Ui.Brush("#131C1D"),
                BorderBrush = Ui.Brush("#596F6B"),
                BorderThickness = new(1),
                Child = new StackPanel
                {
                    Orientation = Orientation.Horizontal,
                    Spacing = 18,
                    Children =
                    {
                        CreateKbdPair(["←", "→"], I18n.T("recap.story.kbdHintChange")),
                        new StackPanel
                        {
                            Orientation = Orientation.Horizontal,
                            Spacing = 6,
                            Children = { CreateKeyCap(I18n.T("recap.story.kbdSpace")), kbdPauseLabel },
                        },
                        CreateKbdPair([I18n.T("recap.story.kbdEsc")], I18n.T("recap.story.kbdHintClose")),
                    },
                },
            };
            Grid.SetRow(kbdBar, 1);
            centerContainer.Children.Add(kbdBar);
            Root.Children.Add(centerContainer);

            AttachHandlers();
            UpdateStageDimensions();
        }

        public void Start()
        {
            model.RecapAudio.StateChanged += OnAudioStateChanged;
            if (!checkMode)
                _ = PlayCurrentSlideAudioAsync();
            _ = PreloadTopTrackColorsAsync();
            RenderCurrentSlide(animateEntrance: !checkMode);
            StartProgressTimer();
            Root.Focus(FocusState.Programmatic);
        }

        public void SelectSlideForCheck(int index, bool settled, bool animateEntrance = false)
        {
            currentIndex = Math.Clamp(index, 0, slides.Count - 1);
            manualPaused = true;
            holdPaused = false;
            RenderCurrentSlide(animateEntrance: animateEntrance, forceSettled: settled);
            UpdateProgressDisplay(1.0);
        }

        internal sealed record BodyOpacityCheck(
            double ElementOpacity,
            double VisualOpacity,
            double EffectiveOpacity,
            double? SpotlightFrameEffectiveOpacity,
            double? SpotlightCopyEffectiveOpacity,
            double? AmbientEffectiveOpacity);

        public BodyOpacityCheck GetBodyOpacityForCheck()
        {
            if (stageBodyHost.Children.FirstOrDefault() is not FrameworkElement body)
                return new(0, 0, 0, null, null, null);

            static double EffectiveOf(FrameworkElement el, out double elOp, out double visOp)
            {
                elOp = el.Opacity;
                var vis = MotionUi.GetAttachment(el)?.Visual ?? ElementCompositionPreview.GetElementVisual(el);
                visOp = vis.Opacity;
                return elOp * visOp;
            }

            double bodyEffective = EffectiveOf(body, out double bodyElOp, out double bodyVisOp);
            double? frameEff = null;
            double? copyEff = null;
            if (CurrentSlide.Id is "topArtist" or "topAlbum" && body is Grid spotlightRoot)
            {
                if (spotlightRoot.Children.LastOrDefault() is Grid heroGrid && heroGrid.Children.Count >= 2)
                {
                    if (heroGrid.Children[0] is FrameworkElement frameEl)
                        frameEff = EffectiveOf(frameEl, out _, out _);
                    if (heroGrid.Children[1] is FrameworkElement copyEl)
                        copyEff = EffectiveOf(copyEl, out _, out _);
                }
            }
            double? ambientEff = ambientHost.Children.Count > 0
                ? EffectiveOf(ambientHost, out _, out _)
                : null;

            return new(bodyElOp, bodyVisOp, bodyEffective, frameEff, copyEff, ambientEff);
        }

        private void AttachHandlers()
        {
            Root.SizeChanged += OnRootSizeChanged;
            Root.PreviewKeyDown += OnPreviewKeyDown;
            stage.PointerPressed += OnStagePointerPressed;
            stage.PointerReleased += OnStagePointerReleased;
            stage.PointerCanceled += OnStagePointerCanceled;
            progressGrid.SizeChanged += OnProgressSizeChanged;
        }

        private void OnRootSizeChanged(object sender, SizeChangedEventArgs e) => UpdateStageDimensions();

        private void OnProgressSizeChanged(object sender, SizeChangedEventArgs e) => UpdateProgressDisplay(CurrentProgressRatio());

        private void UpdateStageDimensions()
        {
            double availH = Math.Max(420, window.root.ActualHeight - 130);
            double availW = Math.Max(300, window.root.ActualWidth - 220);
            double targetH = Math.Clamp(availH, 460, 740);
            double targetW = Math.Min(416, targetH * (416.0 / 740.0));
            if (targetW > availW)
            {
                targetW = Math.Max(280, availW);
                targetH = targetW * (740.0 / 416.0);
            }
            stageShell.Width = Math.Round(targetW);
            stageShell.Height = Math.Round(targetH);
            prevNavBtn.Visibility = window.root.ActualWidth >= 680 ? Visibility.Visible : Visibility.Collapsed;
            nextNavBtn.Visibility = window.root.ActualWidth >= 680 ? Visibility.Visible : Visibility.Collapsed;
        }

        private void OnPreviewKeyDown(object sender, KeyRoutedEventArgs e)
        {
            switch (e.Key)
            {
                case global::Windows.System.VirtualKey.Escape:
                    e.Handled = true;
                    window.CloseRecapOverlay();
                    break;
                case global::Windows.System.VirtualKey.Left:
                    e.Handled = true;
                    PrevSlide();
                    break;
                case global::Windows.System.VirtualKey.Right:
                    e.Handled = true;
                    NextSlide(manual: true);
                    break;
                case global::Windows.System.VirtualKey.Space:
                    e.Handled = true;
                    ToggleManualPause();
                    break;
                case global::Windows.System.VirtualKey.Tab:
                    e.Handled = true;
                    CycleFocus();
                    break;
            }
        }

        private void CycleFocus()
        {
            if (Root.XamlRoot == null) return;
            var list = new List<Button>();
            if (prevNavBtn.Visibility == Visibility.Visible && prevNavBtn.IsEnabled) list.Add(prevNavBtn);
            list.Add(muteBtn);
            list.Add(closeBtn);
            foreach (var b in FindButtons(stageBodyHost))
                if (b.IsEnabled && b.Visibility == Visibility.Visible) list.Add(b);
            if (nextNavBtn.Visibility == Visibility.Visible && nextNavBtn.IsEnabled) list.Add(nextNavBtn);
            if (list.Count == 0) return;

            bool shift = InputKeyboardSource.GetKeyStateForCurrentThread(global::Windows.System.VirtualKey.Shift)
                .HasFlag(global::Windows.UI.Core.CoreVirtualKeyStates.Down);
            var focused = FocusManager.GetFocusedElement(Root.XamlRoot) as Button;
            int idx = focused != null ? list.IndexOf(focused) : -1;
            int nextIdx = idx < 0 ? 0 : (idx + (shift ? -1 : 1) + list.Count) % list.Count;
            list[nextIdx].Focus(FocusState.Keyboard);
        }

        private static IEnumerable<Button> FindButtons(DependencyObject node)
        {
            if (node is Button b) yield return b;
            for (int i = 0; i < VisualTreeHelper.GetChildrenCount(node); i++)
                foreach (var nested in FindButtons(VisualTreeHelper.GetChild(node, i))) yield return nested;
        }

        private static bool IsInsideButton(DependencyObject? source)
        {
            var cur = source;
            while (cur != null)
            {
                if (cur is Button) return true;
                cur = VisualTreeHelper.GetParent(cur);
            }
            return false;
        }

        private void OnStagePointerPressed(object sender, PointerRoutedEventArgs e)
        {
            if (e.OriginalSource is DependencyObject dep && IsInsideButton(dep)) return;
            var pt = e.GetCurrentPoint(stage);
            if (!pt.Properties.IsLeftButtonPressed) return;

            pointerTracking = true;
            holdTriggered = false;
            pointerStartX = pt.Position.X;
            pointerStartY = pt.Position.Y;
            stage.CapturePointer(e.Pointer);

            holdTimer?.Stop();
            holdTimer ??= CreateHoldTimer();
            holdTimer.Start();
        }

        private DispatcherQueueTimer CreateHoldTimer()
        {
            var t = window.DispatcherQueue.CreateTimer();
            t.Interval = TimeSpan.FromMilliseconds(180);
            t.IsRepeating = false;
            t.Tick += (_, _) =>
            {
                if (disposed || !pointerTracking || !MotionUi.BaseMotion) return;
                holdTriggered = true;
                SetHoldPaused(true);
            };
            return t;
        }

        private void OnStagePointerReleased(object sender, PointerRoutedEventArgs e)
        {
            holdTimer?.Stop();
            if (holdPaused)
            {
                SetHoldPaused(false);
                if (holdTriggered)
                {
                    holdTriggered = false;
                    pointerTracking = false;
                    try { stage.ReleasePointerCapture(e.Pointer); } catch { }
                    return;
                }
            }
            if (!pointerTracking) return;
            pointerTracking = false;
            try { stage.ReleasePointerCapture(e.Pointer); } catch { }

            if (e.OriginalSource is DependencyObject dep && IsInsideButton(dep)) return;
            var pt = e.GetCurrentPoint(stage);
            if (Math.Abs(pt.Position.X - pointerStartX) > 14 || Math.Abs(pt.Position.Y - pointerStartY) > 14) return;
            if (stage.ActualWidth <= 0) return;

            if (pt.Position.X < stage.ActualWidth / 3.0) PrevSlide();
            else NextSlide(manual: true);
        }

        private void OnStagePointerCanceled(object sender, PointerRoutedEventArgs e)
        {
            holdTimer?.Stop();
            pointerTracking = false;
            holdTriggered = false;
            SetHoldPaused(false);
        }

        private void ToggleManualPause()
        {
            manualPaused = !manualPaused;
            OnPauseStateChanged();
        }

        private void SetHoldPaused(bool value)
        {
            if (holdPaused == value) return;
            holdPaused = value;
            OnPauseStateChanged();
        }

        private void OnPauseStateChanged()
        {
            bool paused = IsPaused;
            if (!checkMode)
            {
                if (paused) model.RecapAudio.Pause();
                else model.RecapAudio.Resume();
            }
            if (activeLoopingVideo != null)
            {
                if (!paused && MotionUi.RichMotion) activeLoopingVideo.Play();
                else activeLoopingVideo.Pause();
            }
            ambientPlaying = !paused && MotionUi.RichMotion;
            UpdateChromeStatus();
        }

        private void ToggleMute()
        {
            model.RecapAudio.ToggleMute();
        }

        private void OnAudioStateChanged()
        {
            if (disposed) return;
            bool muted = model.RecapAudio.Muted;
            Ui.SetIcon(muteBtn, muted ? "volumeMute" : "volume", 19);
            string label = I18n.T(muted ? "recap.actions.unmute" : "recap.actions.mute");
            AutomationProperties.SetName(muteBtn, label);
            ToolTipService.SetToolTip(muteBtn, label);
        }

        public void PrevSlide()
        {
            if (currentIndex == 0)
            {
                elapsedMs = 0;
                lastTickTimestamp = Stopwatch.GetTimestamp();
                RenderCurrentSlide(animateEntrance: !checkMode);
                StartProgressTimer();
                return;
            }
            GoToSlide(currentIndex - 1);
        }

        public void NextSlide(bool manual)
        {
            if (currentIndex >= slides.Count - 1) return;
            GoToSlide(currentIndex + 1);
        }

        private void GoToSlide(int index)
        {
            int bounded = Math.Clamp(index, 0, slides.Count - 1);
            manualPaused = false;
            holdPaused = false;
            currentIndex = bounded;
            if (bounded >= slides.Count - 1 || CurrentSlide.Id == "summary")
                _ = model.MarkRecapSeenAsync(summary.PeriodId);

            if (!checkMode)
                _ = PlayCurrentSlideAudioAsync();

            RenderCurrentSlide(animateEntrance: !checkMode);
            StartProgressTimer();
            liveAnnouncement.Text = $"{periodLabel} · {I18n.T("recap.meta.cardOfTotal", ("current", currentIndex + 1), ("total", slides.Count))}";
        }

        private Task PlayCurrentSlideAudioAsync()
        {
            int dwell = RecapRules.ContiguousTrackDwellMs(slides, currentIndex);
            return model.RecapAudio.PlayAsync(CurrentSlide.TrackKey, dwell > 0 ? dwell : null);
        }

        private void UpdateChromeStatus()
        {
            var pal = StoryPalettes.GetValueOrDefault(CurrentSlide.Tone, StoryPalettes["emerald"]);
            bool reduced = !MotionUi.BaseMotion;
            bool paused = IsPaused;
            brandTitle.Text = CurrentSlide.Id == "intro" ? "Openfy" : I18n.T("recap.title");
            brandSubtitle.Text = CurrentSlide.Id == "intro" && !paused
                ? I18n.T("recap.title")
                : paused && !reduced
                    ? I18n.T("recap.story.pausedPrefix", ("period", periodLabel))
                    : periodLabel;
            brandSubtitle.Foreground = Ui.Brush(pal.TextMuted);
            kbdPauseLabel.Text = I18n.T(paused ? "recap.story.kbdHintResume" : "recap.story.kbdHintPause");
            cornerCardCounter.Text = I18n.T("recap.meta.cardOfTotal", ("current", currentIndex + 1), ("total", slides.Count));
            prevNavBtn.IsEnabled = currentIndex > 0;
            nextNavBtn.IsEnabled = currentIndex < slides.Count - 1;
            AutomationProperties.SetName(progressGrid, paused
                ? I18n.T("recap.story.progressPausedAria", ("current", currentIndex + 1), ("total", slides.Count))
                : I18n.T("recap.story.progressAria"));
        }

        private void StartProgressTimer()
        {
            elapsedMs = 0;
            lastTickTimestamp = Stopwatch.GetTimestamp();
            int? dwell = CurrentSlide.DwellMs;
            bool reduced = !MotionUi.BaseMotion;

            if (dwell == null || reduced || checkMode)
            {
                timer?.Stop();
                UpdateProgressDisplay(1.0);
                return;
            }

            UpdateProgressDisplay(0.0);
            if (timer == null)
            {
                timer = window.DispatcherQueue.CreateTimer();
                timer.Interval = TimeSpan.FromMilliseconds(33);
                timer.Tick += OnProgressTick;
            }
            timer.Start();
        }

        private double CurrentProgressRatio()
        {
            int? dwell = CurrentSlide.DwellMs;
            if (dwell == null || !MotionUi.BaseMotion || checkMode) return 1.0;
            return Math.Clamp(elapsedMs / dwell.Value, 0.0, 1.0);
        }

        private void OnProgressTick(DispatcherQueueTimer sender, object args)
        {
            if (disposed) { sender.Stop(); return; }
            int? dwell = CurrentSlide.DwellMs;
            if (dwell == null || !MotionUi.BaseMotion)
            {
                sender.Stop();
                UpdateProgressDisplay(1.0);
                return;
            }

            long now = Stopwatch.GetTimestamp();
            if (!IsPaused && lastTickTimestamp > 0)
            {
                double dtMs = (now - lastTickTimestamp) * 1000.0 / Stopwatch.Frequency;
                elapsedMs += dtMs;
            }
            lastTickTimestamp = now;

            double ratio = Math.Clamp(elapsedMs / dwell.Value, 0.0, 1.0);
            UpdateProgressDisplay(ratio);
            if (ratio >= 1.0)
            {
                sender.Stop();
                if (currentIndex < slides.Count - 1)
                    NextSlide(manual: false);
            }
        }

        private void UpdateProgressDisplay(double activeRatio)
        {
            for (int i = 0; i < progressFillSegments.Count; i++)
            {
                double segWidth = progressTrackSegments[i].ActualWidth;
                if (segWidth <= 0)
                    segWidth = Math.Max(10, (stageShell.Width - 32 - 4 * (progressFillSegments.Count - 1)) / Math.Max(1, progressFillSegments.Count));

                double fillRatio = i < currentIndex ? 1.0 : i > currentIndex ? 0.0 : Math.Clamp(activeRatio, 0.0, 1.0);
                progressFillSegments[i].Width = segWidth * fillRatio;
            }
        }

        public async Task WaitPendingArtworkAsync(int timeoutMs = 4000)
        {
            var pending = pendingArtworkTasks.ToArray();
            if (pending.Length == 0) return;
            await Task.WhenAny(Task.WhenAll(pending), Task.Delay(timeoutMs));
        }

        private void ClearStageDynamicLayers()
        {
            spotlightTimer?.Stop();
            ReleaseLoopingVideo();
            ReleaseAmbient();
            pendingArtworkTasks.Clear();
            Ui.ReleaseTree(stageBodyHost, permanent: true);
            stageBodyHost.Children.Clear();
            tracksBgHost.Children.Clear();
            arcsLayer.Children.Clear();
        }

        private void ReleaseLoopingVideo()
        {
            var vid = activeLoopingVideo;
            activeLoopingVideo = null;
            if (vid == null) return;
            (vid.View.Parent as Panel)?.Children.Remove(vid.View);
            vid.Release();
        }

        private void ReleaseAmbient()
        {
            ambientPlaying = false;
            ResetAmbientHostOpacity();
            if (ambientCanvas != null)
            {
                ambientCanvas.Draw -= DrawAmbient;
                ambientCanvas.RemoveFromVisualTree();
                ambientCanvas = null;
            }
            ambientBitmap?.Dispose();
            ambientBitmap = null;
            ambientGradedPixels = null;
            ambientHost.Children.Clear();
        }

        private void ResetAmbientHostOpacity()
        {
            cancelAmbientFade?.Invoke();
            cancelAmbientFade = null;
            ambientHost.Opacity = 1.0;
            if (MotionUi.GetAttachment(ambientHost)?.Visual is { } visual)
            {
                visual.StopAnimation("Opacity");
                visual.Opacity = 1f;
            }
        }

        private Action FadeInCompositionElement(FrameworkElement element, int ownGen, int durationMs, bool waitForLoaded)
        {
            element.Opacity = 1.0;
            var att = MotionUi.GetOrCreate(element);
            var visual = MotionUi.EnsureVisual(element, att);
            visual.StopAnimation("Opacity");
            visual.Opacity = 0f;

            bool cleaned = false;
            bool started = false;
            CompositionScopedBatch? batch = null;
            global::Windows.Foundation.TypedEventHandler<object, CompositionBatchCompletedEventArgs>? completed = null;
            var fallbackTimer = window.DispatcherQueue.CreateTimer();
            fallbackTimer.Interval = TimeSpan.FromMilliseconds(durationMs + 220);
            fallbackTimer.IsRepeating = false;

            RoutedEventHandler? onLoaded = null;

            void Cleanup()
            {
                if (cleaned) return;
                cleaned = true;
                if (onLoaded != null) element.Loaded -= onLoaded;
                fallbackTimer.Stop();
                if (batch != null)
                {
                    if (completed != null) batch.Completed -= completed;
                    completed = null;
                    batch.Dispose();
                    batch = null;
                }
            }

            void EnsureVisible()
            {
                Cleanup();
                if (disposed || ownGen != slideGeneration) return;
                visual.StopAnimation("Opacity");
                visual.Opacity = 1f;
                element.Opacity = 1.0;
            }

            fallbackTimer.Tick += (_, _) => EnsureVisible();
            fallbackTimer.Start();

            void StartAnimation()
            {
                if (cleaned || started || disposed || ownGen != slideGeneration) return;
                started = true;
                var compositor = visual.Compositor;
                using var ease = MotionTokens.EaseStandard(compositor);
                using var anim = compositor.CreateScalarKeyFrameAnimation();
                anim.InsertKeyFrame(0f, 0f);
                anim.InsertKeyFrame(1f, 1f, ease);
                anim.Duration = TimeSpan.FromMilliseconds(durationMs);

                batch = compositor.CreateScopedBatch(CompositionBatchTypes.Animation);
                completed = (_, _) => EnsureVisible();
                batch.Completed += completed;
                visual.StartAnimation("Opacity", anim);
                batch.End();
            }

            if (!waitForLoaded || element.IsLoaded)
            {
                StartAnimation();
            }
            else
            {
                onLoaded = (_, _) =>
                {
                    element.Loaded -= onLoaded;
                    StartAnimation();
                };
                element.Loaded += onLoaded;
            }

            return Cleanup;
        }

        private void RenderCurrentSlide(bool animateEntrance, bool forceSettled = false)
        {
            if (disposed) return;
            int ownGen = ++slideGeneration;
            ClearStageDynamicLayers();

            var slide = CurrentSlide;
            var pal = StoryPalettes.GetValueOrDefault(slide.Tone, StoryPalettes["emerald"]);
            UpdateChromeStatus();

            // Outer backdrop glow & stage border.
            var outerGlow = new RadialGradientBrush
            {
                Center = new(0.5, 0.45),
                GradientOrigin = new(0.5, 0.45),
                RadiusX = 0.65,
                RadiusY = 0.72,
            };
            var topColor = Ui.Brush(pal.BgTop).Color;
            outerGlow.GradientStops.Add(new() { Color = Color.FromArgb(140, topColor.R, topColor.G, topColor.B), Offset = 0 });
            outerGlow.GradientStops.Add(new() { Color = Ui.Brush("#07090BF2").Color, Offset = 0.78 });
            backdropTint.Background = outerGlow;

            stageShell.BorderBrush = Ui.Brush(pal.Border);
            stageShell.Background = Ui.Brush(pal.BgBot);

            var stageGrad = new LinearGradientBrush { StartPoint = new(0.15, 0), EndPoint = new(0.85, 1) };
            stageGrad.GradientStops.Add(new() { Color = Ui.Brush(pal.BgTop).Color, Offset = 0 });
            stageGrad.GradientStops.Add(new() { Color = Ui.Brush(pal.BgMid).Color, Offset = 0.48 });
            stageGrad.GradientStops.Add(new() { Color = Ui.Brush(pal.BgBot).Color, Offset = 1 });
            stage.Background = stageGrad;

            bool isAmbientStage = slide.Id == "topTrack" && !string.IsNullOrEmpty(summary.Top.Tracks.FirstOrDefault()?.Artwork);
            bool isTracksStage = slide.Id == "topTracks";
            bool isSpotlightStage = slide.Id is "topArtist" or "topAlbum";

            if (!isAmbientStage && !isTracksStage && !isSpotlightStage)
                BuildAcousticArcs(pal);

            if (isAmbientStage)
                _ = SetupAmbientBackgroundAsync(summary.Top.Tracks[0].Artwork!, ownGen, immediate: true, scrimDark: false);

            if (isTracksStage)
                SetupTopTracksGradient(ownGen);

            FrameworkElement body = slide.Id switch
            {
                "intro" => BuildIntroSlide(pal),
                "minutes" => BuildMinutesSlide(pal, animateEntrance),
                "topTrack" => BuildTopTrackSlide(pal, ownGen),
                "topTracks" => BuildTopTracksSlide(pal),
                "topArtist" => BuildSpotlightSlide(pal, "artist", ownGen, animateEntrance, forceSettled),
                "topArtists" => BuildTopArtistsSlide(pal),
                "topAlbum" => BuildSpotlightSlide(pal, "album", ownGen, animateEntrance, forceSettled),
                "topAlbums" => BuildTopAlbumsSlide(pal),
                "topGenres" => BuildTopGenresSlide(pal),
                "hour" => BuildHourSlide(pal),
                "weekday" => BuildWeekdaySlide(pal),
                "streak" => BuildStreakSlide(pal),
                "discoveries" => BuildDiscoveriesSlide(pal),
                _ => BuildSummarySlide(pal),
            };

            stageBodyHost.Children.Add(body);

            if (animateEntrance && MotionUi.RichMotion && !isSpotlightStage)
            {
                // Animate strictly via the Composition Visual with a 0->1 keyframe and safety fallback
                // so XAML UIElement.Opacity never stays stuck at 0.
                var cancelEntrance = FadeInCompositionElement(body, ownGen, durationMs: 220, waitForLoaded: true);
                Ui.OnRelease(body, cancelEntrance);
            }
        }

        private void BuildAcousticArcs(StoryTonePalette pal)
        {
            var topArc = new Ellipse
            {
                Width = 360, Height = 360,
                Stroke = Ui.Brush(pal.Accent), StrokeThickness = 1.5, Opacity = 0.18,
                HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top,
                Margin = new(0, -40, -120, 0),
            };
            var outerArc = new Ellipse
            {
                Width = 520, Height = 520,
                Stroke = Ui.Brush("#FFFFFF"), StrokeThickness = 1, Opacity = 0.11,
                HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top,
                Margin = new(0, -120, -200, 0),
            };
            var bottomArc = new Ellipse
            {
                Width = 420, Height = 420,
                Stroke = Ui.Brush(pal.AccentAlt), StrokeThickness = 1.5, Opacity = 0.17,
                HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Bottom,
                Margin = new(-140, 0, 0, -140),
            };
            arcsLayer.Children.Add(outerArc);
            arcsLayer.Children.Add(topArc);
            arcsLayer.Children.Add(bottomArc);
        }

        // -----------------------------------------------------------------------------------------
        // Ambient Canvas (Win2D graded artwork + blur + scrim)
        // -----------------------------------------------------------------------------------------
        private async Task SetupAmbientBackgroundAsync(string artworkUrl, int ownGen, bool immediate, bool scrimDark)
        {
            try
            {
                var result = await model.Artwork.GetAsync(artworkUrl, 128);
                if (disposed || ownGen != slideGeneration) return;
                var raw = await Graphics.ArtworkPixels.LoadAsync(result.Path);
                if (disposed || ownGen != slideGeneration || raw == null) return;

                var graded = new byte[raw.Length];
                for (int i = 0; i < raw.Length; i += 4)
                {
                    var (r, g, b) = Ambient.Grade(raw[i + 2] / 255f, raw[i + 1] / 255f, raw[i] / 255f);
                    graded[i] = (byte)Math.Clamp((int)Math.Round(b * 255f), 0, 255);
                    graded[i + 1] = (byte)Math.Clamp((int)Math.Round(g * 255f), 0, 255);
                    graded[i + 2] = (byte)Math.Clamp((int)Math.Round(r * 255f), 0, 255);
                    graded[i + 3] = 255;
                }
                ambientGradedPixels = graded;
                ambientHost.Children.Clear();

                var canvas = new CanvasControl { IsHitTestVisible = false, ClearColor = Microsoft.UI.Colors.Transparent };
                ambientCanvas = canvas;
                ambientPlaying = !IsPaused && MotionUi.RichMotion;
                lastAmbientTick = Stopwatch.GetTimestamp();
                canvas.CreateResources += (_, _) =>
                {
                    ambientBitmap?.Dispose();
                    ambientBitmap = ambientGradedPixels == null ? null : CanvasBitmap.CreateFromBytes(
                        canvas, ambientGradedPixels, Ambient.TextureSize, Ambient.TextureSize, DirectXPixelFormat.B8G8R8A8UIntNormalized);
                };
                canvas.Draw += DrawAmbient;
                ambientHost.Children.Add(canvas);

                var scrim = new LinearGradientBrush { StartPoint = new(0, 0), EndPoint = new(0, 1) };
                if (scrimDark)
                {
                    scrim.GradientStops.Add(new() { Color = Ui.Brush("#06091085").Color, Offset = 0 });
                    scrim.GradientStops.Add(new() { Color = Ui.Brush("#06091057").Color, Offset = 0.44 });
                    scrim.GradientStops.Add(new() { Color = Ui.Brush("#060910C2").Color, Offset = 0.80 });
                    scrim.GradientStops.Add(new() { Color = Ui.Brush("#060910EB").Color, Offset = 1.0 });
                }
                else
                {
                    scrim.GradientStops.Add(new() { Color = Ui.Brush("#0609108F").Color, Offset = 0 });
                    scrim.GradientStops.Add(new() { Color = Ui.Brush("#0609106B").Color, Offset = 0.48 });
                    scrim.GradientStops.Add(new() { Color = Ui.Brush("#060910A8").Color, Offset = 1.0 });
                }
                ambientHost.Children.Add(new Border { Background = scrim, IsHitTestVisible = false });

                if (!immediate && MotionUi.BaseMotion)
                {
                    ResetAmbientHostOpacity();
                    cancelAmbientFade = FadeInCompositionElement(ambientHost, ownGen, durationMs: 480, waitForLoaded: !ambientHost.IsLoaded);
                }
                else
                {
                    ResetAmbientHostOpacity();
                }
            }
            catch (Exception error)
            {
                SessionLog.Write("recap.ambient", "failed", artworkUrl, error: error);
            }
        }

        private void DrawAmbient(CanvasControl sender, CanvasDrawEventArgs args)
        {
            if (disposed || ambientBitmap == null || sender.ActualWidth <= 0 || sender.ActualHeight <= 0) return;
            long now = Stopwatch.GetTimestamp();
            double dt = lastAmbientTick > 0 ? Math.Clamp((now - lastAmbientTick) / (double)Stopwatch.Frequency, 0, 0.1) : 0;
            lastAmbientTick = now;
            if (ambientPlaying) ambientPhase += dt * 0.45;

            float w = (float)sender.ActualWidth;
            float h = (float)sender.ActualHeight;
            float dx = (float)(Math.Sin(ambientPhase) * w * 0.06);
            float dy = (float)(Math.Cos(ambientPhase * 0.83) * h * 0.05);

            using var blur = new GaussianBlurEffect
            {
                Source = ambientBitmap,
                BlurAmount = 14f,
                BorderMode = EffectBorderMode.Hard,
            };
            using var transform = new Transform2DEffect
            {
                Source = blur,
                TransformMatrix = Matrix3x2.CreateScale(w / Ambient.TextureSize * 1.25f, h / Ambient.TextureSize * 1.25f)
                    * Matrix3x2.CreateTranslation(-w * 0.125f + dx, -h * 0.125f + dy),
            };
            args.DrawingSession.DrawImage(transform);
            if (ambientPlaying && !checkMode)
                sender.Invalidate();
        }

        // -----------------------------------------------------------------------------------------
        // Top 5 Tracks Dominant-Color Gradient
        // -----------------------------------------------------------------------------------------
        private async Task PreloadTopTrackColorsAsync()
        {
            var topFive = summary.Top.Tracks.Take(5).ToArray();
            if (topFive.Length == 0) return;
            var colors = new string[topFive.Length];
            for (int i = 0; i < topFive.Length; i++)
            {
                string fallback = TrackGradientFallbacks[i % TrackGradientFallbacks.Length];
                string? raw = await ExtractDominantColorAsync(topFive[i].Artwork);
                colors[i] = RecapRules.NormalizeTrackGradientColor(raw ?? fallback);
            }
            topTrackGradientColors = colors;
            if (!disposed && CurrentSlide.Id == "topTracks")
                ApplyTopTracksGradient(colors);
        }

        private async Task<string?> ExtractDominantColorAsync(string? artworkUrl)
        {
            if (string.IsNullOrWhiteSpace(artworkUrl)) return null;
            try
            {
                var result = await model.Artwork.GetAsync(artworkUrl, 128);
                if (!File.Exists(result.Path)) return result.Palette.FirstOrDefault();
                await using var file = File.OpenRead(result.Path);
                using var stream = file.AsRandomAccessStream();
                var decoder = await BitmapDecoder.CreateAsync(stream);
                var transform = new BitmapTransform
                {
                    ScaledWidth = 64,
                    ScaledHeight = 64,
                    InterpolationMode = BitmapInterpolationMode.Fant,
                };
                var data = await decoder.GetPixelDataAsync(
                    BitmapPixelFormat.Rgba8,
                    BitmapAlphaMode.Premultiplied,
                    transform,
                    ExifOrientationMode.RespectExifOrientation,
                    ColorManagementMode.ColorManageToSRgb);
                var pixels = data.DetachPixelData();
                return AlbumTint.Dominant(pixels, 64, 64, 4) ?? result.Palette.FirstOrDefault();
            }
            catch
            {
                return null;
            }
        }

        private void SetupTopTracksGradient(int ownGen)
        {
            int count = Math.Min(5, summary.Top.Tracks.Length);
            if (count <= 0) return;
            if (topTrackGradientColors is { Length: > 0 } ready)
            {
                ApplyTopTracksGradient(ready);
                return;
            }

            var initial = Enumerable.Range(0, count)
                .Select(i => RecapRules.NormalizeTrackGradientColor(TrackGradientFallbacks[i % TrackGradientFallbacks.Length]))
                .ToArray();
            ApplyTopTracksGradient(initial);

            _ = Task.Run(async () =>
            {
                await PreloadTopTrackColorsAsync();
                window.DispatcherQueue.TryEnqueue(() =>
                {
                    if (!disposed && ownGen == slideGeneration && CurrentSlide.Id == "topTracks" && topTrackGradientColors != null)
                        ApplyTopTracksGradient(topTrackGradientColors);
                });
            });
        }

        private void ApplyTopTracksGradient(string[] colors)
        {
            tracksBgHost.Children.Clear();
            if (colors.Length == 0) return;

            var grad = new LinearGradientBrush { StartPoint = new(0.5, 0), EndPoint = new(0.5, 1) };
            grad.GradientStops.Add(new() { Color = Ui.Brush(colors[0]).Color, Offset = 0 });
            if (colors.Length == 1)
            {
                grad.GradientStops.Add(new() { Color = Ui.Brush(colors[0]).Color, Offset = 1 });
            }
            else
            {
                for (int i = 0; i < colors.Length; i++)
                {
                    double stop = 0.32 + ((double)i / (colors.Length - 1)) * 0.50;
                    grad.GradientStops.Add(new() { Color = Ui.Brush(colors[i]).Color, Offset = stop });
                }
                grad.GradientStops.Add(new() { Color = Ui.Brush(colors[^1]).Color, Offset = 1.0 });
            }

            tracksBgHost.Children.Add(new Border { Background = grad });
            var veil = new LinearGradientBrush { StartPoint = new(0.5, 0), EndPoint = new(0.5, 1) };
            veil.GradientStops.Add(new() { Color = Ui.Brush("#0609107A").Color, Offset = 0.0 });
            veil.GradientStops.Add(new() { Color = Ui.Brush("#06091070").Color, Offset = 0.20 });
            veil.GradientStops.Add(new() { Color = Ui.Brush("#06091038").Color, Offset = 0.38 });
            veil.GradientStops.Add(new() { Color = Ui.Brush("#06091033").Color, Offset = 0.84 });
            veil.GradientStops.Add(new() { Color = Ui.Brush("#06091047").Color, Offset = 1.0 });
            tracksBgHost.Children.Add(new Border { Background = veil });
        }

        // -----------------------------------------------------------------------------------------
        // Slide Builders (01..14)
        // -----------------------------------------------------------------------------------------
        private static Grid SlideContainer(bool topAligned = false)
        {
            var grid = new Grid { Padding = new(22, 8, 22, 18) };
            if (topAligned)
            {
                grid.RowDefinitions.Add(new() { Height = GridLength.Auto });
                grid.RowDefinitions.Add(new() { Height = new(1, GridUnitType.Star) });
            }
            else
            {
                grid.RowDefinitions.Add(new() { Height = GridLength.Auto });
                grid.RowDefinitions.Add(new() { Height = new(1, GridUnitType.Star) });
                grid.RowDefinitions.Add(new() { Height = GridLength.Auto });
            }
            return grid;
        }

        private static StackPanel SlideHead(string title, string? subtitle, StoryTonePalette pal, bool large = false)
        {
            var stack = new StackPanel { Spacing = 6 };
            stack.Children.Add(new TextBlock
            {
                Text = title,
                FontFamily = Ui.FontForSize(large ? 34 : 28),
                FontSize = large ? 33 : 27,
                FontWeight = FontWeights.ExtraBold,
                CharacterSpacing = -30,
                LineHeight = large ? 35 : 30,
                Foreground = Ui.Brush("#FFFFFF"),
                TextWrapping = TextWrapping.Wrap,
            });
            if (!string.IsNullOrWhiteSpace(subtitle))
            {
                stack.Children.Add(new TextBlock
                {
                    Text = subtitle,
                    FontFamily = Ui.FontForSize(15),
                    FontSize = 14.5,
                    FontWeight = FontWeights.Medium,
                    LineHeight = 20,
                    Foreground = Ui.Brush(pal.TextMuted),
                    TextWrapping = TextWrapping.Wrap,
                });
            }
            return stack;
        }

        private FrameworkElement BuildIntroSlide(StoryTonePalette pal)
        {
            var rootGrid = new Grid { Padding = new(22, 6, 22, 18) };
            rootGrid.RowDefinitions.Add(new() { Height = new(1, GridUnitType.Star) });
            rootGrid.RowDefinitions.Add(new() { Height = GridLength.Auto });
            rootGrid.RowDefinitions.Add(new() { Height = GridLength.Auto });

            string[] covers = RecapRules.CollectCoverUrls(summary, 3);
            string? c0 = covers.ElementAtOrDefault(0);
            string? c1 = covers.ElementAtOrDefault(1) ?? c0;
            string? c2 = covers.ElementAtOrDefault(2) ?? c0;

            var mosaic = new Grid { Height = 264, Margin = new(0, 4, 0, 8) };
            var tileMain = CreateRecapArtworkBox(c0, 186, 20, borderHex: pal.Accent, borderThickness: 2);
            tileMain.HorizontalAlignment = HorizontalAlignment.Left;
            tileMain.VerticalAlignment = VerticalAlignment.Top;
            tileMain.Margin = new(0, 18, 0, 0);
            Canvas.SetZIndex(tileMain, 3);

            var tileSec = CreateRecapArtworkBox(c1, 134, 18, borderHex: pal.AccentAlt, borderThickness: 2);
            tileSec.HorizontalAlignment = HorizontalAlignment.Right;
            tileSec.VerticalAlignment = VerticalAlignment.Top;
            Canvas.SetZIndex(tileSec, 2);

            var tileTer = CreateRecapArtworkBox(c2, 122, 18, borderHex: pal.Border, borderThickness: 2);
            tileTer.HorizontalAlignment = HorizontalAlignment.Right;
            tileTer.VerticalAlignment = VerticalAlignment.Bottom;
            tileTer.Margin = new(0, 0, 14, 0);
            Canvas.SetZIndex(tileTer, 4);

            mosaic.Children.Add(tileSec);
            mosaic.Children.Add(tileMain);
            mosaic.Children.Add(tileTer);
            rootGrid.Children.Add(mosaic);

            var parts = RecapRules.ParsePeriodParts(summary.PeriodId);
            string introTitle = I18n.T(summary.Partial ? "recap.story.introTitleYearPartial" : "recap.story.introTitleYear", ("year", parts.Year));
            var head = SlideHead(introTitle, I18n.T("recap.story.introSub"), pal, large: true);
            head.Margin = new(0, 8, 0, 14);
            Grid.SetRow(head, 1);
            rootGrid.Children.Add(head);

            var strip = new Grid
            {
                Padding = new(0, 14, 0, 0),
                BorderBrush = Ui.Brush("#FFFFFF30"),
                BorderThickness = new(0, 1.5, 0, 0),
                ColumnSpacing = 8,
            };
            strip.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            strip.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
            strip.Children.Add(new TextBlock
            {
                Text = RecapRules.FormatDateRange(summary.From, summary.To, I18n.CurrentLocale),
                FontFamily = Ui.FontForSize(14.5),
                FontSize = 14.5,
                FontWeight = FontWeights.SemiBold,
                Foreground = Ui.Brush(pal.TextMuted),
                TextWrapping = TextWrapping.Wrap,
            });
            var daysText = new TextBlock
            {
                Text = I18n.Tp("recap.meta.activeDay", summary.Totals.ActiveDays),
                FontFamily = Ui.FontForSize(14.5),
                FontSize = 14.5,
                FontWeight = FontWeights.SemiBold,
                Foreground = Ui.Brush(pal.TextMuted),
                TextAlignment = TextAlignment.Right,
            };
            Grid.SetColumn(daysText, 1);
            strip.Children.Add(daysText);
            Grid.SetRow(strip, 2);
            rootGrid.Children.Add(strip);

            return rootGrid;
        }

        private FrameworkElement BuildMinutesSlide(StoryTonePalette pal, bool animate)
        {
            var container = SlideContainer();
            var (hours, mins) = RecapRules.FormatHoursMinutes(summary.Totals.ListenedMs);
            string sub = hours > 0
                ? I18n.T("recap.story.minutesSubHours",
                    ("hours", I18n.Tp("recap.meta.hourFull", hours, ("count", RecapRules.FormatNumber(hours, I18n.CurrentLocale)))),
                    ("minutes", I18n.Tp("recap.meta.minuteFull", mins, ("count", RecapRules.FormatNumber(mins, I18n.CurrentLocale)))))
                : I18n.T("recap.story.minutesSubShort",
                    ("minutes", I18n.Tp("recap.meta.minuteFull", mins, ("count", RecapRules.FormatNumber(mins, I18n.CurrentLocale)))));

            container.Children.Add(SlideHead(I18n.T("recap.story.minutesTitle"), sub, pal));

            int totalMinutes = RecapRules.MinutesFromMs(summary.Totals.ListenedMs);
            var heroNumber = new TextBlock
            {
                Text = RecapRules.FormatNumber(totalMinutes, I18n.CurrentLocale),
                FontFamily = Ui.FontForSize(78),
                FontSize = 78,
                FontWeight = FontWeights.Black,
                CharacterSpacing = -45,
                LineHeight = 76,
                Foreground = Ui.Brush("#FFFFFF"),
            };
            var heroCard = new Border
            {
                Padding = new(22, 26, 22, 26),
                CornerRadius = new(24),
                Background = Ui.Brush(pal.Surface),
                BorderBrush = Ui.Brush(pal.Border),
                BorderThickness = new(2),
                VerticalAlignment = VerticalAlignment.Center,
                Child = new StackPanel
                {
                    Spacing = 6,
                    Children =
                    {
                        heroNumber,
                        new TextBlock
                        {
                            Text = I18n.T("recap.sections.minutesListened"),
                            FontFamily = Ui.FontForSize(21),
                            FontSize = 21,
                            FontWeight = FontWeights.ExtraBold,
                            Foreground = Ui.Brush(pal.Accent),
                        },
                    },
                },
            };
            Grid.SetRow(heroCard, 1);
            container.Children.Add(heroCard);

            if (animate && MotionUi.RichMotion && totalMinutes > 1)
                AnimateCounter(heroNumber, totalMinutes, 760, n => RecapRules.FormatNumber(n, I18n.CurrentLocale));

            var strip = new Grid { ColumnSpacing = 8 };
            strip.ColumnDefinitions.Add(new() { Width = new(1.32, GridUnitType.Star) });
            strip.ColumnDefinitions.Add(new() { Width = new(1.0, GridUnitType.Star) });
            strip.ColumnDefinitions.Add(new() { Width = new(0.9, GridUnitType.Star) });

            void AddCell(int col, long value, string label)
            {
                var cell = new Border
                {
                    Padding = new(10, 12, 10, 12),
                    CornerRadius = new(16),
                    Background = Ui.Brush(pal.Surface),
                    BorderBrush = Ui.Brush(pal.Border),
                    BorderThickness = new(1.5),
                    Child = new StackPanel
                    {
                        Spacing = 4,
                        Children =
                        {
                            new TextBlock
                            {
                                Text = RecapRules.FormatNumber(value, I18n.CurrentLocale),
                                FontFamily = Ui.FontForSize(23),
                                FontSize = 23,
                                FontWeight = FontWeights.ExtraBold,
                                Foreground = Ui.Brush("#FFFFFF"),
                            },
                            new TextBlock
                            {
                                Text = label,
                                FontFamily = Ui.FontForSize(13.5),
                                FontSize = 13.5,
                                FontWeight = FontWeights.SemiBold,
                                Foreground = Ui.Brush(pal.TextMuted),
                                TextTrimming = TextTrimming.CharacterEllipsis,
                            },
                        },
                    },
                };
                Grid.SetColumn(cell, col);
                strip.Children.Add(cell);
            }

            AddCell(0, summary.Totals.Plays, I18n.T("recap.sections.plays"));
            AddCell(1, summary.Totals.DistinctTracks, I18n.T("recap.sections.tracksShort"));
            AddCell(2, summary.Totals.DistinctArtists, I18n.T("recap.sections.artistsShort"));
            Grid.SetRow(strip, 2);
            container.Children.Add(strip);

            return container;
        }

        private FrameworkElement BuildTopTrackSlide(StoryTonePalette pal, int ownGen)
        {
            var track = summary.Top.Tracks.FirstOrDefault();
            if (track == null) return SlideContainer();

            var container = SlideContainer();
            string sub = track.Plays > 0
                ? I18n.T("recap.story.topTrackSubPlays",
                    ("plays", I18n.Tp("recap.meta.playFull", track.Plays, ("count", RecapRules.FormatNumber(track.Plays, I18n.CurrentLocale)))),
                    ("period", periodLower))
                : I18n.T("recap.story.topTrackSubMinutes",
                    ("minutes", I18n.Tp("recap.meta.minuteFull", RecapRules.MinutesFromMs(track.ListenedMs), ("count", RecapRules.FormatMinutes(track.ListenedMs, I18n.CurrentLocale)))),
                    ("period", periodLower));
            container.Children.Add(SlideHead(I18n.T("recap.story.topTrackTitle"), sub, pal));

            var artHost = new Grid();
            var cover = CreateRecapArtworkBox(track.Artwork, 244, 24, borderHex: pal.Accent, borderThickness: 2.5);
            artHost.Children.Add(cover);
            cover.HorizontalAlignment = HorizontalAlignment.Center;
            cover.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetRow(artHost, 1);
            container.Children.Add(artHost);

            if (cover.Child is Grid innerArtGrid && model.Settings.MotionArt && MotionUi.RichMotion && !checkMode)
            {
                var entry = model.PlaybackEntryForRecapTrack(track);
                if (entry != null) _ = AttachMotionArtAsync(innerArtGrid, entry, ownGen);
            }

            bool hasAmbient = !string.IsNullOrEmpty(track.Artwork);
            var metaCard = new Border
            {
                Padding = new(18, 16, 18, 16),
                CornerRadius = new(20),
                Background = Ui.Brush(hasAmbient ? "#0A0E16BD" : pal.SurfaceRaised),
                BorderBrush = Ui.Brush(hasAmbient ? "#FFFFFF3D" : pal.Border),
                BorderThickness = new(1.5),
                Child = new StackPanel
                {
                    Spacing = 5,
                    Children =
                    {
                        new TextBlock
                        {
                            Text = track.Title,
                            FontFamily = Ui.FontForSize(24),
                            FontSize = 24,
                            FontWeight = FontWeights.ExtraBold,
                            LineHeight = 27,
                            Foreground = Ui.Brush("#FFFFFF"),
                            TextWrapping = TextWrapping.Wrap,
                            MaxLines = 2,
                            TextTrimming = TextTrimming.CharacterEllipsis,
                        },
                        new TextBlock
                        {
                            Text = track.Artist,
                            FontFamily = Ui.FontForSize(16.5),
                            FontSize = 16.5,
                            FontWeight = FontWeights.Bold,
                            Foreground = Ui.Brush(pal.Accent),
                            TextTrimming = TextTrimming.CharacterEllipsis,
                        },
                        new Grid
                        {
                            Margin = new(0, 6, 0, 0),
                            Padding = new(0, 10, 0, 0),
                            BorderBrush = Ui.Brush("#FFFFFF30"),
                            BorderThickness = new(0, 1, 0, 0),
                            ColumnDefinitions =
                            {
                                new() { Width = new(1, GridUnitType.Star) },
                                new() { Width = GridLength.Auto },
                            },
                            Children =
                            {
                                new TextBlock
                                {
                                    Text = !string.IsNullOrEmpty(track.Album)
                                        ? I18n.T("recap.meta.albumPrefix", ("album", track.Album))
                                        : I18n.T("recap.meta.singleLabel"),
                                    FontFamily = Ui.FontForSize(14),
                                    FontSize = 14,
                                    FontWeight = FontWeights.SemiBold,
                                    Foreground = Ui.Brush(pal.TextMuted),
                                    TextTrimming = TextTrimming.CharacterEllipsis,
                                    VerticalAlignment = VerticalAlignment.Center,
                                },
                            },
                        },
                    },
                },
            };
            if (metaCard.Child is StackPanel metaStack && metaStack.Children[2] is Grid statGrid)
            {
                var minsText = new TextBlock
                {
                    Text = I18n.T("recap.meta.minuteShort", ("count", RecapRules.FormatMinutes(track.ListenedMs, I18n.CurrentLocale))),
                    FontFamily = Ui.FontForSize(16),
                    FontSize = 16,
                    FontWeight = FontWeights.Bold,
                    Foreground = Ui.Brush("#FFFFFF"),
                    VerticalAlignment = VerticalAlignment.Center,
                };
                Grid.SetColumn(minsText, 1);
                statGrid.Children.Add(minsText);
            }
            Grid.SetRow(metaCard, 2);
            container.Children.Add(metaCard);
            return container;
        }

        private FrameworkElement BuildTopTracksSlide(StoryTonePalette pal)
        {
            var container = SlideContainer(topAligned: true);
            container.RowSpacing = 12;
            container.Children.Add(SlideHead(
                I18n.T("recap.story.topTracksTitle", ("count", summary.Top.Tracks.Length)),
                I18n.T("recap.story.topTracksSub", ("period", periodLower)),
                pal));

            var body = new StackPanel { Spacing = 8 };
            var lead = summary.Top.Tracks.FirstOrDefault();
            if (lead != null)
            {
                body.Children.Add(BuildHeroRankCard(
                    rank: 1,
                    title: lead.Title,
                    subtitle: lead.Artist,
                    metric: $"{I18n.T("recap.meta.minuteShort", ("count", RecapRules.FormatMinutes(lead.ListenedMs, I18n.CurrentLocale)))} · {I18n.T("recap.meta.playShort", ("count", RecapRules.FormatNumber(lead.Plays, I18n.CurrentLocale)))}",
                    artwork: CreateRecapArtworkBox(lead.Artwork, 84, 14, borderHex: pal.Accent, borderThickness: 2),
                    pal: pal,
                    cardBg: "#080C16C7",
                    cardBorder: pal.Accent));
            }

            int rank = 2;
            foreach (var track in summary.Top.Tracks.Skip(1).Take(4))
            {
                body.Children.Add(BuildRankedRow(
                    rank: rank++,
                    title: track.Title,
                    subtitle: track.Artist,
                    primaryStat: I18n.T("recap.meta.minuteShort", ("count", RecapRules.FormatMinutes(track.ListenedMs, I18n.CurrentLocale))),
                    secondaryStat: I18n.T("recap.meta.playShort", ("count", RecapRules.FormatNumber(track.Plays, I18n.CurrentLocale))),
                    artwork: CreateRecapArtworkBox(track.Artwork, 44, 8, borderHex: "#FFFFFF3D", borderThickness: 1.5),
                    pal: pal,
                    bgHex: "#080C16C2",
                    borderHex: "#FFFFFF3D"));
            }

            Grid.SetRow(body, 1);
            container.Children.Add(body);
            return container;
        }

        private FrameworkElement BuildTopArtistsSlide(StoryTonePalette pal)
        {
            var container = SlideContainer(topAligned: true);
            container.RowSpacing = 12;
            container.Children.Add(SlideHead(
                I18n.T("recap.story.topArtistsTitleYear"),
                I18n.T("recap.story.topArtistsSub",
                    ("total", RecapRules.FormatNumber(summary.Totals.DistinctArtists, I18n.CurrentLocale)),
                    ("count", summary.Top.Artists.Length)),
                pal));

            var body = new StackPanel { Spacing = 8 };
            var lead = summary.Top.Artists.FirstOrDefault();
            if (lead != null)
            {
                body.Children.Add(BuildHeroRankCard(
                    rank: 1,
                    title: lead.Name,
                    subtitle: null,
                    metric: $"{I18n.T("recap.meta.minuteShort", ("count", RecapRules.FormatMinutes(lead.ListenedMs, I18n.CurrentLocale)))} · {I18n.T("recap.meta.playShort", ("count", RecapRules.FormatNumber(lead.Plays, I18n.CurrentLocale)))}",
                    artwork: CreateRecapArtworkBox(lead.Artwork, 88, 44, borderHex: pal.Accent, borderThickness: 3, fallbackInitial: lead.Name),
                    pal: pal,
                    cardBg: pal.SurfaceRaised,
                    cardBorder: pal.Accent));
            }

            int rank = 2;
            foreach (var artist in summary.Top.Artists.Skip(1).Take(4))
            {
                body.Children.Add(BuildRankedRow(
                    rank: rank++,
                    title: artist.Name,
                    subtitle: I18n.T("recap.meta.playShort", ("count", RecapRules.FormatNumber(artist.Plays, I18n.CurrentLocale))),
                    primaryStat: I18n.T("recap.meta.minuteShort", ("count", RecapRules.FormatMinutes(artist.ListenedMs, I18n.CurrentLocale))),
                    secondaryStat: null,
                    artwork: CreateRecapArtworkBox(artist.Artwork, 44, 22, borderHex: pal.Border, borderThickness: 1.5, fallbackInitial: artist.Name),
                    pal: pal,
                    bgHex: pal.Surface,
                    borderHex: pal.Border));
            }

            Grid.SetRow(body, 1);
            container.Children.Add(body);
            return container;
        }

        private FrameworkElement BuildTopAlbumsSlide(StoryTonePalette pal)
        {
            var container = SlideContainer(topAligned: true);
            container.RowSpacing = 12;
            container.Children.Add(SlideHead(I18n.T("recap.story.topAlbumsTitle"), I18n.T("recap.story.topAlbumsSub"), pal));

            var body = new StackPanel { Spacing = 8 };
            var lead = summary.Top.Albums.FirstOrDefault();
            if (lead != null)
            {
                var sleeveWrap = new Grid { Width = 104, Height = 84 };
                var disc = new Ellipse
                {
                    Width = 78, Height = 78,
                    HorizontalAlignment = HorizontalAlignment.Right,
                    VerticalAlignment = VerticalAlignment.Center,
                    Fill = Ui.Brush("#120910"),
                    Stroke = Ui.Brush(pal.Border),
                    StrokeThickness = 1.5,
                };
                var labelDot = new Ellipse
                {
                    Width = 22, Height = 22,
                    HorizontalAlignment = HorizontalAlignment.Right,
                    VerticalAlignment = VerticalAlignment.Center,
                    Margin = new(0, 0, 28, 0),
                    Fill = Ui.Brush(pal.Accent),
                };
                var sleeve = CreateRecapArtworkBox(lead.Artwork, 84, 12, borderHex: pal.Accent, borderThickness: 2);
                sleeve.HorizontalAlignment = HorizontalAlignment.Left;
                sleeveWrap.Children.Add(disc);
                sleeveWrap.Children.Add(labelDot);
                sleeveWrap.Children.Add(sleeve);

                body.Children.Add(BuildHeroRankCard(
                    rank: 1,
                    title: lead.Name,
                    subtitle: lead.Subtitle,
                    metric: $"{I18n.T("recap.meta.minuteShort", ("count", RecapRules.FormatMinutes(lead.ListenedMs, I18n.CurrentLocale)))} · {I18n.T("recap.meta.playShort", ("count", RecapRules.FormatNumber(lead.Plays, I18n.CurrentLocale)))}",
                    artwork: sleeveWrap,
                    pal: pal,
                    cardBg: pal.SurfaceRaised,
                    cardBorder: pal.Accent));
            }

            int rank = 2;
            foreach (var album in summary.Top.Albums.Skip(1).Take(4))
            {
                body.Children.Add(BuildRankedRow(
                    rank: rank++,
                    title: album.Name,
                    subtitle: album.Subtitle,
                    primaryStat: I18n.T("recap.meta.minuteShort", ("count", RecapRules.FormatMinutes(album.ListenedMs, I18n.CurrentLocale))),
                    secondaryStat: I18n.T("recap.meta.playShort", ("count", RecapRules.FormatNumber(album.Plays, I18n.CurrentLocale))),
                    artwork: CreateRecapArtworkBox(album.Artwork, 44, 8, borderHex: pal.Border, borderThickness: 1.5),
                    pal: pal,
                    bgHex: pal.Surface,
                    borderHex: pal.Border));
            }

            Grid.SetRow(body, 1);
            container.Children.Add(body);
            return container;
        }

        // -----------------------------------------------------------------------------------------
        // Spotlight Choreography (topArtist & topAlbum)
        // -----------------------------------------------------------------------------------------
        private FrameworkElement BuildSpotlightSlide(StoryTonePalette pal, string variant, int ownGen, bool animate, bool forceSettled)
        {
            var items = variant == "artist" ? summary.Top.Artists.Take(5).ToArray() : summary.Top.Albums.Take(5).ToArray();
            var lead = items.FirstOrDefault();
            if (lead == null) return SlideContainer();

            string title = I18n.T(variant == "artist" ? "recap.story.topArtistTitle" : "recap.story.topAlbumTitle");
            string metaText = variant == "artist"
                ? $"{I18n.T("recap.meta.minuteShort", ("count", RecapRules.FormatMinutes(lead.ListenedMs, I18n.CurrentLocale)))} · {I18n.T("recap.meta.playShort", ("count", RecapRules.FormatNumber(lead.Plays, I18n.CurrentLocale)))}"
                : (!string.IsNullOrEmpty(lead.Subtitle) ? $"{lead.Subtitle} · " : "")
                  + $"{I18n.T("recap.meta.minuteShort", ("count", RecapRules.FormatMinutes(lead.ListenedMs, I18n.CurrentLocale)))} · {I18n.T("recap.meta.playShort", ("count", RecapRules.FormatNumber(lead.Plays, I18n.CurrentLocale)))}";

            var root = new Grid { Padding = new(22, 8, 22, 22) };
            bool reduced = !MotionUi.RichMotion || (!animate && forceSettled);

            // Intro head (fades out during choreography).
            var introHead = new TextBlock
            {
                Text = title,
                FontFamily = Ui.FontForSize(28),
                FontSize = 28,
                FontWeight = FontWeights.ExtraBold,
                CharacterSpacing = -30,
                Foreground = Ui.Brush("#FFFFFF"),
                HorizontalAlignment = HorizontalAlignment.Left,
                VerticalAlignment = VerticalAlignment.Top,
                Opacity = reduced ? 0 : 1,
            };
            root.Children.Add(introHead);

            // Satellite stage (#2-#5 + artist circular lead cluster).
            var satStage = new Grid { IsHitTestVisible = false };
            var satSpecs = variant == "artist"
                ? new[]
                {
                    (Size: 88.0, H: HorizontalAlignment.Left, V: VerticalAlignment.Top, Margin: new Thickness(0, 140, 0, 0), Scatter: new Vector3(-58, -40, 0)),
                    (Size: 102.0, H: HorizontalAlignment.Right, V: VerticalAlignment.Top, Margin: new Thickness(0, 165, 0, 0), Scatter: new Vector3(58, -36, 0)),
                    (Size: 94.0, H: HorizontalAlignment.Left, V: VerticalAlignment.Bottom, Margin: new Thickness(18, 0, 0, 72), Scatter: new Vector3(-54, 52, 0)),
                    (Size: 90.0, H: HorizontalAlignment.Right, V: VerticalAlignment.Bottom, Margin: new Thickness(0, 0, 8, 18), Scatter: new Vector3(54, 52, 0)),
                }
                : new[]
                {
                    (Size: 84.0, H: HorizontalAlignment.Left, V: VerticalAlignment.Top, Margin: new Thickness(6, 56, 0, 0), Scatter: new Vector3(-58, -40, 0)),
                    (Size: 84.0, H: HorizontalAlignment.Right, V: VerticalAlignment.Top, Margin: new Thickness(0, 56, 6, 0), Scatter: new Vector3(58, -36, 0)),
                    (Size: 84.0, H: HorizontalAlignment.Left, V: VerticalAlignment.Bottom, Margin: new Thickness(6, 0, 0, 52), Scatter: new Vector3(-54, 52, 0)),
                    (Size: 84.0, H: HorizontalAlignment.Right, V: VerticalAlignment.Bottom, Margin: new Thickness(0, 0, 6, 52), Scatter: new Vector3(54, 52, 0)),
                };

            var satellites = new List<(FrameworkElement Element, Vector3 Scatter)>();
            if (!reduced)
            {
                for (int i = 1; i < items.Length && i - 1 < satSpecs.Length; i++)
                {
                    var spec = satSpecs[i - 1];
                    var sat = CreateRecapArtworkBox(
                        items[i].Artwork,
                        spec.Size,
                        variant == "artist" ? spec.Size / 2 : 14,
                        borderHex: pal.Border,
                        borderThickness: 1.5,
                        fallbackInitial: variant == "artist" ? items[i].Name : null);
                    sat.HorizontalAlignment = spec.H;
                    sat.VerticalAlignment = spec.V;
                    sat.Margin = spec.Margin;
                    ElementCompositionPreview.SetIsTranslationEnabled(sat, true);
                    satStage.Children.Add(sat);
                    satellites.Add((sat, spec.Scatter));
                }
            }

            FrameworkElement? artistCluster = null;
            if (!reduced && variant == "artist")
            {
                artistCluster = CreateRecapArtworkBox(lead.Artwork, 128, 64, borderHex: pal.Accent, borderThickness: 2.5, fallbackInitial: lead.Name);
                artistCluster.HorizontalAlignment = HorizontalAlignment.Center;
                artistCluster.VerticalAlignment = VerticalAlignment.Top;
                artistCluster.Margin = new(0, 72, 0, 0);
                ElementCompositionPreview.SetIsTranslationEnabled(artistCluster, true);
                satStage.Children.Add(artistCluster);
            }
            root.Children.Add(satStage);

            // Final hero stage: rounded-square frame in upper-middle third + bottom copy.
            var heroGrid = new Grid();
            heroGrid.RowDefinitions.Add(new() { Height = new(1, GridUnitType.Star) });
            heroGrid.RowDefinitions.Add(new() { Height = GridLength.Auto });

            double frameSize = variant == "artist" ? 248 : 252;
            double frameRadius = variant == "artist" ? 28 : 18;
            var frame = CreateRecapArtworkBox(
                lead.Artwork,
                frameSize,
                frameRadius,
                borderHex: "#FFFFFF3D",
                borderThickness: variant == "artist" ? 1.5 : 2,
                fallbackInitial: variant == "artist" ? lead.Name : null,
                requestSize: variant == "artist" ? 1024 : 512);
            frame.HorizontalAlignment = HorizontalAlignment.Center;
            frame.VerticalAlignment = VerticalAlignment.Center;
            frame.Margin = new(0, 0, 0, variant == "artist" ? 24 : 0);
            ElementCompositionPreview.SetIsTranslationEnabled(frame, true);
            heroGrid.Children.Add(frame);

            var finalCopy = new StackPanel
            {
                Spacing = 6,
                Children =
                {
                    new TextBlock
                    {
                        Text = title,
                        FontFamily = Ui.FontForSize(16),
                        FontSize = 16,
                        FontWeight = FontWeights.SemiBold,
                        Foreground = Ui.Brush(variant == "album" ? pal.TextMuted : pal.Accent),
                    },
                    new TextBlock
                    {
                        Text = lead.Name,
                        FontFamily = Ui.FontForSize(36),
                        FontSize = variant == "artist" ? 40 : 34,
                        FontWeight = FontWeights.ExtraBold,
                        CharacterSpacing = -30,
                        LineHeight = variant == "artist" ? 42 : 37,
                        Foreground = Ui.Brush("#FFFFFF"),
                        TextWrapping = TextWrapping.Wrap,
                        MaxLines = 2,
                        TextTrimming = TextTrimming.CharacterEllipsis,
                    },
                    new TextBlock
                    {
                        Text = metaText,
                        FontFamily = Ui.FontForSize(15),
                        FontSize = 15,
                        FontWeight = FontWeights.SemiBold,
                        Foreground = Ui.Brush(variant == "album" ? pal.Accent : pal.TextMuted),
                    },
                },
            };
            ElementCompositionPreview.SetIsTranslationEnabled(finalCopy, true);
            Grid.SetRow(finalCopy, 1);
            heroGrid.Children.Add(finalCopy);
            root.Children.Add(heroGrid);

            void ApplySettled()
            {
                if (disposed || ownGen != slideGeneration) return;
                if (!string.IsNullOrEmpty(lead.Artwork))
                    _ = SetupAmbientBackgroundAsync(lead.Artwork, ownGen, immediate: reduced, scrimDark: true);

                if (variant == "album" && frame.Child is Grid innerAlbumGrid && model.Settings.MotionArt && MotionUi.RichMotion && !checkMode)
                {
                    var entry = model.PlaybackEntryForRecapGroup(lead, summary);
                    if (entry != null) _ = AttachMotionArtAsync(innerAlbumGrid, entry, ownGen);
                }
            }

            if (reduced)
            {
                ApplySettled();
                return root;
            }

            // Initial pre-choreography visual states.
            var frameVisual = ElementCompositionPreview.GetElementVisual(frame);
            var copyVisual = ElementCompositionPreview.GetElementVisual(finalCopy);
            var introVisual = ElementCompositionPreview.GetElementVisual(introHead);
            frameVisual.CenterPoint = new Vector3((float)(frameSize / 2), (float)(frameSize / 2), 0);
            frameVisual.Scale = new Vector3(variant == "artist" ? 0.72f : 0.46f, variant == "artist" ? 0.72f : 0.46f, 1f);
            frameVisual.Opacity = variant == "artist" ? 0f : 1f;
            frameVisual.Properties.InsertVector3("Translation", new Vector3(0, variant == "artist" ? -20f : -12f, 0));
            copyVisual.Opacity = 0f;
            copyVisual.Properties.InsertVector3("Translation", new Vector3(0, 16f, 0));

            void CommitSpotlightVisible()
            {
                if (disposed || ownGen != slideGeneration) return;
                frameVisual.StopAnimation("Opacity");
                frameVisual.StopAnimation("Scale");
                frameVisual.StopAnimation("Translation");
                frameVisual.Opacity = 1f;
                frameVisual.Scale = Vector3.One;
                frameVisual.Properties.InsertVector3("Translation", Vector3.Zero);

                copyVisual.StopAnimation("Opacity");
                copyVisual.StopAnimation("Translation");
                copyVisual.Opacity = 1f;
                copyVisual.Properties.InsertVector3("Translation", Vector3.Zero);
            }

            bool spotlightSettledStarted = false;
            CompositionScopedBatch? spotlightBatch = null;
            global::Windows.Foundation.TypedEventHandler<object, CompositionBatchCompletedEventArgs>? spotlightBatchCompleted = null;
            var spotlightSafetyTimer = window.DispatcherQueue.CreateTimer();
            spotlightSafetyTimer.Interval = TimeSpan.FromMilliseconds(1350);
            spotlightSafetyTimer.IsRepeating = false;
            spotlightSafetyTimer.Tick += (_, _) =>
            {
                CommitSpotlightVisible();
                if (!spotlightSettledStarted)
                {
                    spotlightSettledStarted = true;
                    ApplySettled();
                }
            };
            spotlightSafetyTimer.Start();

            RoutedEventHandler? onLoaded = null;
            onLoaded = (_, _) =>
            {
                root.Loaded -= onLoaded;
                if (disposed || ownGen != slideGeneration) return;

                var compositor = frameVisual.Compositor;
                using var easeOut = MotionTokens.EaseStandard(compositor);
                using var easeExit = MotionTokens.EaseExit(compositor);

                // Scatter satellites outward at 200ms.
                foreach (var (sat, scatter) in satellites)
                {
                    var sv = ElementCompositionPreview.GetElementVisual(sat);
                    sv.CenterPoint = new Vector3((float)(sat.Width / 2), (float)(sat.Height / 2), 0);
                    var moveAnim = compositor.CreateVector3KeyFrameAnimation();
                    moveAnim.InsertKeyFrame(0f, Vector3.Zero);
                    moveAnim.InsertKeyFrame(1f, scatter, easeOut);
                    moveAnim.DelayTime = TimeSpan.FromMilliseconds(200);
                    moveAnim.Duration = TimeSpan.FromMilliseconds(420);
                    sv.StartAnimation("Translation", moveAnim);

                    var scaleAnim = compositor.CreateVector3KeyFrameAnimation();
                    scaleAnim.InsertKeyFrame(0f, Vector3.One);
                    scaleAnim.InsertKeyFrame(1f, new Vector3(0.76f, 0.76f, 1f), easeOut);
                    scaleAnim.DelayTime = TimeSpan.FromMilliseconds(200);
                    scaleAnim.Duration = TimeSpan.FromMilliseconds(420);
                    sv.StartAnimation("Scale", scaleAnim);

                    var fadeAnim = compositor.CreateScalarKeyFrameAnimation();
                    fadeAnim.InsertKeyFrame(0f, 1f);
                    fadeAnim.InsertKeyFrame(0.55f, 0.2f, easeOut);
                    fadeAnim.InsertKeyFrame(1f, 0f, easeExit);
                    fadeAnim.DelayTime = TimeSpan.FromMilliseconds(200);
                    fadeAnim.Duration = TimeSpan.FromMilliseconds(560);
                    sv.StartAnimation("Opacity", fadeAnim);
                }

                // Fade out top intro head.
                var introFade = compositor.CreateScalarKeyFrameAnimation();
                introFade.InsertKeyFrame(0f, 1f);
                introFade.InsertKeyFrame(1f, 0f, easeExit);
                introFade.DelayTime = TimeSpan.FromMilliseconds(220);
                introFade.Duration = TimeSpan.FromMilliseconds(260);
                introVisual.StartAnimation("Opacity", introFade);

                if (artistCluster != null)
                {
                    var cv = ElementCompositionPreview.GetElementVisual(artistCluster);
                    cv.CenterPoint = new Vector3(64f, 64f, 0);
                    var cScale = compositor.CreateVector3KeyFrameAnimation();
                    cScale.InsertKeyFrame(0f, Vector3.One);
                    cScale.InsertKeyFrame(1f, new Vector3(1.85f, 1.85f, 1f), easeOut);
                    cScale.DelayTime = TimeSpan.FromMilliseconds(260);
                    cScale.Duration = TimeSpan.FromMilliseconds(420);
                    cv.StartAnimation("Scale", cScale);

                    var cMove = compositor.CreateVector3KeyFrameAnimation();
                    cMove.InsertKeyFrame(0f, Vector3.Zero);
                    cMove.InsertKeyFrame(1f, new Vector3(0, 56f, 0), easeOut);
                    cMove.DelayTime = TimeSpan.FromMilliseconds(260);
                    cMove.Duration = TimeSpan.FromMilliseconds(420);
                    cv.StartAnimation("Translation", cMove);

                    var cFade = compositor.CreateScalarKeyFrameAnimation();
                    cFade.InsertKeyFrame(0f, 1f);
                    cFade.InsertKeyFrame(1f, 0f, easeExit);
                    cFade.DelayTime = TimeSpan.FromMilliseconds(480);
                    cFade.Duration = TimeSpan.FromMilliseconds(220);
                    cv.StartAnimation("Opacity", cFade);
                }

                // Scale & settle lead frame.
                var fScale = compositor.CreateVector3KeyFrameAnimation();
                fScale.InsertKeyFrame(0f, frameVisual.Scale);
                fScale.InsertKeyFrame(1f, Vector3.One, easeOut);
                fScale.DelayTime = TimeSpan.FromMilliseconds(variant == "artist" ? 360 : 260);
                fScale.Duration = TimeSpan.FromMilliseconds(variant == "artist" ? 500 : 620);
                frameVisual.StartAnimation("Scale", fScale);

                var fMove = compositor.CreateVector3KeyFrameAnimation();
                fMove.InsertKeyFrame(0f, new Vector3(0, variant == "artist" ? -20f : -12f, 0));
                fMove.InsertKeyFrame(1f, Vector3.Zero, easeOut);
                fMove.DelayTime = TimeSpan.FromMilliseconds(variant == "artist" ? 360 : 260);
                fMove.Duration = TimeSpan.FromMilliseconds(variant == "artist" ? 500 : 620);
                frameVisual.StartAnimation("Translation", fMove);

                if (variant == "artist")
                {
                    var fOp = compositor.CreateScalarKeyFrameAnimation();
                    fOp.InsertKeyFrame(0f, 0.25f);
                    fOp.InsertKeyFrame(1f, 1f, easeOut);
                    fOp.DelayTime = TimeSpan.FromMilliseconds(360);
                    fOp.Duration = TimeSpan.FromMilliseconds(420);
                    frameVisual.StartAnimation("Opacity", fOp);
                }

                // Final copy entrance.
                var copyOp = compositor.CreateScalarKeyFrameAnimation();
                copyOp.InsertKeyFrame(0f, 0f);
                copyOp.InsertKeyFrame(1f, 1f, easeOut);
                copyOp.DelayTime = TimeSpan.FromMilliseconds(740);
                copyOp.Duration = TimeSpan.FromMilliseconds(340);

                var copyMove = compositor.CreateVector3KeyFrameAnimation();
                copyMove.InsertKeyFrame(0f, new Vector3(0, 16f, 0));
                copyMove.InsertKeyFrame(1f, Vector3.Zero, easeOut);
                copyMove.DelayTime = TimeSpan.FromMilliseconds(740);
                copyMove.Duration = TimeSpan.FromMilliseconds(340);

                spotlightBatch = compositor.CreateScopedBatch(CompositionBatchTypes.Animation);
                spotlightBatchCompleted = (_, _) => CommitSpotlightVisible();
                spotlightBatch.Completed += spotlightBatchCompleted;
                copyVisual.StartAnimation("Opacity", copyOp);
                copyVisual.StartAnimation("Translation", copyMove);
                spotlightBatch.End();

                spotlightTimer?.Stop();
                spotlightTimer = window.DispatcherQueue.CreateTimer();
                spotlightTimer.Interval = TimeSpan.FromMilliseconds(1080);
                spotlightTimer.IsRepeating = false;
                spotlightTimer.Tick += (_, _) =>
                {
                    if (!spotlightSettledStarted)
                    {
                        spotlightSettledStarted = true;
                        ApplySettled();
                    }
                };
                spotlightTimer.Start();
            };
            if (root.IsLoaded)
            {
                onLoaded(root, new RoutedEventArgs());
            }
            else
            {
                root.Loaded += onLoaded;
            }
            Ui.OnRelease(root, () =>
            {
                root.Loaded -= onLoaded;
                spotlightSafetyTimer.Stop();
                if (spotlightBatch != null)
                {
                    if (spotlightBatchCompleted != null) spotlightBatch.Completed -= spotlightBatchCompleted;
                    spotlightBatchCompleted = null;
                    spotlightBatch.Dispose();
                    spotlightBatch = null;
                }
            });

            return root;
        }

        private async Task AttachMotionArtAsync(Grid hostGrid, PlaybackEntry entry, int ownGen)
        {
            try
            {
                var result = await model.Api.SendAsync<MotionArtResult>("api/motion/resolve", HttpMethod.Post, new { entry });
                if (disposed || ownGen != slideGeneration || result.Status != "ready" || string.IsNullOrEmpty(result.Url)) return;
                if (!Uri.TryCreate(model.Api.Http.BaseAddress, result.Url, out var uri)) return;

                var video = new LoopingVideo(window.DispatcherQueue) { VerticalAnchor = 0.5, Fade = true, FadeMilliseconds = 240 };
                activeLoopingVideo = video;
                hostGrid.Children.Add(video.View);
                video.Failed += () =>
                {
                    if (ReferenceEquals(activeLoopingVideo, video)) ReleaseLoopingVideo();
                };
                video.Show(uri);
                if (!IsPaused && MotionUi.RichMotion) video.Play();
            }
            catch
            {
                // Motion art failure leaves static artwork intact.
            }
        }

        private FrameworkElement BuildTopGenresSlide(StoryTonePalette pal)
        {
            var container = SlideContainer();
            var genres = summary.Top.Genres.Take(5).ToArray();
            var top = genres.FirstOrDefault();
            long sumMs = summary.Top.Genres.Sum(g => g.ListenedMs);
            int pct = top != null && sumMs > 0 ? (int)Math.Round((double)top.ListenedMs / sumMs * 100) : 0;
            long maxMs = Math.Max(1, genres.Select(g => g.ListenedMs).DefaultIfEmpty(1).Max());

            container.Children.Add(SlideHead(
                I18n.T("recap.story.topGenresTitle", ("genre", top?.Name ?? "")),
                I18n.T("recap.story.topGenresSub", ("pct", pct)),
                pal));

            var rows = new Grid { RowSpacing = 12 };
            for (int i = 0; i < genres.Length; i++)
                rows.RowDefinitions.Add(new() { Height = new(1, GridUnitType.Star) });

            for (int i = 0; i < genres.Length; i++)
            {
                bool first = i == 0;
                var genre = genres[i];
                double ratio = Math.Max(0.04, (double)genre.ListenedMs / maxMs);

                var head = new Grid();
                head.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
                head.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
                head.Children.Add(new TextBlock
                {
                    Text = $"{i + 1}. {genre.Name}",
                    FontFamily = Ui.FontForSize(first ? 20 : 17),
                    FontSize = first ? 20 : 17,
                    FontWeight = FontWeights.ExtraBold,
                    Foreground = Ui.Brush(first ? pal.Accent : "#FFFFFF"),
                    TextTrimming = TextTrimming.CharacterEllipsis,
                });
                var mins = new TextBlock
                {
                    Text = I18n.T("recap.meta.minuteShort", ("count", RecapRules.FormatMinutes(genre.ListenedMs, I18n.CurrentLocale))),
                    FontFamily = Ui.FontForSize(15),
                    FontSize = 15,
                    FontWeight = FontWeights.Bold,
                    Foreground = Ui.Brush(pal.TextMuted),
                };
                Grid.SetColumn(mins, 1);
                head.Children.Add(mins);

                double trackHeight = first ? 16 : 11;
                double trackRadius = trackHeight / 2.0;
                double fillHeight = first ? 13 : 8;
                double fillRadius = fillHeight / 2.0;
                var fill = new Border
                {
                    Height = fillHeight,
                    CornerRadius = new(fillRadius),
                    Background = Ui.Brush(first ? pal.Accent : pal.AccentAlt),
                    HorizontalAlignment = HorizontalAlignment.Left,
                    VerticalAlignment = VerticalAlignment.Center,
                };
                var track = new Border
                {
                    Height = trackHeight,
                    CornerRadius = new(trackRadius),
                    Background = Ui.Brush(pal.BgBot),
                    BorderBrush = Ui.Brush(pal.Border),
                    BorderThickness = new(1.5),
                    Child = fill,
                };
                track.SizeChanged += (_, args) => fill.Width = Math.Max(fillHeight, Math.Max(0, args.NewSize.Width - 3) * ratio);

                var row = new StackPanel { Spacing = 7, VerticalAlignment = VerticalAlignment.Center, Children = { head, track } };
                Grid.SetRow(row, i);
                rows.Children.Add(row);
            }

            var card = new Border
            {
                Margin = new(0, 10, 0, 0),
                Padding = new(16),
                CornerRadius = new(22),
                Background = Ui.Brush(pal.Surface),
                BorderBrush = Ui.Brush(pal.Border),
                BorderThickness = new(1.5),
                Child = rows,
            };
            Grid.SetRow(card, 1);
            Grid.SetRowSpan(card, 2);
            container.Children.Add(card);
            return container;
        }

        private FrameworkElement BuildHourSlide(StoryTonePalette pal)
        {
            var container = SlideContainer();
            int favHour = summary.Habits.FavoriteHour ?? 0;
            int favMins = favHour >= 0 && favHour < summary.Habits.Hours.Length ? summary.Habits.Hours[favHour] : 0;
            int maxMins = Math.Max(1, summary.Habits.Hours.DefaultIfEmpty(1).Max());
            var windowInfo = RecapRules.PeakHourWindow(summary.Habits.Hours, favHour);

            string windowMinsText = I18n.Tp("recap.meta.minuteFull", windowInfo.Minutes, ("count", RecapRules.FormatNumber(windowInfo.Minutes, I18n.CurrentLocale)));
            container.Children.Add(SlideHead(
                I18n.T("recap.story.hourTitle"),
                I18n.T("recap.story.hourSub", ("start", windowInfo.Start), ("end", windowInfo.End), ("minutes", windowMinsText)),
                pal));

            string favMinsText = I18n.Tp("recap.meta.minuteFull", favMins, ("count", RecapRules.FormatNumber(favMins, I18n.CurrentLocale)));
            var heroBlock = new StackPanel
            {
                VerticalAlignment = VerticalAlignment.Center,
                Spacing = 4,
                Children =
                {
                    new TextBlock
                    {
                        Text = RecapRules.FormatHourLabel(favHour),
                        FontFamily = Ui.FontForSize(62),
                        FontSize = 62,
                        FontWeight = FontWeights.Black,
                        CharacterSpacing = -40,
                        LineHeight = 60,
                        Foreground = Ui.Brush("#FFFFFF"),
                    },
                    new TextBlock
                    {
                        Text = I18n.T("recap.story.hourUnit", ("minutes", favMinsText)),
                        FontFamily = Ui.FontForSize(20),
                        FontSize = 20,
                        FontWeight = FontWeights.ExtraBold,
                        Foreground = Ui.Brush(pal.Accent),
                    },
                },
            };
            Grid.SetRow(heroBlock, 1);
            container.Children.Add(heroBlock);

            // 24-hour bar chart.
            var barsGrid = new Grid { Height = 172, ColumnSpacing = 3 };
            for (int h = 0; h < 24; h++)
            {
                barsGrid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
                int mins = h < summary.Habits.Hours.Length ? summary.Habits.Hours[h] : 0;
                double pct = mins > 0 ? Math.Max(0.05, (double)mins / maxMins) : 0.025;
                var bar = new Border
                {
                    VerticalAlignment = VerticalAlignment.Bottom,
                    Height = Math.Max(5, 160 * pct),
                    CornerRadius = new(4, 4, 2, 2),
                    Background = Ui.Brush(h == favHour ? pal.Accent : pal.BarMuted),
                    Opacity = mins == 0 ? 0.35 : 1.0,
                };
                Grid.SetColumn(bar, h);
                barsGrid.Children.Add(bar);
            }

            var axis = new Grid
            {
                Padding = new(0, 8, 0, 0),
                BorderBrush = Ui.Brush("#FFFFFF30"),
                BorderThickness = new(0, 1.5, 0, 0),
            };
            int[] tickHours = [.. new[] { 0, 6, 12, 18, 23 }.Append(favHour).Distinct().OrderBy(h => h)];
            for (int i = 0; i < tickHours.Length; i++)
            {
                int tickHour = tickHours[i];
                axis.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
                var lbl = new TextBlock
                {
                    Text = $"{tickHour} h",
                    FontFamily = Ui.FontForSize(13.5),
                    FontSize = 13.5,
                    FontWeight = FontWeights.Bold,
                    Foreground = Ui.Brush(tickHour == favHour ? pal.Accent : pal.TextMuted),
                    HorizontalAlignment = i == 0 ? HorizontalAlignment.Left : i == tickHours.Length - 1 ? HorizontalAlignment.Right : HorizontalAlignment.Center,
                };
                Grid.SetColumn(lbl, i);
                axis.Children.Add(lbl);
            }

            var chartCard = new Border
            {
                Padding = new(14, 16, 14, 14),
                CornerRadius = new(22),
                Background = Ui.Brush(pal.Surface),
                BorderBrush = Ui.Brush(pal.Border),
                BorderThickness = new(1.5),
                Child = new StackPanel { Spacing = 10, Children = { barsGrid, axis } },
            };
            AutomationProperties.SetName(chartCard, I18n.T("recap.sections.hourChartAria",
                ("hour", RecapRules.FormatHourLabel(favHour)), ("minutes", favMinsText)));
            Grid.SetRow(chartCard, 2);
            container.Children.Add(chartCard);
            return container;
        }

        private FrameworkElement BuildWeekdaySlide(StoryTonePalette pal)
        {
            var container = SlideContainer();
            int favDay = summary.Habits.FavoriteWeekday ?? 0;
            int[] dayMins = summary.Habits.Weekdays.Select(RecapRules.MinutesFromMs).ToArray();
            int maxMins = Math.Max(1, dayMins.DefaultIfEmpty(1).Max());
            var second = summary.Habits.Weekdays
                .Select((ms, idx) => (Index: idx, Ms: ms))
                .OrderByDescending(x => x.Ms)
                .Skip(1)
                .FirstOrDefault();

            string favDayMinsText = I18n.Tp("recap.meta.minuteFull", favDay < dayMins.Length ? dayMins[favDay] : 0,
                ("count", RecapRules.FormatNumber(favDay < dayMins.Length ? dayMins[favDay] : 0, I18n.CurrentLocale)));

            string sub = second.Ms > 0
                ? I18n.T("recap.story.weekdaySub",
                    ("minutes", favDayMinsText),
                    ("weekday", I18n.T($"recap.weekdays.full{favDay}")),
                    ("second", I18n.T($"recap.weekdays.full{second.Index}")))
                : I18n.T("recap.story.weekdaySubSingle",
                    ("minutes", favDayMinsText),
                    ("weekday", I18n.T($"recap.weekdays.full{favDay}")));

            container.Children.Add(SlideHead(
                I18n.T("recap.story.weekdayTitle", ("weekday", I18n.T($"recap.weekdays.plural{favDay}"))),
                sub,
                pal));

            var barsGrid = new Grid { ColumnSpacing = 6, MinHeight = 250 };
            for (int d = 0; d < 7; d++)
            {
                barsGrid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
                int mins = d < dayMins.Length ? dayMins[d] : 0;
                bool peak = d == favDay;
                double pct = mins > 0 ? Math.Max(0.06, (double)mins / maxMins) : 0.03;

                var col = new Grid { RowSpacing = 7 };
                col.RowDefinitions.Add(new() { Height = GridLength.Auto });
                col.RowDefinitions.Add(new() { Height = new(1, GridUnitType.Star) });
                col.RowDefinitions.Add(new() { Height = GridLength.Auto });

                var valText = new TextBlock
                {
                    Text = RecapRules.FormatNumber(mins, I18n.CurrentLocale),
                    FontFamily = Ui.FontForSize(13.5),
                    FontSize = 13.5,
                    FontWeight = peak ? FontWeights.ExtraBold : FontWeights.Bold,
                    Foreground = Ui.Brush(peak ? pal.Accent : pal.TextMuted),
                    HorizontalAlignment = HorizontalAlignment.Center,
                };
                col.Children.Add(valText);

                var barHost = new Grid { VerticalAlignment = VerticalAlignment.Stretch };
                var bar = new Border
                {
                    VerticalAlignment = VerticalAlignment.Bottom,
                    Height = Math.Max(8, 220 * pct),
                    CornerRadius = new(10, 10, 4, 4),
                    Background = Ui.Brush(peak ? pal.Accent : pal.BarMuted),
                };
                barHost.SizeChanged += (_, args) => bar.Height = Math.Max(8, args.NewSize.Height * pct);
                barHost.Children.Add(bar);
                Grid.SetRow(barHost, 1);
                col.Children.Add(barHost);

                var labelText = new TextBlock
                {
                    Text = I18n.T($"recap.weekdays.short{d}"),
                    FontFamily = Ui.FontForSize(14),
                    FontSize = 14,
                    FontWeight = peak ? FontWeights.ExtraBold : FontWeights.Bold,
                    Foreground = Ui.Brush(peak ? "#FFFFFF" : pal.TextMuted),
                    HorizontalAlignment = HorizontalAlignment.Center,
                };
                Grid.SetRow(labelText, 2);
                col.Children.Add(labelText);

                Grid.SetColumn(col, d);
                barsGrid.Children.Add(col);
            }

            var card = new Border
            {
                Margin = new(0, 12, 0, 0),
                Padding = new(12, 18, 12, 16),
                CornerRadius = new(22),
                Background = Ui.Brush(pal.Surface),
                BorderBrush = Ui.Brush(pal.Border),
                BorderThickness = new(1.5),
                Child = barsGrid,
            };
            Grid.SetRow(card, 1);
            Grid.SetRowSpan(card, 2);
            container.Children.Add(card);
            return container;
        }

        private FrameworkElement BuildStreakSlide(StoryTonePalette pal)
        {
            var container = SlideContainer();
            var streak = summary.Habits.LongestStreak;
            var biggest = summary.Habits.BiggestDay;

            var headStack = new StackPanel { Spacing = 4 };
            headStack.Children.Add(new TextBlock
            {
                Text = I18n.Tp("recap.meta.day", streak?.Days ?? 0),
                FontFamily = Ui.FontForSize(60),
                FontSize = 60,
                FontWeight = FontWeights.Black,
                CharacterSpacing = -40,
                LineHeight = 58,
                Foreground = Ui.Brush("#FFFFFF"),
            });
            headStack.Children.Add(new TextBlock
            {
                Text = I18n.T("recap.story.streakTitle"),
                FontFamily = Ui.FontForSize(27),
                FontSize = 27,
                FontWeight = FontWeights.ExtraBold,
                CharacterSpacing = -30,
                Foreground = Ui.Brush("#FFFFFF"),
            });
            if (streak != null)
            {
                var (from, to) = RecapRules.FormatStreakSpan(streak.From, streak.To, I18n.CurrentLocale);
                headStack.Children.Add(new TextBlock
                {
                    Text = I18n.T("recap.story.streakSub", ("from", from), ("to", to)),
                    FontFamily = Ui.FontForSize(14.5),
                    FontSize = 14.5,
                    Foreground = Ui.Brush(pal.TextMuted),
                    TextWrapping = TextWrapping.Wrap,
                });
            }
            container.Children.Add(headStack);

            var calInfo = RecapRules.StreakCalendarMonth(summary);
            string calTitle = RecapRules.FormatPeriodLabel($"{calInfo.Year:0000}-{calInfo.Month:00}", false, I18n.CurrentLocale, I18n.T);
            var calHead = new Grid();
            calHead.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            calHead.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
            calHead.Children.Add(new TextBlock
            {
                Text = calTitle,
                FontFamily = Ui.FontForSize(14),
                FontSize = 14,
                FontWeight = FontWeights.Bold,
                Foreground = Ui.Brush(pal.TextMuted),
            });
            var calActive = new TextBlock
            {
                Text = summary.Kind == "month"
                    ? I18n.T("recap.meta.ofTotalDays", ("active", summary.Totals.ActiveDays), ("total", calInfo.Count))
                    : I18n.Tp("recap.meta.activeDay", summary.Totals.ActiveDays),
                FontFamily = Ui.FontForSize(14),
                FontSize = 14,
                FontWeight = FontWeights.Bold,
                Foreground = Ui.Brush(pal.TextMuted),
            };
            Grid.SetColumn(calActive, 1);
            calHead.Children.Add(calActive);

            var calGrid = new Grid { ColumnSpacing = 5, RowSpacing = 5 };
            for (int c = 0; c < 7; c++) calGrid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            int rows = (calInfo.Count + 6) / 7;
            for (int r = 0; r < rows; r++) calGrid.RowDefinitions.Add(new() { Height = GridLength.Auto });

            for (int d = 1; d <= calInfo.Count; d++)
            {
                string iso = $"{calInfo.Year:0000}-{calInfo.Month:00}-{d:00}";
                bool inStreak = streak != null && string.CompareOrdinal(iso, streak.From) >= 0 && string.CompareOrdinal(iso, streak.To) <= 0;
                bool isBiggest = biggest?.Day == iso;

                var cell = new Border
                {
                    Height = 31,
                    CornerRadius = new(8),
                    Background = Ui.Brush(inStreak ? pal.Accent : "#FFFFFF14"),
                    BorderBrush = Ui.Brush(isBiggest ? "#FFFFFF" : inStreak ? pal.Accent : "#FFFFFF24"),
                    BorderThickness = new(isBiggest ? 2 : 1),
                    Child = new TextBlock
                    {
                        Text = d.ToString(),
                        FontFamily = Ui.FontForSize(13.5),
                        FontSize = 13.5,
                        FontWeight = inStreak ? FontWeights.ExtraBold : FontWeights.Bold,
                        Foreground = Ui.Brush(inStreak ? pal.OnAccent : pal.TextMuted),
                        HorizontalAlignment = HorizontalAlignment.Center,
                        VerticalAlignment = VerticalAlignment.Center,
                    },
                };
                Grid.SetColumn(cell, (d - 1) % 7);
                Grid.SetRow(cell, (d - 1) / 7);
                calGrid.Children.Add(cell);
            }

            var calCard = new Border
            {
                VerticalAlignment = VerticalAlignment.Center,
                Padding = new(14),
                CornerRadius = new(22),
                Background = Ui.Brush(pal.Surface),
                BorderBrush = Ui.Brush(pal.Border),
                BorderThickness = new(1.5),
                Child = new StackPanel { Spacing = 10, Children = { calHead, calGrid } },
            };
            Grid.SetRow(calCard, 1);
            container.Children.Add(calCard);

            if (biggest != null)
            {
                bool biggestInStreak = streak != null && string.CompareOrdinal(biggest.Day, streak.From) >= 0 && string.CompareOrdinal(biggest.Day, streak.To) <= 0;
                var (by, bm, bd) = RecapRules.ParseIsoDay(biggest.Day);
                int weekdayIdx = (int)new DateTime(by, bm, Math.Min(bd, DateTime.DaysInMonth(by, bm)), 12, 0, 0, DateTimeKind.Utc).DayOfWeek;
                string weekdayName = RecapRules.CapitalizeFirst(I18n.T($"recap.weekdays.full{weekdayIdx}"), I18n.CurrentLocale);

                var bandGrid = new Grid { ColumnSpacing = 12 };
                bandGrid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
                bandGrid.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
                bandGrid.Children.Add(new StackPanel
                {
                    Spacing = 2,
                    Children =
                    {
                        new TextBlock
                        {
                            Text = I18n.T("recap.story.streakBiggestTitle", ("date", RecapRules.FormatDayMonth(biggest.Day, I18n.CurrentLocale))),
                            FontFamily = Ui.FontForSize(15),
                            FontSize = 15,
                            FontWeight = FontWeights.ExtraBold,
                            Foreground = Ui.Brush("#FFFFFF"),
                        },
                        new TextBlock
                        {
                            Text = I18n.T(biggestInStreak ? "recap.story.streakBiggestSubInStreak" : "recap.story.streakBiggestSub", ("weekday", weekdayName)),
                            FontFamily = Ui.FontForSize(13.5),
                            FontSize = 13.5,
                            Foreground = Ui.Brush(pal.TextMuted),
                        },
                    },
                });
                var bandMins = new TextBlock
                {
                    Text = I18n.T("recap.meta.minuteShort", ("count", RecapRules.FormatMinutes(biggest.ListenedMs, I18n.CurrentLocale))),
                    FontFamily = Ui.FontForSize(22),
                    FontSize = 22,
                    FontWeight = FontWeights.ExtraBold,
                    Foreground = Ui.Brush(pal.Accent),
                    VerticalAlignment = VerticalAlignment.Center,
                };
                Grid.SetColumn(bandMins, 1);
                bandGrid.Children.Add(bandMins);

                var band = new Border
                {
                    Padding = new(16, 13, 16, 13),
                    CornerRadius = new(18),
                    Background = Ui.Brush(pal.SurfaceRaised),
                    BorderBrush = Ui.Brush(pal.Accent),
                    BorderThickness = new(2),
                    Child = bandGrid,
                };
                Grid.SetRow(band, 2);
                container.Children.Add(band);
            }

            return container;
        }

        private FrameworkElement BuildDiscoveriesSlide(StoryTonePalette pal)
        {
            var container = SlideContainer();
            container.Children.Add(SlideHead(
                I18n.T("recap.story.discoveriesTitle"),
                I18n.T("recap.story.discoveriesSub", ("period", periodLower)),
                pal));

            var pairGrid = new Grid { ColumnSpacing = 10, VerticalAlignment = VerticalAlignment.Center };
            pairGrid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            pairGrid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });

            Border DiscoveryBox(int count, string label) => new()
            {
                Padding = new(14, 16, 14, 16),
                CornerRadius = new(20),
                Background = Ui.Brush(pal.SurfaceRaised),
                BorderBrush = Ui.Brush(pal.Border),
                BorderThickness = new(1.5),
                Child = new StackPanel
                {
                    Spacing = 4,
                    Children =
                    {
                        new TextBlock
                        {
                            Text = RecapRules.FormatNumber(count, I18n.CurrentLocale),
                            FontFamily = Ui.FontForSize(48),
                            FontSize = 48,
                            FontWeight = FontWeights.Black,
                            CharacterSpacing = -40,
                            LineHeight = 46,
                            Foreground = Ui.Brush(pal.Accent),
                        },
                        new TextBlock
                        {
                            Text = label,
                            FontFamily = Ui.FontForSize(14),
                            FontSize = 14,
                            FontWeight = FontWeights.SemiBold,
                            Foreground = Ui.Brush(pal.TextMuted),
                        },
                    },
                },
            };

            var b0 = DiscoveryBox(summary.Discoveries.NewTracks, I18n.T("recap.story.discoveriesNewSongs"));
            var b1 = DiscoveryBox(summary.Discoveries.NewArtists, I18n.T("recap.story.discoveriesNewArtists"));
            Grid.SetColumn(b1, 1);
            pairGrid.Children.Add(b0);
            pairGrid.Children.Add(b1);
            Grid.SetRow(pairGrid, 1);
            container.Children.Add(pairGrid);

            if (summary.Discoveries.TopNew.Length > 0)
            {
                var listStack = new StackPanel { Spacing = 8 };
                listStack.Children.Add(new TextBlock
                {
                    Text = I18n.T("recap.story.discoveriesTopHeading", ("count", summary.Discoveries.TopNew.Length)),
                    FontFamily = Ui.FontForSize(15),
                    FontSize = 15,
                    FontWeight = FontWeights.Bold,
                    Foreground = Ui.Brush("#FFFFFF"),
                });
                int rank = 1;
                foreach (var track in summary.Discoveries.TopNew.Take(3))
                {
                    bool first = rank == 1;
                    listStack.Children.Add(BuildRankedRow(
                        rank: rank++,
                        title: track.Title,
                        subtitle: track.Artist,
                        primaryStat: I18n.T("recap.meta.minuteShort", ("count", RecapRules.FormatMinutes(track.ListenedMs, I18n.CurrentLocale))),
                        secondaryStat: I18n.T("recap.meta.playShort", ("count", RecapRules.FormatNumber(track.Plays, I18n.CurrentLocale))),
                        artwork: CreateRecapArtworkBox(track.Artwork, 44, 8, borderHex: pal.Border, borderThickness: 1.5),
                        pal: pal,
                        bgHex: first ? pal.SurfaceRaised : pal.Surface,
                        borderHex: first ? pal.Accent : pal.Border,
                        borderThickness: first ? 2 : 1.5));
                }
                Grid.SetRow(listStack, 2);
                container.Children.Add(listStack);
            }

            return container;
        }

        private FrameworkElement BuildSummarySlide(StoryTonePalette pal)
        {
            var container = SlideContainer();
            container.RowSpacing = 12;
            container.Children.Add(SlideHead(
                I18n.T("recap.story.summaryTitle", ("period", periodLower)),
                I18n.T("recap.story.summarySub"),
                pal));

            var cardGrad = new LinearGradientBrush { StartPoint = new(0.15, 1), EndPoint = new(0.88, 0.08) };
            cardGrad.GradientStops.Add(new() { Color = Ui.Brush("#4D2694").Color, Offset = 0 });
            cardGrad.GradientStops.Add(new() { Color = Ui.Brush("#0C2A30").Color, Offset = 0.52 });
            cardGrad.GradientStops.Add(new() { Color = Ui.Brush("#1C7866").Color, Offset = 1 });

            var covers = RecapRules.CollectCoverUrls(summary, 4);
            var coversGrid = new Grid { ColumnSpacing = 6, RowSpacing = 6 };
            coversGrid.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
            coversGrid.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
            coversGrid.RowDefinitions.Add(new() { Height = GridLength.Auto });
            coversGrid.RowDefinitions.Add(new() { Height = GridLength.Auto });
            for (int i = 0; i < covers.Length; i++)
            {
                var tile = CreateRecapArtworkBox(covers[i], 52, 9, borderHex: "#FFFFFF40", borderThickness: 1.5);
                Grid.SetColumn(tile, i % 2);
                Grid.SetRow(tile, i / 2);
                coversGrid.Children.Add(tile);
            }

            var topRow = new Grid { ColumnSpacing = 12 };
            topRow.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            topRow.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
            topRow.Children.Add(new StackPanel
            {
                Spacing = 4,
                VerticalAlignment = VerticalAlignment.Center,
                Children =
                {
                    new TextBlock
                    {
                        Text = RecapRules.FormatMinutes(summary.Totals.ListenedMs, I18n.CurrentLocale),
                        FontFamily = Ui.FontForSize(44),
                        FontSize = 44,
                        FontWeight = FontWeights.Black,
                        CharacterSpacing = -45,
                        LineHeight = 42,
                        Foreground = Ui.Brush("#FFFFFF"),
                    },
                    new TextBlock
                    {
                        Text = I18n.T("recap.sections.minutesListened"),
                        FontFamily = Ui.FontForSize(14.5),
                        FontSize = 14.5,
                        FontWeight = FontWeights.Bold,
                        Foreground = Ui.Brush(pal.Accent),
                    },
                },
            });
            Grid.SetColumn(coversGrid, 1);
            topRow.Children.Add(coversGrid);

            var kvGrid = new Grid
            {
                Padding = new(0, 12, 0, 0),
                BorderBrush = Ui.Brush("#FFFFFF30"),
                BorderThickness = new(0, 1.5, 0, 0),
                ColumnSpacing = 10,
                RowSpacing = 12,
            };
            kvGrid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            kvGrid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            kvGrid.RowDefinitions.Add(new() { Height = GridLength.Auto });
            kvGrid.RowDefinitions.Add(new() { Height = GridLength.Auto });
            kvGrid.RowDefinitions.Add(new() { Height = GridLength.Auto });

            void AddKv(int col, int row, string label, string value)
            {
                var stack = new StackPanel { Spacing = 2 };
                stack.Children.Add(new TextBlock
                {
                    Text = label,
                    FontFamily = Ui.FontForSize(13),
                    FontSize = 13,
                    FontWeight = FontWeights.SemiBold,
                    Foreground = Ui.Brush(pal.TextMuted),
                });
                stack.Children.Add(new TextBlock
                {
                    Text = value,
                    FontFamily = Ui.FontForSize(15),
                    FontSize = 15,
                    FontWeight = FontWeights.ExtraBold,
                    Foreground = Ui.Brush("#FFFFFF"),
                    TextTrimming = TextTrimming.CharacterEllipsis,
                });
                Grid.SetColumn(stack, col);
                Grid.SetRow(stack, row);
                kvGrid.Children.Add(stack);
            }

            var topGenre = summary.Top.Genres.FirstOrDefault();
            AddKv(0, 0, I18n.T("recap.story.summaryTopTrack"), summary.Top.Tracks.FirstOrDefault()?.Title ?? "—");
            AddKv(1, 0, I18n.T("recap.story.summaryTopArtist"), summary.Top.Artists.FirstOrDefault()?.Name ?? "—");
            AddKv(0, 1, topGenre != null ? I18n.T("recap.story.summaryTopGenre") : I18n.T("recap.story.summaryTopAlbum"),
                topGenre?.Name ?? summary.Top.Albums.FirstOrDefault()?.Name ?? "—");
            AddKv(1, 1, I18n.T("recap.story.summaryFavHour"),
                summary.Habits.FavoriteHour is { } fh ? RecapRules.FormatHourLabel(fh) : "—");
            AddKv(0, 2, I18n.T("recap.story.summaryStreak"),
                I18n.Tp("recap.meta.day", summary.Habits.LongestStreak?.Days ?? 0));
            AddKv(1, 2, I18n.T("recap.story.summaryNewTracks"),
                RecapRules.FormatNumber(summary.Discoveries.NewTracks, I18n.CurrentLocale));

            var cardFooter = new Grid
            {
                Padding = new(0, 10, 0, 0),
                BorderBrush = Ui.Brush("#FFFFFF30"),
                BorderThickness = new(0, 1.5, 0, 0),
                ColumnDefinitions =
                {
                    new() { Width = new(1, GridUnitType.Star) },
                    new() { Width = GridLength.Auto },
                },
                Children =
                {
                    new TextBlock { Text = "Openfy", FontFamily = Ui.FontForSize(14), FontSize = 14, FontWeight = FontWeights.Bold, Foreground = Ui.Brush(pal.TextMuted) },
                },
            };
            var periodFoot = new TextBlock { Text = periodLabel, FontFamily = Ui.FontForSize(14), FontSize = 14, FontWeight = FontWeights.Bold, Foreground = Ui.Brush(pal.TextMuted) };
            Grid.SetColumn(periodFoot, 1);
            cardFooter.Children.Add(periodFoot);

            var cardGrid = new Grid { RowSpacing = 12 };
            cardGrid.RowDefinitions.Add(new() { Height = GridLength.Auto });
            cardGrid.RowDefinitions.Add(new() { Height = new(1, GridUnitType.Star) });
            cardGrid.RowDefinitions.Add(new() { Height = GridLength.Auto });
            cardGrid.Children.Add(topRow);
            Grid.SetRow(kvGrid, 1);
            kvGrid.VerticalAlignment = VerticalAlignment.Center;
            cardGrid.Children.Add(kvGrid);
            Grid.SetRow(cardFooter, 2);
            cardGrid.Children.Add(cardFooter);

            var shareCard = new Border
            {
                Padding = new(18),
                CornerRadius = new(24),
                Background = cardGrad,
                BorderBrush = Ui.Brush(pal.Border),
                BorderThickness = new(2),
                Child = cardGrid,
            };
            AutomationProperties.SetName(shareCard, I18n.T("recap.story.summaryCardTitle"));
            Grid.SetRow(shareCard, 1);
            container.Children.Add(shareCard);

            var replayBtn = CreateStoryActionButton(I18n.T("recap.homeCard.revisit"), primary: true, pal, () => GoToSlide(0));
            var closeActionBtn = CreateStoryActionButton(I18n.T("common.close"), primary: false, pal, () => window.CloseRecapOverlay());
            var actions = new StackPanel { Spacing = 8, Children = { replayBtn, closeActionBtn } };
            Grid.SetRow(actions, 2);
            container.Children.Add(actions);

            return container;
        }

        // -----------------------------------------------------------------------------------------
        // UI Component Helpers
        // -----------------------------------------------------------------------------------------
        private Border BuildHeroRankCard(
            int rank,
            string title,
            string? subtitle,
            string metric,
            FrameworkElement artwork,
            StoryTonePalette pal,
            string cardBg,
            string cardBorder)
        {
            var badge = new Border
            {
                CornerRadius = new(12),
                Padding = new(11, 3, 11, 3),
                Background = Ui.Brush(pal.Accent),
                HorizontalAlignment = HorizontalAlignment.Left,
                Child = new TextBlock
                {
                    Text = I18n.T("recap.meta.rankBadge", ("rank", rank)),
                    FontFamily = Ui.FontForSize(13.5),
                    FontSize = 13.5,
                    FontWeight = FontWeights.ExtraBold,
                    Foreground = Ui.Brush(pal.OnAccent),
                },
            };

            var copy = new StackPanel { Spacing = 3, VerticalAlignment = VerticalAlignment.Center };
            copy.Children.Add(badge);
            copy.Children.Add(new TextBlock
            {
                Text = title,
                FontFamily = Ui.FontForSize(21),
                FontSize = 21,
                FontWeight = FontWeights.ExtraBold,
                LineHeight = 24,
                Foreground = Ui.Brush("#FFFFFF"),
                TextWrapping = TextWrapping.Wrap,
                MaxLines = 2,
                TextTrimming = TextTrimming.CharacterEllipsis,
            });
            if (!string.IsNullOrEmpty(subtitle))
            {
                copy.Children.Add(new TextBlock
                {
                    Text = subtitle,
                    FontFamily = Ui.FontForSize(14.5),
                    FontSize = 14.5,
                    FontWeight = FontWeights.SemiBold,
                    Foreground = Ui.Brush(pal.TextMuted),
                    TextTrimming = TextTrimming.CharacterEllipsis,
                });
            }
            copy.Children.Add(new TextBlock
            {
                Text = metric,
                FontFamily = Ui.FontForSize(14.5),
                FontSize = 14.5,
                FontWeight = FontWeights.Bold,
                Foreground = Ui.Brush(pal.Accent),
            });

            var grid = new Grid { ColumnSpacing = 14 };
            grid.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
            grid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            grid.Children.Add(artwork);
            Grid.SetColumn(copy, 1);
            grid.Children.Add(copy);

            return new Border
            {
                Padding = new(14),
                CornerRadius = new(22),
                Background = Ui.Brush(cardBg),
                BorderBrush = Ui.Brush(cardBorder),
                BorderThickness = new(2),
                Child = grid,
            };
        }

        private Border BuildRankedRow(
            int rank,
            string title,
            string subtitle,
            string primaryStat,
            string? secondaryStat,
            FrameworkElement artwork,
            StoryTonePalette pal,
            string bgHex,
            string borderHex,
            double borderThickness = 1.5)
        {
            var grid = new Grid { ColumnSpacing = 10 };
            grid.ColumnDefinitions.Add(new() { Width = new(22) });
            grid.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
            grid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new() { Width = GridLength.Auto });

            var num = new TextBlock
            {
                Text = rank.ToString(),
                FontFamily = Ui.FontForSize(18),
                FontSize = 18,
                FontWeight = FontWeights.ExtraBold,
                Foreground = Ui.Brush(pal.Accent),
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
            };
            grid.Children.Add(num);

            Grid.SetColumn(artwork, 1);
            grid.Children.Add(artwork);

            var copy = new StackPanel
            {
                Spacing = 2,
                VerticalAlignment = VerticalAlignment.Center,
                Children =
                {
                    new TextBlock
                    {
                        Text = title,
                        FontFamily = Ui.FontForSize(15),
                        FontSize = 15,
                        FontWeight = FontWeights.Bold,
                        LineHeight = 18,
                        Foreground = Ui.Brush("#FFFFFF"),
                        TextWrapping = TextWrapping.Wrap,
                        MaxLines = 2,
                        TextTrimming = TextTrimming.CharacterEllipsis,
                    },
                    new TextBlock
                    {
                        Text = subtitle,
                        FontFamily = Ui.FontForSize(13.5),
                        FontSize = 13.5,
                        Foreground = Ui.Brush(pal.TextMuted),
                        TextTrimming = TextTrimming.CharacterEllipsis,
                    },
                },
            };
            Grid.SetColumn(copy, 2);
            grid.Children.Add(copy);

            var stats = new StackPanel { VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Right };
            stats.Children.Add(new TextBlock
            {
                Text = primaryStat,
                FontFamily = Ui.FontForSize(14.5),
                FontSize = 14.5,
                FontWeight = FontWeights.ExtraBold,
                Foreground = Ui.Brush("#FFFFFF"),
                HorizontalAlignment = HorizontalAlignment.Right,
            });
            if (!string.IsNullOrEmpty(secondaryStat))
            {
                stats.Children.Add(new TextBlock
                {
                    Text = secondaryStat,
                    FontFamily = Ui.FontForSize(13.5),
                    FontSize = 13.5,
                    FontWeight = FontWeights.SemiBold,
                    Foreground = Ui.Brush(pal.Accent),
                    HorizontalAlignment = HorizontalAlignment.Right,
                });
            }
            Grid.SetColumn(stats, 3);
            grid.Children.Add(stats);

            return new Border
            {
                Padding = new(12, 8, 12, 8),
                CornerRadius = new(15),
                Background = Ui.Brush(bgHex),
                BorderBrush = Ui.Brush(borderHex),
                BorderThickness = new(borderThickness),
                Child = grid,
            };
        }

        private Border CreateRecapArtworkBox(
            string? artworkUrl,
            double size,
            double radius,
            string borderHex,
            double borderThickness,
            string? fallbackInitial = null,
            int requestSize = 256)
        {
            double innerSize = Math.Max(1, size - borderThickness * 2);
            var host = new Grid
            {
                Width = innerSize,
                Height = innerSize,
                Clip = new RectangleGeometry { Rect = new(0, 0, innerSize, innerSize) },
            };
            string initial = (fallbackInitial ?? "").Trim();
            string letter = initial.Length > 0 ? initial[..1].ToUpperInvariant() : "";
            var fallbackGrad = new LinearGradientBrush { StartPoint = new(0, 0), EndPoint = new(1, 1) };
            fallbackGrad.GradientStops.Add(new() { Color = Ui.Brush("#167A69").Color, Offset = 0 });
            fallbackGrad.GradientStops.Add(new() { Color = Ui.Brush("#472882").Color, Offset = 1 });

            FrameworkElement fallback = letter.Length > 0
                ? new TextBlock
                {
                    Text = letter,
                    FontFamily = Ui.FontForSize(size * 0.42),
                    FontSize = Math.Max(18, size * 0.42),
                    FontWeight = FontWeights.ExtraBold,
                    Foreground = Ui.Brush("#FFFFFF"),
                    HorizontalAlignment = HorizontalAlignment.Center,
                    VerticalAlignment = VerticalAlignment.Center,
                }
                : Ui.Icon("disc", Math.Max(18, size * 0.34));
            if (letter.Length == 0) fallback.Opacity = 0.72;
            host.Children.Add(fallback);

            var border = new Border
            {
                Width = size,
                Height = size,
                CornerRadius = new(radius),
                Background = fallbackGrad,
                BorderBrush = Ui.Brush(borderHex),
                BorderThickness = new(borderThickness),
                Child = host,
            };

            if (!string.IsNullOrWhiteSpace(artworkUrl))
            {
                bool released = false;
                var loadTcs = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                pendingArtworkTasks.Add(loadTcs.Task);
                Ui.OnRelease(border, () =>
                {
                    released = true;
                    loadTcs.TrySetResult();
                });
                var image = new Image
                {
                    Stretch = Stretch.UniformToFill,
                    HorizontalAlignment = HorizontalAlignment.Center,
                    VerticalAlignment = VerticalAlignment.Center,
                };
                host.Children.Add(image);
                RoutedEventHandler opened = (_, _) =>
                {
                    if (!released) fallback.Visibility = Visibility.Collapsed;
                    loadTcs.TrySetResult();
                };
                ExceptionRoutedEventHandler failed = (_, _) =>
                {
                    if (!released) fallback.Visibility = Visibility.Visible;
                    loadTcs.TrySetResult();
                };
                image.ImageOpened += opened;
                image.ImageFailed += failed;
                Ui.OnRelease(image, () => { image.ImageOpened -= opened; image.ImageFailed -= failed; });

                _ = Task.Run(async () =>
                {
                    try
                    {
                        var res = await model.Artwork.GetAsync(artworkUrl, requestSize);
                        window.DispatcherQueue.TryEnqueue(() =>
                        {
                            if (released || disposed)
                            {
                                loadTcs.TrySetResult();
                                return;
                            }
                            double boxW = innerSize;
                            double boxH = innerSize;
                            if (res.Width > 0 && res.Height > 0)
                            {
                                double ratio = (double)res.Width / res.Height;
                                if (ratio > 1.02)
                                {
                                    boxW = innerSize * ratio;
                                    double cropX = (boxW - innerSize) / 2.0;
                                    image.Width = boxW;
                                    image.Height = innerSize;
                                    image.Margin = new(-cropX, 0, -cropX, 0);
                                }
                                else if (ratio < 0.98)
                                {
                                    boxH = innerSize / ratio;
                                    double cropY = (boxH - innerSize) / 2.0;
                                    image.Width = innerSize;
                                    image.Height = boxH;
                                    image.Margin = new(0, -cropY, 0, -cropY);
                                }
                            }
                            if (Ui.Cover(image, res.Path, boxW, boxH, res.Width, res.Height))
                            {
                                fallback.Visibility = Visibility.Collapsed;
                                loadTcs.TrySetResult();
                            }
                        });
                    }
                    catch
                    {
                        loadTcs.TrySetResult();
                    }
                });
            }

            return border;
        }

        private static FrameworkElement CreateBrandMark(double size)
        {
            var grid = new Grid
            {
                Width = size,
                Height = size,
                Background = Ui.Brush("#09090B"),
            };
            var outer = new Ellipse
            {
                Width = size * 0.60,
                Height = size * 0.60,
                Fill = Ui.Brush("#C8B9F5"),
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
            };
            var groove = new Ellipse
            {
                Width = size * 0.36,
                Height = size * 0.36,
                Stroke = Ui.Brush("#09090B"),
                StrokeThickness = Math.Max(1, size * 0.04),
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
            };
            var centerDot = new Ellipse
            {
                Width = size * 0.12,
                Height = size * 0.12,
                Fill = Ui.Brush("#09090B"),
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
            };
            grid.Children.Add(outer);
            grid.Children.Add(groove);
            grid.Children.Add(centerDot);
            return new Border { Width = size, Height = size, CornerRadius = new(size * 0.22), Child = grid };
        }

        private static Button CreateDesktopNavButton(string icon, string label, Action onClick)
        {
            var btn = new Button
            {
                Width = 52,
                Height = 52,
                MinWidth = 52,
                MinHeight = 52,
                Padding = new(0),
                CornerRadius = new(26),
                Background = Ui.Brush("#182324"),
                BorderBrush = Ui.Brush("#6C8782"),
                BorderThickness = new(1),
                Foreground = Ui.Brush("#F4F7F5"),
                Content = Ui.Icon(icon, 22),
            };
            Ui.Tint((FrameworkElement)btn.Content, btn.Foreground);
            btn.Resources["ButtonBackgroundPointerOver"] = Ui.Brush("#223233");
            btn.Resources["ButtonBackgroundPressed"] = Ui.Brush("#2A3D3F");
            AutomationProperties.SetName(btn, label);
            ToolTipService.SetToolTip(btn, label);
            RoutedEventHandler handler = (_, _) => onClick();
            btn.Click += handler;
            Ui.OnRelease(btn, () => btn.Click -= handler);
            return btn;
        }

        private static Button CreateStageIconButton(string icon, string label, Action onClick)
        {
            var btn = new Button
            {
                Width = 44,
                Height = 44,
                MinWidth = 44,
                MinHeight = 44,
                Padding = new(0),
                CornerRadius = new(22),
                Background = Ui.Brush("#080B1255"),
                BorderBrush = Ui.Brush("#FFFFFF52"),
                BorderThickness = new(1.5),
                Foreground = Ui.Brush("#FFFFFF"),
                Content = Ui.Icon(icon, 19),
            };
            Ui.Tint((FrameworkElement)btn.Content, btn.Foreground);
            btn.Resources["ButtonBackgroundPointerOver"] = Ui.Brush("#080B1299");
            btn.Resources["ButtonBorderBrushPointerOver"] = Ui.Brush("#FFFFFF99");
            btn.Resources["ButtonForegroundPointerOver"] = Ui.Brush("#FFFFFF");
            btn.Resources["ButtonForegroundPressed"] = Ui.Brush("#FFFFFF");
            AutomationProperties.SetName(btn, label);
            ToolTipService.SetToolTip(btn, label);
            RoutedEventHandler handler = (_, _) => onClick();
            btn.Click += handler;
            Ui.OnRelease(btn, () => btn.Click -= handler);
            return btn;
        }

        private static Button CreateStoryActionButton(string label, bool primary, StoryTonePalette pal, Action onClick)
        {
            var btn = new Button
            {
                HorizontalAlignment = HorizontalAlignment.Stretch,
                MinHeight = 46,
                CornerRadius = new(23),
                Padding = new(22, 0, 22, 0),
                FontFamily = Ui.FontForSize(15),
                FontSize = 15,
                FontWeight = FontWeights.ExtraBold,
                Content = label,
                Background = Ui.Brush(primary ? pal.Accent : pal.SurfaceRaised),
                Foreground = Ui.Brush(primary ? pal.OnAccent : "#FFFFFF"),
                BorderBrush = primary ? null : Ui.Brush(pal.Border),
                BorderThickness = new(primary ? 0 : 2),
            };
            AutomationProperties.SetName(btn, label);
            RoutedEventHandler handler = (_, _) => onClick();
            btn.Click += handler;
            Ui.OnRelease(btn, () => btn.Click -= handler);
            return btn;
        }

        private static StackPanel CreateKbdPair(string[] keys, string label)
        {
            var panel = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            foreach (string key in keys) panel.Children.Add(CreateKeyCap(key));
            panel.Children.Add(new TextBlock
            {
                Text = label,
                FontFamily = Ui.FontForSize(13),
                FontSize = 13,
                Foreground = Ui.Brush("#D4E0DC"),
                VerticalAlignment = VerticalAlignment.Center,
            });
            return panel;
        }

        private static Border CreateKeyCap(string key) => new()
        {
            Padding = new(8, 2, 8, 2),
            CornerRadius = new(6),
            Background = Ui.Brush("#213030"),
            BorderBrush = Ui.Brush("#728C87"),
            BorderThickness = new(1),
            Child = new TextBlock
            {
                Text = key,
                FontFamily = Ui.FontForSize(12),
                FontSize = 12,
                FontWeight = FontWeights.Bold,
                Foreground = Ui.Brush("#F4F7F5"),
            },
        };

        private void AnimateCounter(TextBlock target, int finalValue, int durationMs, Func<int, string> format)
        {
            int startValue = finalValue <= 30 ? 1 : (int)Math.Round(finalValue * 0.65);
            target.Text = format(startValue);
            var clock = Stopwatch.StartNew();
            var cTimer = window.DispatcherQueue.CreateTimer();
            cTimer.Interval = TimeSpan.FromMilliseconds(16);
            cTimer.Tick += (_, _) =>
            {
                if (disposed) { cTimer.Stop(); return; }
                double t = Math.Clamp(clock.Elapsed.TotalMilliseconds / durationMs, 0.0, 1.0);
                double eased = 1.0 - Math.Pow(1.0 - t, 4.0);
                int val = (int)Math.Round(startValue + (finalValue - startValue) * eased);
                target.Text = format(val);
                if (t >= 1.0) cTimer.Stop();
            };
            cTimer.Start();
            Ui.OnRelease(target, () => cTimer.Stop());
        }

        public void RestoreFocus()
        {
            try
            {
                if (previousFocus != null && previousFocus.IsLoaded)
                    previousFocus.Focus(FocusState.Programmatic);
            }
            catch { }
        }

        public void Dispose()
        {
            if (disposed) return;
            disposed = true;
            model.RecapAudio.StateChanged -= OnAudioStateChanged;
            _ = model.RecapAudio.StopAsync();
            _ = model.MarkRecapSeenAsync(summary.PeriodId);
            timer?.Stop();
            holdTimer?.Stop();
            spotlightTimer?.Stop();
            ReleaseLoopingVideo();
            ReleaseAmbient();
            Root.SizeChanged -= OnRootSizeChanged;
            Root.PreviewKeyDown -= OnPreviewKeyDown;
            stage.PointerPressed -= OnStagePointerPressed;
            stage.PointerReleased -= OnStagePointerReleased;
            stage.PointerCanceled -= OnStagePointerCanceled;
            progressGrid.SizeChanged -= OnProgressSizeChanged;
        }
    }
}
