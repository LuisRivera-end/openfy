using System.ComponentModel;
using System.Diagnostics;
using Microsoft.UI.Composition;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using System.Numerics;
using Openfy.Core;
using Openfy.Windows.Graphics;
using Openfy.Windows.Services;
using Openfy.Windows.ViewModels;

namespace Openfy.Windows.Views;

public sealed partial class PlayerWindow
{
    private Grid? pictureRoot;
    private Canvas? pictureOverlay;
    private Grid? pictureCapture;
    private Grid? miniProgress;
    private ProgressBar? miniBar;
    private Border? miniFill;
    private string[] previewPalette = ["#28483e", "#18212e", "#111113"];
    private TextBlock? miniPosition, miniDuration, nextCountdown, nextTitle, nextArtist, nextDuration;
    private Border? nextCard;
    private Image? nextCover, flyingCover;
    private DispatcherQueueTimer? pictureTimer;
    private SongRow? previewSong;
    private string? visualQueueId;
    private int previewGeneration, idleGeneration, sceneFadeGeneration;
    private long lastInteraction, morphStarted;
    private CompositionScopedBatch? idleBatch, sceneFadeBatch;
    private global::Windows.Foundation.TypedEventHandler<object, CompositionBatchCompletedEventArgs>? idleBatchCompleted, sceneFadeBatchCompleted;
    private bool sceneSwitching;
    private bool pictureIdle, pointerHeld, keyboardInput, promoting;
    private bool pictureActive = true, pointerAway, mouseHeld;
    private global::Windows.Foundation.Point? lastPointer;
    private global::Windows.Foundation.Rect previewBounds, destinationBounds;
    // Entry and dock changes use one rectangle for the card and its ambient preview.
    private Immersive.CardBounds cardFrom, cardTo;
    private double cardScale = 1;
    private long cardMoveStarted, cardMoveEnds;
    private bool cardMoving, cardEntering, cardLeaving, cardPlaced;
    // During an AutoMix/Crossfade mix the two-cover scene owns the picture; otherwise the card's song is held until it promotes.
    private bool HoldingBigPicture => Full && (mixScene != null
        || previewSong != null && previewSong.Entry.QueueId == model.Current?.Entry.QueueId && visualQueueId != model.Current?.Entry.QueueId);
    // The lyrics come back while the incoming cover is still landing (MixScene.LyricsLand), before the scene ends.
    private bool HoldingLyrics => HoldingBigPicture && !(mixScene != null && mixLyricsLanded);
    private bool PictureMotion => model.Settings.Effects && WindowsIntegration.AnimationsEnabled;

    private static Grid Dock(FrameworkElement child)
    {
        child.Margin = new Thickness(0);
        var wrapper = new Grid(); wrapper.Children.Add(child); return wrapper;
    }
    private IEnumerable<Grid> PictureDocks => new[] { seekBlock, transportRow, footerRow }.OfType<Grid>();
    private IEnumerable<FrameworkElement> PictureHeaderControls => (header as Grid)?.Children.OfType<FrameworkElement>() ?? [];

    private void InitializeBigPicture(Grid root)
    {
        pictureRoot = root; visualQueueId = model.Current?.Entry.QueueId;
        // The fullscreen presentation can retain outgoing metadata while the next decoder is preparing.
        title.ClearValue(TextBlock.TextProperty); artist.ClearValue(TextBlock.TextProperty);
        title.Text = model.Title; artist.Text = model.Artist;
        pictureCapture = new Grid(); root.Children.Remove(layer); pictureCapture.Children.Add(layer); root.Children.Add(pictureCapture);
        InitializePresentation();
        pictureOverlay = new Canvas { IsHitTestVisible = false }; pictureCapture.Children.Add(pictureOverlay);
        miniProgress = new Grid { Height = 28, Visibility = Visibility.Collapsed, Opacity = 0, Translation = new Vector3(0, 8, 0) };
        ElementCompositionPreview.SetIsTranslationEnabled(miniProgress, true);
        ElementCompositionPreview.SetIsTranslationEnabled(artworkFrame, true);
        if (info != null) ElementCompositionPreview.SetIsTranslationEnabled(info, true);
        if (lyricsHost != null) ElementCompositionPreview.SetIsTranslationEnabled(lyricsHost, true);
        foreach (var dock in PictureDocks)
            if (dock.Children.Count > 0) ElementCompositionPreview.SetIsTranslationEnabled(dock.Children[0], true);
        miniBar = new ProgressBar { Minimum = 0, Maximum = 100, Height = 2, MinHeight = 0, Opacity = 0, IsHitTestVisible = false, VerticalAlignment = VerticalAlignment.Top };
        AutomationProperties.SetName(miniBar, "Progreso de la canción"); miniProgress.Children.Add(miniBar);
        miniFill = new Border { Height = 2, Background = Ui.Brush("#FFFFFF"), HorizontalAlignment = HorizontalAlignment.Left };
        miniProgress.Children.Add(new Border { Height = 2, Background = Ui.Brush("#FFFFFF33"), VerticalAlignment = VerticalAlignment.Top, Child = miniFill });
        miniPosition = PlayerControls.Time(TextAlignment.Left, Fixed); miniDuration = PlayerControls.Time(TextAlignment.Right, Fixed);
        foreach (var text in new[] { miniPosition, miniDuration }) { text.FontSize = 10; text.Foreground = Ui.Brush("#FFFFFF86"); text.VerticalAlignment = VerticalAlignment.Bottom; miniProgress.Children.Add(text); }
        pictureMiniView = new Grid(); pictureMiniView.Children.Add(miniProgress); pictureOverlay.Children.Add(pictureMiniView);
        var card = new Grid { Padding = new Thickness(16), ColumnSpacing = 16 };
        card.ColumnDefinitions.Add(new() { Width = new GridLength(80) }); card.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        nextCover = Ui.Image(80); var coverFrame = new Border { CornerRadius = new(8), Child = nextCover, Background = Ui.Brush("#FFFFFF12") }; card.Children.Add(coverFrame);
        var copy = new StackPanel { Spacing = 3, VerticalAlignment = VerticalAlignment.Center };
        copy.Children.Add(Ui.Text("A continuación", 12, palette: Fixed));
        nextTitle = PlayerControls.SingleLine("", 16, true, Fixed); nextArtist = PlayerControls.SingleLine("", 13, palette: Fixed); nextArtist.Opacity = .75;
        nextTitle.Tag = nextArtist.Tag = "display";
        copy.Children.Add(nextTitle); copy.Children.Add(nextArtist);
        var timing = new Grid { Margin = new Thickness(0, 4, 0, 0) }; timing.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) }); timing.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        nextCountdown = Ui.Text("", 12, palette: Fixed); nextDuration = Ui.Text("", 12, palette: Fixed); nextCountdown.Opacity = nextDuration.Opacity = .75;
        timing.Children.Add(nextCountdown); Grid.SetColumn(nextDuration, 1); timing.Children.Add(nextDuration); copy.Children.Add(timing);
        Grid.SetColumn(copy, 1); card.Children.Add(copy);
        nextCard = new Border { Height = 120, CornerRadius = new(16), Child = card, BorderThickness = new(1), BorderBrush = Ui.Brush("#FFFFFF1A"), Visibility = Visibility.Collapsed, Tag = "ambient-preview" };
        AutomationProperties.SetName(nextCard, "Siguiente canción"); AutomationProperties.SetLiveSetting(nextCard, AutomationLiveSetting.Polite);
        pictureOverlay.Children.Add(nextCard);
        flyingCover = Ui.Image(80); flyingCover.Visibility = Visibility.Collapsed; pictureOverlay.Children.Add(flyingCover);
        InitializeAutomix(root);
        pictureTimer = DispatcherQueue.CreateTimer(); pictureTimer.Interval = TimeSpan.FromMilliseconds(100); pictureTimer.Tick += PictureTick;
        model.PropertyChanged += PictureChanged; model.QueueChanged += PictureQueueChanged;
        PointerEventHandler moved = (_, args) => { var point = args.GetCurrentPoint(root).Position; if (lastPointer == point) return; lastPointer = point; pointerAway = false; keyboardInput = false; if (!pictureIdle) { lastInteraction = Environment.TickCount64; return; } PictureActivity(); };
        PointerEventHandler pressed = (_, args) => {
            pointerHeld = true; mouseHeld = args.Pointer.PointerDeviceType == Microsoft.UI.Input.PointerDeviceType.Mouse;
            pointerAway = false; keyboardInput = false; PictureActivity();
            if (!StudioEditing || sceneStudio == null) return;
            for (var node = args.OriginalSource as DependencyObject; node != null; node = VisualTreeHelper.GetParent(node))
                if (node == sceneStudio.Root) return;
            sceneStudio.Dismiss();
        };
        PointerEventHandler releasedPointer = (_, _) => { pointerHeld = false; mouseHeld = false; PictureActivity(); };
        PointerEventHandler exited = (_, args) => {
            var point = args.GetCurrentPoint(root).Position;
            if (point.X >= 0 && point.Y >= 0 && point.X < root.ActualWidth && point.Y < root.ActualHeight) return;
            LeavePicture();
        };
        PointerEventHandler lostCapture = (_, _) => { pointerHeld = false; mouseHeld = false; };
        PointerEventHandler wheel = (_, _) => PictureActivity();
        KeyEventHandler key = (_, _) => { keyboardInput = true; pointerAway = false; PictureActivity(); };
        root.AddHandler(UIElement.PointerMovedEvent, moved, true); root.AddHandler(UIElement.PointerPressedEvent, pressed, true);
        root.AddHandler(UIElement.PointerReleasedEvent, releasedPointer, true); root.AddHandler(UIElement.PointerCanceledEvent, releasedPointer, true);
        root.AddHandler(UIElement.PointerWheelChangedEvent, wheel, true); root.AddHandler(UIElement.KeyDownEvent, key, true);
        root.AddHandler(UIElement.PointerExitedEvent, exited, true); root.AddHandler(UIElement.PointerCaptureLostEvent, lostCapture, true);
        RoutedEventHandler loaded = (_, _) => ResetBigPicture(); root.Loaded += loaded;
        SizeChangedEventHandler resize = (_, _) => { if (promoting) FinishPromotion(); SetPictureIdle(false); lastInteraction = Environment.TickCount64; QueuePresentation(); };
        root.SizeChanged += resize;
        global::Windows.Foundation.TypedEventHandler<object, WindowActivatedEventArgs> activated = (_, args) => SetPictureActive(args.WindowActivationState != WindowActivationState.Deactivated);
        Activated += activated;
        Ui.OnRelease(root, () => {
            CancelIdleBatch();
            CancelSceneFade();
            ReleasePresentation();
            StopBigPicture(); pictureTimer.Tick -= PictureTick; model.PropertyChanged -= PictureChanged; model.QueueChanged -= PictureQueueChanged;
            root.RemoveHandler(UIElement.PointerMovedEvent, moved); root.RemoveHandler(UIElement.PointerPressedEvent, pressed);
            root.RemoveHandler(UIElement.PointerReleasedEvent, releasedPointer); root.RemoveHandler(UIElement.PointerCanceledEvent, releasedPointer);
            root.RemoveHandler(UIElement.PointerWheelChangedEvent, wheel); root.RemoveHandler(UIElement.KeyDownEvent, key);
            root.RemoveHandler(UIElement.PointerExitedEvent, exited); root.RemoveHandler(UIElement.PointerCaptureLostEvent, lostCapture);
            root.Loaded -= loaded; root.SizeChanged -= resize; Activated -= activated;
        });
        lastInteraction = Environment.TickCount64;
        InitializeScenes(root);
        InitializeVideo(root);
    }
    private void PictureChanged(object? sender, PropertyChangedEventArgs args) { if (Full && pictureRoot != null && Visible) UpdatePicture(); }
    private void PictureQueueChanged() { if (Full && pictureRoot != null && Visible) UpdatePicture(); }
    private void ResetBigPicture()
    {
        if (pictureTimer == null || VideoStageOn) return;
        pointerHeld = false; mouseHeld = false; keyboardInput = false; pointerAway = false; lastPointer = null; PictureActivity(); pictureTimer.Start(); UpdatePicture(); RefreshMotion();
    }
    private void StopBigPicture()
    {
        pictureTimer?.Stop(); CancelIdleBatch(); CancelSceneFade(); CancelMix(immediate: true); CancelPreview(immediate: true);
    }
    private void PictureActivity() { lastInteraction = Environment.TickCount64; SetPictureIdle(false); }
    private void LeavePicture() { pointerAway = true; keyboardInput = false; }
    private void SetPictureActive(bool active)
    {
        pictureActive = active;
        if (!active) { LeavePicture(); pointerHeld = false; mouseHeld = false; }
        // Losing focus to another monitor is inactivity, not a reason to stop observing it.
        if (!released && AppWindow.IsVisible) pictureTimer?.Start();
    }
    private bool DockKeyboardFocus()
    {
        if (!pictureActive || pointerAway || pictureRoot?.XamlRoot == null) return false;
        DependencyObject? focused = FocusManager.GetFocusedElement(pictureRoot.XamlRoot) as DependencyObject;
        if (!keyboardInput && focused is not Control { FocusState: FocusState.Keyboard }) return false;
        while (focused != null) { if (ReferenceEquals(header, focused) || PictureDocks.Any(dock => ReferenceEquals(dock, focused))) return true; focused = VisualTreeHelper.GetParent(focused); }
        return false;
    }
    private void CancelIdleBatch()
    {
        if (idleBatch == null) return;
        if (idleBatchCompleted != null) idleBatch.Completed -= idleBatchCompleted;
        idleBatchCompleted = null;
        idleBatch.Dispose();
        idleBatch = null;
    }

    private void CancelSceneFade()
    {
        sceneFadeGeneration++;
        sceneSwitching = false;
        if (sceneFadeBatch == null) return;
        if (sceneFadeBatchCompleted != null) sceneFadeBatch.Completed -= sceneFadeBatchCompleted;
        sceneFadeBatchCompleted = null;
        sceneFadeBatch.Dispose();
        sceneFadeBatch = null;
    }

    private static void AnimateFade(FrameworkElement element, bool show, bool motion, int durationMs = 320, bool explicitStart = false, float hiddenY = 8f)
    {
        ElementCompositionPreview.SetIsTranslationEnabled(element, true);
        var visual = ElementCompositionPreview.GetElementVisual(element);
        if (!motion) {
            visual.StopAnimation("Opacity");
            visual.StopAnimation("Translation.Y");
            element.Opacity = show ? 1 : 0;
            element.Translation = new Vector3(0, show ? 0 : hiddenY, 0);
            return;
        }
        var compositor = visual.Compositor;
        var ease = compositor.CreateCubicBezierEasingFunction(new(0f, 0f), new(0.2f, 1f));
        var opacity = compositor.CreateScalarKeyFrameAnimation();
        if (explicitStart) opacity.InsertKeyFrame(0f, show ? 0f : 1f);
        opacity.InsertKeyFrame(1f, show ? 1f : 0f, ease);
        opacity.Duration = TimeSpan.FromMilliseconds(durationMs);
        var translate = compositor.CreateScalarKeyFrameAnimation();
        if (explicitStart) translate.InsertKeyFrame(0f, show ? hiddenY : 0f);
        translate.InsertKeyFrame(1f, show ? 0f : hiddenY, ease);
        translate.Duration = TimeSpan.FromMilliseconds(durationMs);
        visual.StartAnimation("Opacity", opacity);
        visual.StartAnimation("Translation.Y", translate);
    }

    private void SetPictureIdle(bool idle)
    {
        if (miniProgress == null || pictureIdle == idle || VideoStageOn && idle) return;
        pictureIdle = idle;
        sceneStudio?.SetStage(true, ScenesLyrics, idle);
        int own = ++idleGeneration;
        CancelIdleBatch();
        bool motion = PictureMotion;
        foreach (var dock in PictureDocks) {
            var child = (FrameworkElement)dock.Children[0];
            if (idle) dock.Height = Math.Max(dock.ActualHeight, child.ActualHeight);
            child.Visibility = Visibility.Visible; child.IsHitTestVisible = !idle;
            if (!idle) dock.Height = double.NaN;
        }
        foreach (var control in PictureHeaderControls) {
            control.Visibility = Visibility.Visible; control.IsHitTestVisible = !idle;
        }
        miniProgress.Visibility = Visibility.Visible;
        if (!motion) {
            foreach (var dock in PictureDocks) {
                var child = (FrameworkElement)dock.Children[0];
                AnimateFade(child, !idle, false);
                if (idle) child.Visibility = Visibility.Collapsed;
            }
            foreach (var control in PictureHeaderControls) {
                AnimateFade(control, !idle, false, hiddenY: -8f);
                if (idle) control.Visibility = Visibility.Collapsed;
            }
            AnimateFade(miniProgress, idle, false);
            if (!idle) miniProgress.Visibility = Visibility.Collapsed;
        } else {
            var compositor = ElementCompositionPreview.GetElementVisual(miniProgress).Compositor;
            var batch = idleBatch = compositor.CreateScopedBatch(CompositionBatchTypes.Animation);
            idleBatchCompleted = (_, _) => {
                CancelIdleBatch();
                if (released || own != idleGeneration) return;
                static void FinishFade(FrameworkElement element, bool visible, float hiddenY = 8f) {
                    var v = ElementCompositionPreview.GetElementVisual(element);
                    v.StopAnimation("Opacity"); v.StopAnimation("Translation.Y");
                    element.Opacity = visible ? 1 : 0;
                    element.Translation = new Vector3(0, visible ? 0 : hiddenY, 0);
                    if (!visible) element.Visibility = Visibility.Collapsed;
                }
                foreach (var dock in PictureDocks) FinishFade((FrameworkElement)dock.Children[0], !pictureIdle);
                foreach (var control in PictureHeaderControls) FinishFade(control, !pictureIdle, -8f);
                if (miniProgress != null) FinishFade(miniProgress, pictureIdle);
            };
            batch.Completed += idleBatchCompleted;
            foreach (var dock in PictureDocks) AnimateFade((FrameworkElement)dock.Children[0], !idle, true);
            foreach (var control in PictureHeaderControls) AnimateFade(control, !idle, true, hiddenY: -8f);
            AnimateFade(miniProgress, idle, true);
            batch.End();
        }
        UpdatePresentation(true); PositionPicture();
    }
    private void PictureTick(DispatcherQueueTimer sender, object args)
    {
        if (!Visible || VideoStageOn) { StopBigPicture(); return; }
        // A release outside this window may not be routed back to the pressed control.
        if (pointerHeld && mouseHeld && !WindowsIntegration.PointerButtonsDown) { pointerHeld = false; mouseHeld = false; }
        if (!StudioEditing && !pointerHeld && !DockKeyboardFocus() && Environment.TickCount64 - lastInteraction >= Immersive.IdleMilliseconds) SetPictureIdle(true);
        UpdatePicture();
    }
    private void PositionPicture()
    {
        if (pictureRoot == null || miniProgress == null || info == null || seekBlock == null || nextCard == null) return;
        UpdatePresentation();
        if (previewSong == null || promoting) return;
        var target = CardTarget();
        if (!PictureMotion) { StopCardMove(); cardLeaving = false; ApplyCard(target); return; }
        if (cardMoving) {
            if (!cardLeaving && cardTo != target) {
                cardFrom = VisibleCardBounds();
                cardTo = target;
                cardMoveStarted = Stopwatch.GetTimestamp();
                var duration = cardEntering ? Immersive.CardEnterMilliseconds : Immersive.CompactMilliseconds;
                cardMoveEnds = cardMoveStarted + duration * Stopwatch.Frequency / 1000;
            }
            return;
        }
        if (!cardPlaced) MoveCard(target with { X = pictureRoot.ActualWidth }, target, true);
        else if (Math.Abs(previewBounds.X - target.X) > 1 || Math.Abs(previewBounds.Y - target.Y) > 1 || target.Scale != cardScale) MoveCard(VisibleCardBounds(), target, false);
        else ApplyCard(target);
    }
    /// <summary>Above the dock with the controls visible; the larger bottom-right corner card in compact mode.</summary>
    private Immersive.CardBounds CardTarget()
    {
        var seek = seekBlock!.TransformToVisual(pictureRoot).TransformPoint(default);
        double contentWidth = stage?.ActualWidth ?? pictureRoot!.ActualWidth - 40;
        double right = (stage?.TransformToVisual(pictureRoot).TransformPoint(default).X ?? 20) + (stage?.ActualWidth ?? Math.Max(1, Math.Min(Immersive.CardWidth, contentWidth)));
        return Immersive.NextCardBounds(pictureRoot!.ActualWidth, pictureRoot.ActualHeight, right, contentWidth, seek.Y, pictureIdle, presentationColumnBounds?.Right, presentationColumnBounds?.Bottom);
    }
    private void ApplyCard(Immersive.CardBounds bounds, double opacity = 1)
    {
        if (nextCard == null) return;
        previewBounds = new(bounds.X, bounds.Y, bounds.Width, bounds.Height); cardScale = bounds.Scale; cardPlaced = true;
        // One layout, uniformly scaled: the box is (width / scale) × CardHeight.
        nextCard.Width = bounds.Width / bounds.Scale; nextCard.Height = Immersive.CardHeight;
        nextCard.Scale = new((float)bounds.Scale, (float)bounds.Scale, 1);
        Canvas.SetLeft(nextCard, bounds.X); Canvas.SetTop(nextCard, bounds.Y);
        surface?.PositionPreview(bounds.X, bounds.Y, bounds.Width, bounds.Height, 16 * bounds.Scale, opacity);
    }
    private Immersive.CardBounds VisibleCardBounds() => new(previewBounds.X, previewBounds.Y, previewBounds.Width, previewBounds.Height, cardScale);
    private void MoveCard(Immersive.CardBounds from, Immersive.CardBounds to, bool entering, bool leaving = false)
    {
        StopCardMove();
        cardFrom = from; cardTo = to; cardEntering = entering; cardLeaving = leaving;
        cardMoveStarted = Stopwatch.GetTimestamp();
        var duration = entering || leaving ? Immersive.CardEnterMilliseconds : Immersive.CompactMilliseconds;
        cardMoveEnds = cardMoveStarted + duration * Stopwatch.Frequency / 1000;
        cardMoving = true;
        ApplyCard(from, leaving ? nextCard?.Opacity ?? 1 : 1);
        CompositionTarget.Rendering += CardFrame;
    }
    private void CardFrame(object? sender, object args)
    {
        if (!cardMoving || promoting || released) { StopCardMove(); return; }
        long now = Stopwatch.GetTimestamp();
        if (now >= cardMoveEnds || !PictureMotion) {
            bool leaving = cardLeaving;
            var finalTarget = cardTo;
            StopCardMove();
            if (leaving) FinishCardLeave();
            else ApplyCard(finalTarget);
            return;
        }
        double raw = (now - cardMoveStarted) / (double)(cardMoveEnds - cardMoveStarted);
        double rest = 1 - raw, t = cardEntering ? 1 - rest * rest * rest : cardLeaving ? raw * raw * raw : raw * raw * (3 - 2 * raw);
        double Mix(double a, double b) => a + (b - a) * t;
        double opacity = cardLeaving ? 1 - t : 1;
        if (nextCard != null) nextCard.Opacity = opacity;
        ApplyCard(new(Mix(cardFrom.X, cardTo.X), Mix(cardFrom.Y, cardTo.Y), Mix(cardFrom.Width, cardTo.Width), Mix(cardFrom.Height, cardTo.Height), Mix(cardFrom.Scale, cardTo.Scale)), opacity);
    }
    private void StopCardMove()
    {
        if (!cardMoving) return;
        cardMoving = false; cardEntering = false; cardLeaving = false; CompositionTarget.Rendering -= CardFrame;
    }
    private void FinishCardLeave(bool clearSurface = true)
    {
        cardLeaving = false; cardPlaced = false;
        if (clearSurface) surface?.ClearPreview();
        if (nextCard != null) { nextCard.Visibility = Visibility.Collapsed; nextCard.Opacity = 1; }
    }
    private void UpdateMiniProgress()
    {
        double progress = model.Duration > 0 && double.IsFinite(model.Duration) ? Math.Clamp(model.Position / model.Duration * 100, 0, 100) : 0;
        double track = miniProgress?.ActualWidth ?? 0;
        // Ten calls a second: write only what moves half a pixel or changes the label.
        if (miniBar != null && RenderPolicy.SeekMoves(miniBar.Value, progress, 100, track)) miniBar.Value = progress;
        if (miniFill != null && !(Math.Abs(miniFill.Width - track * progress / 100) < .5)) miniFill.Width = track * progress / 100;
        if (miniPosition != null && miniPosition.Text != model.PositionText) miniPosition.Text = model.PositionText;
        if (miniDuration != null && miniDuration.Text != model.DurationText) miniDuration.Text = model.DurationText;
    }

    private void UpdatePicture()
    {
        if (pictureRoot == null || released || VideoStageOn) return;
        if (mixScene != null && !mixInfoLanded) return;
        UpdateMiniProgress();
        // The mix scene places the covers each frame and restores the picture when the audio mix ends.
        if (mixScene != null) return;
        if (nextCard != null) nextCard.Background = StudioVisible || surface?.Failed == true ? Ui.Gradient(previewPalette[0], previewPalette[^1]) : null;
        string? currentId = model.Current?.Entry.QueueId;
        if (promoting) { if (previewSong?.Entry.QueueId != currentId || model.Error.Length > 0) { CancelPreview(immediate: true); BeginSceneFade(); } return; }
        if (currentId != visualQueueId) {
            if (HoldingBigPicture && model.Error.Length == 0) {
                var audio = model.Engine.CapturePresence();
                if (audio.Generation == model.SelectionGeneration && audio.State == PlaybackPresenceState.Playing) BeginPromotion();
                if (nextCountdown != null) nextCountdown.Text = "Preparando reproducción…";
                return;
            }
            CancelPreview(); BeginSceneFade(); return;
        }
        if (sceneSwitching) return;
        title.Text = model.Title; artist.Text = model.Artist;
        if (pictureRoot.ActualWidth <= 0 || pictureRoot.ActualHeight <= 0) return;
        var seconds = Immersive.UpcomingSeconds(model.Position, model.Duration);
        var next = model.NextAutomatic;
        if (seconds == null || next == null || next.Entry.QueueId == currentId || model.RepeatMode == "one" || model.Error.Length > 0) { if (previewSong != null) CancelPreview(); return; }
        // With AutoMix/Crossfade the two-cover mix announces the next song; the card is for cuts only.
        if (model.MixesTransitions) { if (previewSong != null) CancelPreview(); PrefetchMixCover(next); return; }
        if (previewSong?.Entry.QueueId != next.Entry.QueueId || previewSong?.Artwork != next.Artwork) {
            previewSong = next;
            if (cardLeaving) StopCardMove();
            nextTitle!.Text = next.Title; nextArtist!.Text = next.Artist; nextDuration!.Text = next.Duration > 0 ? next.Length : "";
            nextCover!.Source = null;
            previewPalette = ["#28483e", "#18212e", "#111113"];
            PositionPicture(); surface?.SetPreview(Ambient.PaletteTexture(previewPalette));
            nextCard!.Background = StudioVisible || surface?.Failed == true ? Ui.Gradient(previewPalette[0], previewPalette[^1]) : null;
            nextCard.OpacityTransition = null; nextCard.Opacity = 1; nextCard.Visibility = Visibility.Visible;
            AutomationProperties.SetName(nextCard, $"A continuación: {next.Title}, {next.Artist}");
            FrameworkElementAutomationPeer.FromElement(nextCard)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
            _ = PreparePreviewAsync(next, ++previewGeneration);
        }
        nextCountdown!.Text = model.Engine.CapturePresence().State == PlaybackPresenceState.Paused ? $"En pausa · {seconds} s restantes" : model.Engine.Buffering || seconds == 0 ? "Preparando reproducción…" : !model.Playing ? $"En pausa · {seconds} s restantes" : $"Empieza en {seconds} s";
        PositionPicture();
    }
    private async Task PreparePreviewAsync(SongRow row, int own)
    {
        byte[] pixels = Ambient.PaletteTexture(["#28483e", "#18212e", "#111113"]);
        string[] palette = ["#28483e", "#18212e", "#111113"];
        string? path = null;
        int pixelWidth = 0, pixelHeight = 0;
        try {
            if (row.Artwork != null) { var result = await model.Artwork.GetAsync(row.Artwork, 1024); path = result.Path; pixelWidth = result.Width; pixelHeight = result.Height; palette = result.Palette; pixels = await ArtworkPixels.LoadAsync(path) ?? Ambient.PaletteTexture(result.Palette); }
        } catch { /* Keep the same palette fallback as the principal ambient. */ }
        if (own != previewGeneration || previewSong?.Entry.QueueId != row.Entry.QueueId || released) return;
        previewPalette = palette;
        if (path != null) Ui.Cover(nextCover!, path, 1024, 1024, pixelWidth, pixelHeight);
        surface?.SetPreview(pixels); PositionPicture();
    }
    private void CancelPreview(bool immediate = false, bool clearSurface = true)
    {
        previewGeneration++; CompositionTarget.Rendering -= PromotionFrame;
        bool wasPromoting = promoting;
        promoting = false; previewSong = null;
        if (flyingCover != null) flyingCover.Visibility = Visibility.Collapsed;
        if (Full) {
            foreach (var element in new FrameworkElement?[] { artworkFrame, info, lyricsHost }) {
                if (element == null) continue;
                var visual = ElementCompositionPreview.GetElementVisual(element);
                visual.StopAnimation("Opacity");
                visual.StopAnimation("Translation.Y");
                visual.StopAnimation("Translation");
                element.Translation = Vector3.Zero;
                element.Opacity = 1;
            }
        }
        if (!immediate && !wasPromoting && PictureMotion && pictureRoot != null && nextCard is { Visibility: Visibility.Visible }) {
            if (!cardLeaving) {
                var origin = VisibleCardBounds();
                MoveCard(origin, origin with { X = pictureRoot.ActualWidth }, false, leaving: true);
            }
            QueuePresentation();
            return;
        }
        StopCardMove();
        FinishCardLeave(clearSurface);
        QueuePresentation();
    }
    private void SyncPicture()
    {
        visualQueueId = model.Current?.Entry.QueueId; title.Text = model.Title; artist.Text = model.Artist; Ui.Cover(artwork, model.Cover);
        RefreshMotion();
    }
    private void BeginSceneFade()
    {
        CancelSceneFade();
        if (!PictureMotion || released) { SyncPicture(); return; }
        int own = ++sceneFadeGeneration;
        visualQueueId = model.Current?.Entry.QueueId; sceneSwitching = true;
        var compositor = ElementCompositionPreview.GetElementVisual(artworkFrame).Compositor;
        var batch = sceneFadeBatch = compositor.CreateScopedBatch(CompositionBatchTypes.Animation);
        sceneFadeBatchCompleted = (_, _) => {
            if (sceneFadeBatch != null && sceneFadeBatchCompleted != null) sceneFadeBatch.Completed -= sceneFadeBatchCompleted;
            sceneFadeBatchCompleted = null;
            sceneFadeBatch?.Dispose();
            sceneFadeBatch = null;
            if (released || own != sceneFadeGeneration) return;
            sceneSwitching = false;
            SyncPicture();
            AnimateFade(artworkFrame, true, PictureMotion, 240, explicitStart: true);
            if (info != null) AnimateFade(info, true, PictureMotion, 240, explicitStart: true);
            if (lyricsHost != null) AnimateFade(lyricsHost, true, PictureMotion, 240, explicitStart: true);
        };
        batch.Completed += sceneFadeBatchCompleted;
        AnimateFade(artworkFrame, false, true, 160);
        if (info != null) AnimateFade(info, false, true, 160);
        if (lyricsHost != null) AnimateFade(lyricsHost, false, true, 160);
        batch.End();
    }
    private void BeginPromotion()
    {
        if (pictureRoot == null || previewSong == null || nextCover == null || flyingCover == null || nextCard == null) return;
        if (!PictureMotion) { FinishPromotion(); return; }
        if (cardEntering && previewBounds.X >= pictureRoot.ActualWidth) ApplyCard(cardTo);
        StopCardMove(); UpdatePresentation();
        destinationBounds = presentationArtBounds;
        promoting = true; morphStarted = Stopwatch.GetTimestamp();
        flyingCover.Source = nextCover.Source; flyingCover.Visibility = Visibility.Visible;
        Ui.SetOpacity(nextCard, 0, 150);
        ElementCompositionPreview.GetElementVisual(artworkFrame).StopAnimation("Opacity");
        artworkFrame.Opacity = 0;
        if (info != null) AnimateFade(info, false, true);
        if (lyricsHost != null) AnimateFade(lyricsHost, false, true);
        CompositionTarget.Rendering += PromotionFrame; PromotionFrame(null, EventArgs.Empty);
    }
    private void PromotionFrame(object? sender, object args)
    {
        if (!promoting || pictureRoot == null || flyingCover == null) return;
        double raw = Math.Clamp((Stopwatch.GetTimestamp() - morphStarted) * 1000.0 / (Immersive.TransitionMilliseconds * (double)Stopwatch.Frequency), 0, 1), t = raw * raw * (3 - 2 * raw);
        double Mix(double a, double b) => a + (b - a) * t;
        surface?.PositionPreview(Mix(previewBounds.X, 0), Mix(previewBounds.Y, 0), Mix(previewBounds.Width, pictureRoot.ActualWidth), Mix(previewBounds.Height, pictureRoot.ActualHeight), 16 * cardScale * (1 - t));
        // The cover leaves from its place inside the (possibly scaled) card.
        Canvas.SetLeft(flyingCover, Mix(previewBounds.X + 16 * cardScale, destinationBounds.X)); Canvas.SetTop(flyingCover, Mix(previewBounds.Y + 20 * cardScale, destinationBounds.Y));
        flyingCover.Width = Mix(80 * cardScale, destinationBounds.Width); flyingCover.Height = Mix(80 * cardScale, destinationBounds.Height);
        if (raw >= 1 || !PictureMotion) FinishPromotion();
    }
    private void FinishPromotion()
    {
        surface?.ClearPreview(true); CancelPreview(immediate: true, clearSurface: false); SyncPicture(); BuildLyrics();
        if (!PictureMotion) return;
        if (info != null) AnimateFade(info, true, true, explicitStart: true);
        if (lyricsHost != null) AnimateFade(lyricsHost, true, true, explicitStart: true);
    }
}
