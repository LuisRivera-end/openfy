using System.Diagnostics;
using System.Globalization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Openfy.Core;
using Openfy.Windows.Graphics;
using Openfy.Windows.Services;
using Openfy.Windows.ViewModels;

namespace Openfy.Windows.Views;

/// <summary>
/// Big Picture "Cruce" scene. The layout stays fixed for a transition while cover depth, captions and the
/// crossfader follow the mixer's rendered progress.
/// </summary>
public sealed partial class PlayerWindow
{
    // The mixer publishes its generation on its next render pass; until then the scene waits at t = 0.
    private const int MixStartGraceMilliseconds = 750;
    private const int MixMotionMilliseconds = 140;
    private const int MixReturnMilliseconds = 240;
    private const int MixHandoffMilliseconds = 1500, MixCopyFadeMilliseconds = 180;
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? mixHandoffTimer;
    private bool mixMotionFading;
    private int mixGeneration;
    private Action? mixHandoff, mixHandoffEnd;
    private ExceptionRoutedEventHandler? mixBaseFailed;
    private bool mixLyricsQueued, mixLyricsPrepared, mixLyricsRevealed;
    private LyricsResult? mixPreparedLyrics;
    // The picture's title changes to the incoming song only once its fade-out has had this long on screen, counted
    // from the scene's first rendered frame: a busy UI thread may hold the fade until then.
    private const int MixInfoSwapMilliseconds = 220;
    private const double MixCapWidth = 16, MixCapHeight = 34;
    private MixScene.Arrangement mixArrangement;
    private MixScene.Layout? mixLayout;
    private StackPanel? mixBridgeContent;
    private Border? mixOut, mixIn, mixKnob;
    private Image? mixOutImage, mixInImage;
    private Grid? mixOutCaption, mixInCaption;
    private TextBlock? mixOutRole, mixInRole;
    private TextBlock? mixOutTitle, mixOutArtist, mixInTitle, mixInArtist, mixLabel, mixFigure, mixFigureNote;
    private Grid? mixBridge, mixTrack;
    private GradientStop? mixRailFrom, mixRailTo;
    private MixBeams? mixBeams;
    private MixStart? mixScene;
    private bool mixSeen;
    private long mixStarted;
    private (string QueueId, string? Artwork, string Path, string[] Palette)? mixCover;
    private (string QueueId, string? Artwork)? mixCoverFailed;
    private (string QueueId, string? Artwork)? mixCoverLoading;
    private int mixCoverGeneration;
    // Picture title swapped to the incoming song; title/mini progress and lyrics already back while the cover lands.
    private bool mixInfoSwapped, mixInfoLanded, mixLyricsLanded;
    private long mixFirstFrameAt;
    // Without tempo analysis the figure counts the mix down; its size fits the longest text it will show.
    private bool mixCountdown;
    private int mixFigureChars;
    // The slot and the free stage glide together when idle (compact) mode or a resize moves them.
    private (MixScene.Box Slot, MixScene.Box Stage) mixPlace, mixPlaceFrom, mixPlaceTo;
    private long mixPlaceMoveStarted;
    private double mixBass;
    // The mixer reports progress once per audio block (about 20 times a second with the 100 ms WASAPI buffer):
    // the scene runs on its own frame clock and only leans on those reports, so it moves at the monitor's rate.
    private const double MixClockMaxLead = 0.1;
    private double mixClock, mixReported, mixReportedAt, mixLastFrame;
    private bool mixClocked;
    // Frame pacing of the scene (diagnostics & QA): intervals between rendered frames, in seconds.
    private readonly double[] mixFrameIntervals = new double[4096];
    private int mixFrameCount;
    private long mixRenderedAt;
    private bool mixPumped;
    private double mixDisplayHz = 60;
    private string mixModeName = "automix";

    private void InitializeAutomix(Grid root)
    {
        (mixOut, mixOutImage) = MixCover();
        (mixIn, mixInImage) = MixCover();
        (mixOutCaption, mixOutRole, mixOutTitle, mixOutArtist) = MixCaption();
        (mixInCaption, mixInRole, mixInTitle, mixInArtist) = MixCaption();
        mixBridge = MixBridge();
        // Covers under the captions and the crossfader; all of them under the card and the flying cover.
        foreach (var element in new FrameworkElement[] { mixBridge, mixInCaption, mixOutCaption, mixIn, mixOut }) pictureOverlay!.Children.Insert(0, element);
        mixBeams = new MixBeams();
        // Above the ambient SwapChainPanel, below every piece of content.
        int background = -1;
        for (int i = 0; i < root.Children.Count; i++) if (root.Children[i] is SwapChainPanel) { background = i; break; }
        root.Children.Insert(background + 1, mixBeams.Host);
        model.MixStarting += OnMixStarting; model.AudioEffectsChanged += PictureEffectsChanged;
        Ui.OnRelease(root, () => {
            CancelMix(immediate: true);
            // Release both reusable layers even if the scene ended before the window closed.
            foreach (var cover in new[] { mixOut, mixIn }) if (cover != null) { cover.OpacityTransition = null; cover.Visibility = Visibility.Collapsed; }
            model.MixStarting -= OnMixStarting; model.AudioEffectsChanged -= PictureEffectsChanged;
            mixBeams?.Dispose(); mixBeams = null;
        });
    }

    private static (Border Frame, Image Image) MixCover()
    {
        var image = new Image { Stretch = Stretch.UniformToFill };
        var frame = new Border { CornerRadius = new(10), Background = Ui.Brush("#FFFFFF12"), Child = image, Visibility = Visibility.Collapsed, IsHitTestVisible = false };
        return (frame, image);
    }

    private static (Grid Caption, TextBlock Role, TextBlock Title, TextBlock Artist) MixCaption()
    {
        var title = PlayerControls.SingleLine("", 19, true, Fixed);
        var artist = PlayerControls.SingleLine("", 14, palette: Fixed); artist.Foreground = Ui.Brush("#FFFFFFB8");
        var role = PlayerControls.SingleLine("", 13, true, Fixed);
        role.Foreground = Ui.Brush("#FFFFFFA6");
        var lines = new StackPanel { Spacing = 4, VerticalAlignment = VerticalAlignment.Center, Children = { role, title, artist } };
        var caption = new Grid { Visibility = Visibility.Collapsed, IsHitTestVisible = false, Children = { lines } };
        return (caption, role, title, artist);
    }

    private Grid MixBridge()
    {
        mixLabel = PlayerControls.SingleLine("", 13, true, Fixed);
        mixLabel.CharacterSpacing = 280; mixLabel.Foreground = Ui.Brush("#FFFFFFD9"); mixLabel.HorizontalAlignment = HorizontalAlignment.Center;
        mixTrack = new Grid { Height = MixCapHeight, UseLayoutRounding = false };
        mixRailFrom = new GradientStop { Offset = 0, Color = Ui.Brush("#FFFFFF").Color };
        mixRailTo = new GradientStop { Offset = 1, Color = Ui.Brush("#FFFFFF").Color };
        var rail = new LinearGradientBrush { StartPoint = new(0, 0.5), EndPoint = new(1, 0.5), GradientStops = { mixRailFrom, mixRailTo }, Opacity = 0.85 };
        mixTrack.Children.Add(new Border { Height = 6, CornerRadius = new(3), VerticalAlignment = VerticalAlignment.Center, Background = rail });
        // End ticks: the outgoing deck on the left, the incoming one on the right.
        foreach (var align in new[] { HorizontalAlignment.Left, HorizontalAlignment.Right })
            mixTrack.Children.Add(new Border { Width = 2, Height = 20, CornerRadius = new(1), HorizontalAlignment = align, VerticalAlignment = VerticalAlignment.Center, Background = Ui.Brush("#FFFFFF66") });
        // A DJ fader cap: a white key with a dark groove across it. Subpixel rounding disabled for smooth motion at any refresh rate.
        var cap = new Grid { Width = MixCapWidth, HorizontalAlignment = HorizontalAlignment.Left, UseLayoutRounding = false };
        cap.Children.Add(new Border { CornerRadius = new(4), Background = Ui.Brush("#FFFFFF"), BorderThickness = new(1), BorderBrush = Ui.Brush("#00000033") });
        cap.Children.Add(new Border { Width = 10, Height = 2, CornerRadius = new(1), Background = Ui.Brush("#0000004D"), VerticalAlignment = VerticalAlignment.Center });
        mixKnob = new Border { Child = cap, HorizontalAlignment = HorizontalAlignment.Left, UseLayoutRounding = false };
        mixTrack.Children.Add(mixKnob);
        // Sized by PlaceMix to the gap; tabular digits keep the countdown from shifting sideways as it ticks.
        mixFigure = PlayerControls.SingleLine("", 26, true, Fixed); mixFigure.HorizontalAlignment = HorizontalAlignment.Center;
        Microsoft.UI.Xaml.Documents.Typography.SetNumeralAlignment(mixFigure, FontNumeralAlignment.Tabular);
        mixFigureNote = PlayerControls.SingleLine("", 15, palette: Fixed); mixFigureNote.Foreground = Ui.Brush("#FFFFFFA6"); mixFigureNote.HorizontalAlignment = HorizontalAlignment.Center;
        mixBridgeContent = new StackPanel {
            VerticalAlignment = VerticalAlignment.Center,
            Children = { mixLabel, mixTrack, mixFigure, mixFigureNote }
        };
        var bridge = new Grid { Visibility = Visibility.Collapsed, IsHitTestVisible = false, Children = { mixBridgeContent } };
        AutomationProperties.SetLiveSetting(bridge, AutomationLiveSetting.Polite);
        return bridge;
    }

    /// <summary>The rail end for a cover palette: its first colour lifted a third of the way to white, so it reads on the dark stage.</summary>
    private static global::Windows.UI.Color RailColor(string[]? palette)
    {
        var color = palette is [var first, ..] && first.StartsWith('#') && first.Length >= 7 ? Ui.Brush(first[..7]).Color : Ui.Brush("#FFFFFF").Color;
        byte Lift(byte channel) => (byte)(channel + (255 - channel) * 0.35);
        return global::Windows.UI.Color.FromArgb(255, Lift(color.R), Lift(color.G), Lift(color.B));
    }

    /// <summary>A transition mode change shows or retires the "A continuación" card at once.</summary>
    private void PictureEffectsChanged() { if (Full && pictureRoot != null && Visible) UpdatePicture(); }

    /// <summary>Loads the next cover silently during the last seconds, so the mix never starts on an empty slot.</summary>
    private void PrefetchMixCover(SongRow next)
    {
        if (mixInImage == null || mixScene != null || mixHandoff != null || mixHandoffTimer != null || next.Artwork == null) return;
        string queueId = next.Entry.QueueId;
        if (mixCover is { } cached && cached.QueueId == queueId && cached.Artwork == next.Artwork || mixCoverLoading == (queueId, next.Artwork)) return;
        if (mixCoverFailed is { } failed && failed.QueueId == queueId && failed.Artwork == next.Artwork) return;
        _ = LoadMixCoverAsync(next, ++mixCoverGeneration);
    }

    private async Task LoadMixCoverAsync(SongRow row, int own)
    {
        mixCoverLoading = (row.Entry.QueueId, row.Artwork);
        try {
            var result = await model.Artwork.GetAsync(row.Artwork!, 1024);
            if (released || own != mixCoverGeneration || mixInImage == null) return;
            mixCover = (row.Entry.QueueId, row.Artwork, result.Path, result.Palette);
            if (mixScene?.Incoming.Entry.QueueId == row.Entry.QueueId && mixRailTo != null) mixRailTo.Color = RailColor(result.Palette);
            if (mixScene == null || mixScene.Incoming.Entry.QueueId == row.Entry.QueueId)
                Ui.Cover(mixInImage, result.Path, 1024, 1024, result.Width, result.Height);
        } catch { if (own == mixCoverGeneration) mixCoverFailed = (row.Entry.QueueId, row.Artwork); /* The slot keeps its placeholder, like the card's cover. */ }
        finally { if (own == mixCoverGeneration) mixCoverLoading = null; }
    }

    private void OnMixStarting(MixStart mix)
    {
        try { StartMixScene(mix); }
        catch (Exception error) { AbortMixVisuals("start", error); }
    }

    private void AbortMixVisuals(string phase, Exception error)
    {
        SessionLog.Write("mix.scene", phase, error.GetType().Name, status: error.HResult);
        try { CancelMix(immediate: true, restore: true); }
        catch (Exception cleanup) {
            SessionLog.Write("mix.scene", "cancel", cleanup.GetType().Name, status: cleanup.HResult);
        }
    }

    private void StartMixScene(MixStart mix)
    {
        if (!Full || pictureRoot == null || released || !Visible || VideoStageOn || ScenesOn || !PictureMotion
            || !MixScene.Presents(mix.DurationSec) || mixOut == null || mixIn == null || mixOutImage == null || mixInImage == null) return;
        if (mixScene != null || mixHandoff != null || mixHandoffTimer != null) CancelMix(immediate: true);
        mixGeneration++;
        if (previewSong != null || promoting) CancelPreview(immediate: true);
        CancelSceneFade();
        UpdatePresentation();
        mixPlace = mixPlaceFrom = mixPlaceTo = MixPlaceNow();
        mixScene = mix; mixSeen = false; mixStarted = Stopwatch.GetTimestamp(); mixPlaceMoveStarted = 0;
        mixInfoSwapped = mixInfoLanded = mixLyricsLanded = false; mixFirstFrameAt = 0;
        mixLyricsQueued = mixLyricsPrepared = mixLyricsRevealed = false; mixPreparedLyrics = null;
        mixClock = mixReported = 0; mixClocked = false; mixBass = 0; mixFrameCount = 0; mixLayout = null;
        mixArrangement = MixScene.ParseArrangement(model.Settings.MixLayout);
        mixRenderedAt = Stopwatch.GetTimestamp(); mixPumped = false;
        mixModeName = model.AudioEffects.TransitionMode == "automix" ? "automix" : "crossfade";
        try { mixDisplayHz = WindowsIntegration.Display(WindowsIntegration.Handle(this)).Hz; } catch { mixDisplayHz = 60; }

        mixOutImage.Source = artwork.Source;
        string queueId = mix.Incoming.Entry.QueueId;
        if (mixCoverLoading != null && mixCoverLoading != (queueId, mix.Incoming.Artwork)) {
            mixCoverGeneration++;
            mixCoverLoading = null;
        }
        if (mixCover is not { } cached || cached.QueueId != queueId || cached.Artwork != mix.Incoming.Artwork) {
            mixCover = null; mixInImage.Source = null;
            if (mix.Incoming.Artwork != null && mixCoverLoading == null) _ = LoadMixCoverAsync(mix.Incoming, ++mixCoverGeneration);
        }
        // The outgoing caption is what the picture showed until now; the incoming one is the song about to take over.
        mixOutTitle!.Text = title.Text; mixOutArtist!.Text = artist.Text;
        mixInTitle!.Text = mix.Incoming.Title; mixInArtist!.Text = mix.Incoming.Artist;
        mixOutRole!.Text = I18n.T("player.mix.roleOut");
        mixInRole!.Text = I18n.T("player.mix.roleIn");
        DescribeMix(mix);
        foreach (var cover in new[] { mixOut, mixIn }) { cover.OpacityTransition = null; cover.Opacity = 1; cover.Visibility = Visibility.Visible; }
        foreach (var element in new FrameworkElement[] { mixOutCaption!, mixInCaption!, mixBridge! }) { element.Opacity = 0; element.Visibility = Visibility.Visible; }
        mixMotionFading = motionShown || motionHiding;
        mixBeams?.Show();
        PlaceMix(Frame(0, mix.DurationSec));

        ElementCompositionPreview.GetElementVisual(artworkFrame).StopAnimation("Opacity");
        if (mixMotionFading) {
            // Keep both layers aligned at the slot until the static cover masks the video.
            artworkFrame.Opacity = 1;
            mixOut.Opacity = 0;
        } else HideMixBase();
        // The lyrics clear their column before the incoming cover arrives (ArriveShare of the enter phase).
        if (lyricsHost != null) AnimateFade(lyricsHost, false, true, 200);
        // Each cover carries its own title now: the picture's title, artist and mini progress step aside until the
        // incoming cover lands; the title changes to that song in MixFrame, once this fade has really run.
        if (info != null) AnimateFade(info, false, true, 160);
        ShowMiniProgress(false);
        CompositionTarget.Rendering += MixFrame;
    }

    private void HideMixBase()
    {
        artworkFrame.Opacity = 0;
        // A pending lookup also needs invalidating, even before the first video frame.
        if (motionKey != null || motionUrl != null || mixMotionFading) HideMotion(immediate: true);
        if (mixMotionFading && mixOut != null) mixOut.Opacity = 1;
        mixMotionFading = false;
    }

    /// <summary>Label, figure and caption of the crossfader, from the plan the engine is about to render.</summary>
    private void DescribeMix(MixStart mix)
    {
        if (mixLabel == null || mixFigure == null || mixFigureNote == null || mixBridge == null) return;
        bool automix = model.AudioEffects.TransitionMode == "automix";
        mixLabel.Text = I18n.T(automix ? "player.mix.labelAutomix" : "player.mix.labelCrossfade");
        string length = MixSeconds(mix.DurationSec);
        string figure = length, note = I18n.T(automix ? "player.mix.noteAutomix" : "player.mix.noteCrossfade");
        if (automix) {
            var from = model.TrackAnalysisFor(mix.Outgoing); var to = model.TrackAnalysisFor(mix.Incoming);
            string key = !string.IsNullOrEmpty(from?.Camelot) && !string.IsNullOrEmpty(to?.Camelot)
                ? from!.Camelot == to!.Camelot ? I18n.T("player.mix.key", ("key", to.Camelot))
                    : I18n.T("player.mix.keyChange", ("from", from.Camelot), ("to", to.Camelot)) : "";
            if (from is { Bpm: > 0 } && to is { Bpm: > 0 }) {
                string a = Math.Round(from.Bpm).ToString(CultureInfo.InvariantCulture), b = Math.Round(to.Bpm).ToString(CultureInfo.InvariantCulture);
                figure = a == b ? I18n.T("player.mix.bpm", ("bpm", b)) : I18n.T("player.mix.bpmChange", ("from", a), ("to", b));
                note = key.Length > 0 ? key : mix.Plan?.Kind == "beatmatch" ? I18n.T("player.mix.tempoSync") : note;
            } else if (key.Length > 0) note = key;
        }
        mixFigure.Text = figure; mixFigureNote.Text = note;
        // The length counts down to the landing; BPM stay put. Size is fitted to the widest text, once.
        mixCountdown = ReferenceEquals(figure, length); mixFigureChars = figure.Length;
        string mode = I18n.T(automix ? "player.mix.modeAutomix" : "player.mix.modeCrossfade");
        string spoken = mixCountdown ? I18n.T("player.mix.a11ySeconds", ("seconds", MixSecondsValue(mix.DurationSec))) : figure;
        AutomationProperties.SetName(mixBridge, I18n.T("player.mix.a11y", ("mode", mode), ("figure", spoken), ("note", note)));
        if (mixRailFrom != null) mixRailFrom.Color = RailColor(model.Palette);
        if (mixRailTo != null) mixRailTo.Color = RailColor(mixCover is { } cover && cover.QueueId == mix.Incoming.Entry.QueueId ? cover.Palette : null);
    }

    /// <summary>Seconds of mix with one decimal, as the crossfader shows them ("8.6 s").</summary>
    private static string MixSecondsValue(double seconds) =>
        Math.Max(0, seconds).ToString("0.0", CultureInfo.GetCultureInfo(I18n.CurrentLocale));

    private static string MixSeconds(double seconds) =>
        I18n.T("player.mix.seconds", ("seconds", MixSecondsValue(seconds)));

    /// <summary>
    /// Per-frame steps that are not geometry: the title swap once its fade-out has run, the countdown, and the
    /// picture's title, mini progress and lyrics returning while the incoming cover is still growing back, so the
    /// landing never shows a bare cover.
    /// </summary>
    private void StepMixInfo(MixStart mix, long now)
    {
        if (!mixInfoSwapped && (now - mixFirstFrameAt) * 1000 >= MixInfoSwapMilliseconds * Stopwatch.Frequency) {
            mixInfoSwapped = true;
            title.Text = mix.Incoming.Title; artist.Text = mix.Incoming.Artist;
        }
        if (mixCountdown && mixFigure != null) {
            string left = MixSeconds(mix.DurationSec - mixClock);
            if (mixFigure.Text != left) mixFigure.Text = left;
        }
        double grow = MixScene.Grow(mixClock, mix.DurationSec);
        if (model.Current?.Entry.QueueId != mix.Incoming.Entry.QueueId || model.Error.Length > 0) return;
        double phase = MixScene.PhaseSeconds(mix.DurationSec);
        if (!mixLyricsQueued && mixClock >= phase && mixClock < mix.DurationSec - phase &&
            (!mixLyricsPrepared || !ReferenceEquals(mixPreparedLyrics, model.Lyrics))) {
            QueueMixLyrics(mix, phase);
        }
        if (!mixInfoLanded && grow >= MixScene.InfoLands) {
            mixInfoLanded = mixInfoSwapped = true;
            title.Text = model.Title; artist.Text = model.Artist;
            if (info != null) AnimateFade(info, true, true, 280, explicitStart: true);
            UpdateMiniProgress();
            ShowMiniProgress(true, 280);
        }
        if (!mixLyricsRevealed && mixLyricsPrepared && ReferenceEquals(mixPreparedLyrics, model.Lyrics)
            && grow >= MixScene.LyricsLand) {
            mixLyricsLanded = true;
            if (model.Lyrics is { Status: "synced" } && LyricsOn) {
                lyricsNeedSnap = true;
                PositionChanged(null, new(nameof(model.Position)));
                if (lyricsNeedSnap) FollowFullscreenLyrics(snap: true);
            }
            mixLyricsRevealed = true;
            if (lyricsHost != null) {
                lyricsHost.Opacity = 1;
                AnimateFade(lyricsHost, true, true, 320, explicitStart: true);
            }
        }
    }

    private void QueueMixLyrics(MixStart mix, double phase)
    {
        // Build the lyric tree outside Rendering at low priority, only while the pair is still resting.
        int own = mixGeneration;
        mixLyricsQueued = DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () => {
            if (own != mixGeneration || !ReferenceEquals(mixScene, mix)) return;
            mixLyricsQueued = false;
            try {
                if (released || mixClock >= mix.DurationSec - phase || model.SelectionGeneration != mix.Generation ||
                    model.Current?.Entry.QueueId != mix.Incoming.Entry.QueueId || model.Error.Length > 0) return;
                if (lyricsHost != null) {
                    ElementCompositionPreview.GetElementVisual(lyricsHost).StopAnimation("Opacity");
                    lyricsHost.Opacity = 0;
                }
                // Open HoldingLyrics only for this build.
                mixLyricsLanded = true;
                try { BuildLyrics(); }
                finally { mixLyricsLanded = false; }
                mixPreparedLyrics = model.Lyrics;
                mixLyricsPrepared = true;
            } catch (Exception error) { AbortMixVisuals("lyrics", error); }
        });
    }

    /// <summary>The compact mini progress belongs to the song under the slot: it steps aside while the pair is out.</summary>
    private void ShowMiniProgress(bool show, int durationMs = 200)
    {
        if (pictureMiniView == null) return;
        pictureMiniView.OpacityTransition = durationMs > 0 && PictureMotion ? new ScalarTransition { Duration = TimeSpan.FromMilliseconds(durationMs) } : null;
        pictureMiniView.Opacity = show ? 1 : 0;
    }

    private (MixScene.Box Slot, MixScene.Box Stage) MixPlaceNow() => (
        new(presentationArtBounds.X, presentationArtBounds.Y, presentationArtBounds.Width, presentationArtBounds.Height),
        new(presentationStageBounds.X, presentationStageBounds.Y, presentationStageBounds.Width, presentationStageBounds.Height));

    private MixScene.State Frame(double elapsed, double duration) =>
        MixScene.FrameFor(mixArrangement, portrait: false, elapsed, duration, mixPlace.Slot, mixPlace.Stage, pictureRoot?.ActualWidth ?? 0);

    private void MixFrame(object? sender, object args)
    {
        try {
            if (mixHandoff is { } handoff) {
                if (args is RenderingEventArgs) mixRenderedAt = Stopwatch.GetTimestamp();
                handoff();
            } else RenderMixFrame(args);
        } catch (Exception error) {
            AbortMixVisuals(mixHandoff == null ? "frame" : "handoff", error);
        }
    }

    private void RenderMixFrame(object args)
    {
        if (mixScene is not { } mix || pictureRoot == null) { CompositionTarget.Rendering -= MixFrame; return; }
        if (released || !Full || !Visible || VideoStageOn) { CancelMix(immediate: true); return; }
        // Scenes turned on or effects turned off mid-mix: hand over to the plain picture.
        if (ScenesOn || !PictureMotion) { FinishMix(abrupt: true); return; }
        bool live = model.Engine.TryGetTransitionProgress(mix.Generation, out double progress);
        if (live) mixSeen = true;
        else if (!mixSeen && (Stopwatch.GetTimestamp() - mixStarted) * 1000 < MixStartGraceMilliseconds * Stopwatch.Frequency) progress = 0;
        else { FinishMix(abrupt: true); return; }
        // A skip: the selection was promoted before the first frame, so it is checked from the start.
        if (model.SelectionGeneration != mix.Generation) { FinishMix(abrupt: true); return; }

        // Idle (compact) mode or a resize moves the slot and the stage: glide with them instead of jumping.
        var target = MixPlaceNow();
        long now = Stopwatch.GetTimestamp();
        if (target != mixPlaceTo) { mixPlaceFrom = mixPlace; mixPlaceTo = target; mixPlaceMoveStarted = now; }
        if (mixPlaceMoveStarted != 0) {
            double raw = Math.Clamp((now - mixPlaceMoveStarted) * 1000.0 / (Immersive.CompactMilliseconds * (double)Stopwatch.Frequency), 0, 1), t = raw * raw * (3 - 2 * raw);
            MixScene.Box Glide(MixScene.Box a, MixScene.Box b) => new(a.X + (b.X - a.X) * t, a.Y + (b.Y - a.Y) * t, a.Width + (b.Width - a.Width) * t, a.Height + (b.Height - a.Height) * t);
            mixPlace = (Glide(mixPlaceFrom.Slot, mixPlaceTo.Slot), Glide(mixPlaceFrom.Stage, mixPlaceTo.Stage));
            if (raw >= 1) mixPlaceMoveStarted = 0;
        }
        if (args is RenderingEventArgs) mixRenderedAt = now;
        if (mixFirstFrameAt == 0) mixFirstFrameAt = now;
        if (mixMotionFading) {
            double fade = Stopwatch.GetElapsedTime(mixFirstFrameAt, now).TotalMilliseconds / MixMotionMilliseconds;
            if (fade < 1) {
                if (mixOut != null) mixOut.Opacity = fade;
                return;
            }
            HideMixBase();
        }
        double frameTime = args is RenderingEventArgs rendering ? rendering.RenderingTime.TotalSeconds : now / (double)Stopwatch.Frequency;
        // Honour power-saving 24 FPS mode (Force24 or another fullscreen app) while running at native 60..X Hz otherwise.
        double targetFps = EffectiveMixTargetFps();
        if (mixClocked && targetFps > 0 && targetFps < mixDisplayHz - 1 && progress < 1 && frameTime - mixLastFrame < 1.0 / targetFps - 0.001) return;
        // A switch between the compositor clock and the QA pump has no meaningful interval.
        if (mixClocked && mixFrameCount < mixFrameIntervals.Length && frameTime - mixLastFrame is > 0 and < 1) mixFrameIntervals[mixFrameCount++] = frameTime - mixLastFrame;
        // Bass envelope, with the ambient shader's attack and release, for the louder cover's pulse.
        double dt = mixClocked ? Math.Clamp(frameTime - mixLastFrame, 0.001, 0.05) : 0.016;
        double bass = model.Engine.Playing ? model.Engine.Analyzer.At(model.Engine.Position).Bass : 0;
        mixBass += (bass - mixBass) * (1 - Math.Exp(-dt / (bass > mixBass ? 0.06 : 0.26)));
        PlaceMix(Frame(AdvanceMixClock(live, progress, mix.DurationSec, frameTime), mix.DurationSec));
        StepMixInfo(mix, now);
        // The mix ended: finish once the frame clock has caught up, so the incoming cover lands on the slot smoothly.
        if (live && progress >= 1 && mixClock >= mix.DurationSec && mixPlaceMoveStarted == 0) FinishMix(abrupt: false);
    }

    /// <summary>
    /// Seconds into the mix for this frame. Between two mixer reports the clock extrapolates by frame time (never more
    /// than <see cref="MixClockMaxLead"/> past the last report). StepClock allows another 50 ms of visual lead.
    /// </summary>
    private double AdvanceMixClock(bool live, double progress, double duration, double frameTime)
    {
        double dt = mixClocked ? frameTime - mixLastFrame : 0;
        mixLastFrame = frameTime;
        if (!live) return mixClock = 0;
        double reported = Math.Clamp(progress, 0, 1) * duration;
        if (!mixClocked || reported != mixReported) { mixReported = reported; mixReportedAt = frameTime; }
        double estimate = mixReported + Math.Clamp(frameTime - mixReportedAt, 0, MixClockMaxLead);
        mixClock = MixScene.StepClock(mixClocked ? mixClock : null, estimate, duration, dt);
        mixClocked = true;
        return mixClock;
    }

    /// <summary>
    /// Places the covers, captions and crossfader through composition-backed Translation, Scale and Opacity: each
    /// cover keeps the slot's size, so a frame never runs layout or rescales the bitmap; captions and the bridge are
    /// only resized when the pair itself changes size (a resize or the compact glide).
    /// </summary>
    private void PlaceMix(MixScene.State state)
    {
        mixBeams?.SetIntensity(state.Beams);
        double baseWidth = Math.Max(1, mixPlace.Slot.Width), baseHeight = Math.Max(1, mixPlace.Slot.Height);
        // The louder deck's cover pulses a little with the bass; the pulse fades out with the beams, so it lands exactly.
        double pulse = MixScene.PulseScale * Math.Clamp(mixBass, 0, 1) * state.Beams;
        void Place(Border? cover, MixScene.Box box, double opacity, double gain)
        {
            if (cover == null) return;
            if (cover.Width != baseWidth || cover.Height != baseHeight) {
                cover.Width = baseWidth; cover.Height = baseHeight;
                Canvas.SetLeft(cover, 0); Canvas.SetTop(cover, 0);
            }
            if (pulse > 0) box = box.Scaled(1 + pulse * gain);
            cover.Translation = new System.Numerics.Vector3((float)box.X, (float)box.Y, 0);
            cover.Scale = new System.Numerics.Vector3((float)(box.Width / baseWidth), (float)(box.Height / baseHeight), 1);
            cover.Opacity = opacity;
        }
        Place(mixOut, state.Outgoing, state.OutgoingOpacity, state.OutgoingGain);
        Place(mixIn, state.Incoming, state.IncomingOpacity, state.IncomingGain);

        bool incomingInFront = MixScene.IncomingInFront(mixArrangement, state.OutgoingGain, state.IncomingGain);
        // Both covers stay below the captions and the other overlay children.
        Canvas.SetZIndex(mixOut!, incomingInFront ? -2 : -1);
        Canvas.SetZIndex(mixIn!, incomingInFront ? -1 : -2);

        var layout = MixScene.Arrange(mixArrangement, portrait: false, mixPlace.Stage, pictureRoot?.ActualWidth ?? 0);
        if (mixLayout != layout) {
            SizeMixExtras(layout);
            mixLayout = layout;
        }
        mixOutCaption!.Opacity = state.Captions * (0.65 + 0.35 * state.OutgoingGain);
        mixInCaption!.Opacity = state.Captions * (0.65 + 0.35 * state.IncomingGain);
        mixBridge!.Opacity = state.Captions;
        mixKnob!.Translation = new System.Numerics.Vector3((float)(state.Fader * Math.Max(0, mixBridge.Width - MixCapWidth)), 0, 0);
    }

    private void SizeMixExtras(MixScene.Layout layout)
    {
        static void Position(Grid element, MixScene.Box box)
        {
            element.Width = box.Width;
            element.Height = box.Height;
            element.Translation = new System.Numerics.Vector3((float)box.X, (float)box.Y, 0);
        }
        void Caption(Grid caption, TextBlock role, TextBlock song, TextBlock performer, MixScene.Box box, MixScene.CaptionAlign align)
        {
            Position(caption, box);
            role.TextAlignment = song.TextAlignment = performer.TextAlignment = align switch {
                MixScene.CaptionAlign.Start => TextAlignment.Left,
                MixScene.CaptionAlign.End => TextAlignment.Right,
                _ => TextAlignment.Center
            };
            role.Visibility = layout.ShowRoles ? Visibility.Visible : Visibility.Collapsed;
            song.MaxLines = layout.ShowRoles ? 2 : 1;
            song.TextWrapping = layout.ShowRoles ? TextWrapping.Wrap : TextWrapping.NoWrap;
        }
        Caption(mixOutCaption!, mixOutRole!, mixOutTitle!, mixOutArtist!, layout.LeftCaption, layout.LeftCaptionAlign);
        Caption(mixInCaption!, mixInRole!, mixInTitle!, mixInArtist!, layout.RightCaption, layout.RightCaptionAlign);

        // Keep breathing room beside the pair. The wider layouts use the entire rail and a shorter cap.
        var bridge = layout.Bridge;
        double inset = mixArrangement == MixScene.Arrangement.Pair ? 16 : 0;
        double width = Math.Max(0, bridge.Width - 2 * inset);
        Position(mixBridge!, new(bridge.X + inset, bridge.Y, width, bridge.Height));
        bool tight = bridge.Height < 112;
        bool tall = bridge.Height >= 172;
        mixBridgeContent!.Spacing = tall ? 9 : tight ? 1 : 3;
        mixTrack!.Height = tall ? MixCapHeight : tight ? 20 : 24;
        mixLabel!.FontSize = tight ? 12 : 13;
        mixFigureNote!.FontSize = tight ? 12 : 15;
        double maxSize = tall ? 44 : tight ? 19 : 28;
        mixFigure!.FontSize = Math.Round(Math.Clamp(width / (0.6 * Math.Max(4, mixFigureChars)), 18, maxSize));
    }

    /// <summary>
    /// QA only: an occluded window gets no compositor frames, so the check drives the scene from its own polling loop
    /// when none arrived for 100 ms. Pacing measured that way is not the monitor's and is reported as such.
    /// </summary>
    internal bool PumpMixIfStalled()
    {
        if ((Stopwatch.GetTimestamp() - mixRenderedAt) * 1000 < 100 * Stopwatch.Frequency) return mixPumped;
        if (mixScene == null && mixHandoff == null) return mixPumped;
        mixPumped = true;
        MixFrame(this, EventArgs.Empty);
        return true;
    }

    private double EffectiveMixTargetFps() => TargetFps > 0 ? TargetFps : mixDisplayHz;

    /// <summary>Median, 95th percentile and worst interval between scene frames, in milliseconds (QA).</summary>
    internal (int Frames, double MedianMs, double P95Ms, double MaxMs) MixFramePacing()
    {
        var p = MixScene.SummarizePacing(mixFrameIntervals.AsSpan(0, mixFrameCount), EffectiveMixTargetFps());
        return (p.Frames, p.MedianMs, p.P95Ms, p.MaxMs);
    }

    /// <summary>Records scene frame pacing in native.jsonl off the UI thread so production FPS can be inspected.</summary>
    private void LogMixFps(string end)
    {
        if (mixFrameCount <= 0) return;
        double hz = mixDisplayHz, target = EffectiveMixTargetFps();
        var pacing = MixScene.SummarizePacing(mixFrameIntervals.AsSpan(0, mixFrameCount), target);
        double elapsedMs = mixFirstFrameAt != 0 ? Stopwatch.GetElapsedTime(mixFirstFrameAt).TotalMilliseconds : 0;
        string mode = mixModeName;
        bool pumped = mixPumped;
        string outcome = FormattableString.Invariant(
            $"mode={mode} end={end} hz={hz:0.##} target={target:0.##} frames={pacing.Frames} fps={pacing.ActualFps:0.0} medianMs={pacing.MedianMs:0.00} p95Ms={pacing.P95Ms:0.00} maxMs={pacing.MaxMs:0.00} drops={pacing.Drops} pumped={(pumped ? 1 : 0)}");
        ThreadPool.QueueUserWorkItem(_ => { try { SessionLog.Write("mix.fps", outcome, elapsedMs: Math.Round(elapsedMs, 1)); } catch { } });
    }

    private void HideMixExtras()
    {
        foreach (var element in new FrameworkElement?[] { mixOutCaption, mixInCaption, mixBridge })
            if (element != null) { element.Visibility = Visibility.Collapsed; element.Opacity = 0; }
    }

    private void FinishMix(bool abrupt)
    {
        if (mixScene is not { } mix) return;
        if (mixMotionFading) HideMixBase();
        bool landed = !abrupt && model.Current?.Entry.QueueId == mix.Incoming.Entry.QueueId && model.Error.Length == 0;
        LogMixFps(landed ? "landed" : "abrupt");
        // Keep the same rendering subscription until the decoded base has been presented.
        if (landed) BeginMixHandoff(mix, mixGeneration);
        else CompositionTarget.Rendering -= MixFrame;
        mixScene = null;
        bool motion = PictureMotion;
        mixBeams?.Finish(abrupt && motion ? MixReturnMilliseconds : 0);
        HideMixExtras();
        ElementCompositionPreview.GetElementVisual(artworkFrame).StopAnimation("Opacity");
        if (mixOut != null) mixOut.Visibility = Visibility.Collapsed;
        // The swap may still be waiting for its fade: the picture shows the song that is current now.
        if (!released) { title.Text = model.Title; artist.Text = model.Artist; }
        if (!mixInfoLanded || !landed) ShowMiniProgress(true, motion ? MixReturnMilliseconds : 0);
        if (lyricsHost != null && !mixLyricsRevealed) lyricsHost.Opacity = 1;
        if (landed) {
            // MixFrame has already placed Frame(d, d). Never expose the previous bitmap during decode.
            artwork.Source = null;
            SyncPicture();
            if (DecodedMixCover(mix) is { } bitmap) {
                artwork.Source = bitmap;
                MotionUi.SetOpacity(artwork, 1f, durationMs: 0, requireRich: false);
            }
            artworkFrame.Opacity = 1;
            // Usually both came back while the cover was growing (StepMixInfo); a frame-starved landing does it here.
            if (info != null && !mixInfoLanded) AnimateFade(info, true, true, 240, explicitStart: true);
            if (!mixLyricsRevealed || !ReferenceEquals(mixPreparedLyrics, model.Lyrics)) {
                BuildLyrics();
                if (lyricsHost != null) AnimateFade(lyricsHost, true, true, explicitStart: true);
            }
        } else {
            // Paused, skipped or cut short: the slot is already empty, so the current song simply fades in.
            if (mixIn != null) mixIn.Visibility = Visibility.Collapsed;
            CancelSceneFade(); SyncPicture();
            artworkFrame.Opacity = 1;
            AnimateFade(artworkFrame, true, motion, MixReturnMilliseconds, explicitStart: true);
            if (info != null) AnimateFade(info, true, motion, MixReturnMilliseconds, explicitStart: !mixInfoLanded);
            BuildLyrics();
            if (lyricsHost != null) AnimateFade(lyricsHost, true, motion, MixReturnMilliseconds, explicitStart: !mixLyricsRevealed);
        }
        QueuePresentation();
        UpdatePicture();
    }

    private BitmapSource? DecodedMixCover(MixStart mix) =>
        mixCover is { } cached && cached.QueueId == mix.Incoming.Entry.QueueId && cached.Artwork == mix.Incoming.Artwork &&
        mixInImage?.Source is BitmapSource { PixelWidth: > 0 } bitmap ? bitmap : null;

    private void BeginMixHandoff(MixStart mix, int own)
    {
        // Keep the opaque copy through a complete render of the decoded base (or its no-art placeholder).
        ImageSource? presented = null;
        bool ready = false;
        mixBaseFailed = (_, _) => {
            try {
                if (own == mixGeneration && model.SelectionGeneration == mix.Generation &&
                    artwork.Source is BitmapSource { PixelWidth: 0 }) artwork.Source = null;
            } catch (Exception error) { AbortMixVisuals("image-failed", error); }
        };
        mixHandoff = () => {
            if (own != mixGeneration) return;
            if (released || model.SelectionGeneration != mix.Generation || model.Current?.Entry.QueueId != mix.Incoming.Entry.QueueId) {
                EndMixHandoff();
                return;
            }
            var target = MixPlaceNow();
            if (target != mixPlace) {
                mixPlace = target;
                PlaceMix(Frame(mix.DurationSec, mix.DurationSec));
            }
            if (artwork.Source == null && DecodedMixCover(mix) is { } decoded) artwork.Source = decoded;
            if (artwork.Source is BitmapSource { PixelWidth: > 0 } || (artwork.Source == null && !model.ArtworkPending)) {
                if (ready && ReferenceEquals(presented, artwork.Source)) { EndMixHandoff(); return; }
                MotionUi.SetOpacity(artwork, 1f, durationMs: 0, requireRich: false);
                presented = artwork.Source;
                ready = true;
            } else ready = false;
        };
        artwork.ImageFailed += mixBaseFailed;
        // A missing ImageFailed or a suspended compositor must not keep the copy alive indefinitely.
        ScheduleMixHandoffEnd(MixHandoffMilliseconds, () => {
            bool sameSong = !released && model.SelectionGeneration == mix.Generation &&
                model.Current?.Entry.QueueId == mix.Incoming.Entry.QueueId;
            EndMixHandoff(fade: sameSong && !(ready && ReferenceEquals(presented, artwork.Source)));
        });
    }

    private void ScheduleMixHandoffEnd(int milliseconds, Action finish)
    {
        int own = mixGeneration;
        var timer = mixHandoffTimer = DispatcherQueue.CreateTimer();
        timer.IsRepeating = false;
        timer.Interval = TimeSpan.FromMilliseconds(milliseconds);
        mixHandoffEnd = () => { if (own == mixGeneration) finish(); };
        timer.Tick += OnMixHandoffTimeout;
        timer.Start();
    }

    private void OnMixHandoffTimeout(Microsoft.UI.Dispatching.DispatcherQueueTimer sender, object args)
    {
        if (sender != mixHandoffTimer) return;
        try { mixHandoffEnd?.Invoke(); }
        catch (Exception error) { AbortMixVisuals("handoff-timeout", error); }
    }

    private void EndMixHandoff(bool fade = false)
    {
        if (mixHandoff == null && mixHandoffTimer == null) return;
        if (mixHandoffTimer != null) {
            mixHandoffTimer.Stop();
            mixHandoffTimer.Tick -= OnMixHandoffTimeout;
            mixHandoffTimer = null;
        }
        mixHandoffEnd = null;
        mixHandoff = null;
        CompositionTarget.Rendering -= MixFrame;
        if (mixBaseFailed != null) artwork.ImageFailed -= mixBaseFailed;
        mixBaseFailed = null;
        if (mixIn == null) return;
        if (fade && PictureMotion) {
            mixIn.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(MixCopyFadeMilliseconds) };
            mixIn.Opacity = 0;
            ScheduleMixHandoffEnd(MixCopyFadeMilliseconds, () => EndMixHandoff());
        } else {
            mixIn.Visibility = Visibility.Collapsed;
            mixIn.OpacityTransition = null;
        }
    }

    /// <summary>Drops the scene without animation (window hidden or closing, video stage, a new mix).</summary>
    private void CancelMix(bool immediate, bool restore = false)
    {
        mixGeneration++;
        bool reset = restore || mixScene != null;
        try {
            EndMixHandoff();
            mixBeams?.Hide();
            if (!reset) return;
            if (mixScene != null) LogMixFps("cancelled");
            CompositionTarget.Rendering -= MixFrame;
            mixScene = null;
            if (mixMotionFading) HideMixBase();
            mixCoverGeneration++;
            mixCoverLoading = null;
            HideMixExtras();
            ShowMiniProgress(true, 0);
            foreach (var cover in new[] { mixOut, mixIn }) if (cover != null) { cover.OpacityTransition = null; cover.Visibility = Visibility.Collapsed; cover.Opacity = 1; }
        } finally {
            if (reset) RestoreMixBase();
        }
        if (!released) { title.Text = model.Title; artist.Text = model.Artist; }
        // Lyrics that arrived during the mix were held back; hidden windows mark them stale for the next show.
        if (!released) BuildLyrics();
    }

    private void RestoreMixBase()
    {
        foreach (var element in new FrameworkElement?[] { artworkFrame, info, lyricsHost }) {
            if (element == null) continue;
            var visual = ElementCompositionPreview.GetElementVisual(element);
            visual.StopAnimation("Opacity"); visual.StopAnimation("Translation.Y");
            element.Opacity = 1; element.Translation = System.Numerics.Vector3.Zero;
        }
    }
}
