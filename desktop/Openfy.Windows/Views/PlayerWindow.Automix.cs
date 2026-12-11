using System.Diagnostics;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;
using Openfy.Windows.Graphics;
using Openfy.Windows.ViewModels;

namespace Openfy.Windows.Views;

/// <summary>
/// Big Picture two-cover scene while AutoMix/Crossfade mixes two songs (Windows only for now): the outgoing cover
/// shrinks to the left, the incoming one arrives from the right, both rest in the cover slot over light beams, then
/// the incoming one grows back to the full slot. Paced by the mixer's rendered progress, so it lasts what the mix lasts.
/// </summary>
public sealed partial class PlayerWindow
{
    // The mixer publishes its generation on its next render pass; until then the scene waits at t = 0.
    private const int MixStartGraceMilliseconds = 750;
    private const int MixHandoffMilliseconds = 200;

    private Border? mixOut, mixIn;
    private Image? mixOutImage, mixInImage;
    private MixBeams? mixBeams;
    private MixStart? mixScene;
    private bool mixSeen;
    private long mixStarted;
    private (string QueueId, string? Artwork, string Path)? mixCover;
    private (string QueueId, string? Artwork)? mixCoverFailed;
    private string? mixCoverLoading;
    private int mixCoverGeneration, mixInfoGeneration;
    private MixScene.Box mixSlot, mixSlotFrom, mixSlotTo;
    private long mixSlotMoveStarted;
    // The mixer reports progress once per audio block (about 20 times a second with the 100 ms WASAPI buffer):
    // the scene runs on its own frame clock and only leans on those reports, so it moves at the monitor's rate.
    private const double MixClockPull = 0.15, MixClockMaxLead = 0.1, MixClockResync = 0.25;
    private double mixClock, mixReported, mixReportedAt, mixLastFrame;
    private bool mixClocked;

    private void InitializeAutomix(Grid root)
    {
        (mixOut, mixOutImage) = MixCover();
        (mixIn, mixInImage) = MixCover();
        pictureOverlay!.Children.Insert(0, mixIn);
        pictureOverlay.Children.Insert(0, mixOut);
        mixBeams = new MixBeams();
        // Above the ambient SwapChainPanel, below every piece of content.
        int background = -1;
        for (int i = 0; i < root.Children.Count; i++) if (root.Children[i] is SwapChainPanel) { background = i; break; }
        root.Children.Insert(background + 1, mixBeams.Host);
        model.MixStarting += OnMixStarting; model.AudioEffectsChanged += PictureEffectsChanged;
        Ui.OnRelease(root, () => {
            CancelMix(immediate: true);
            // A handoff fade may still be running after the scene ended: never release a cover mid-transition.
            foreach (var cover in new[] { mixOut, mixIn }) if (cover != null) { cover.OpacityTransition = null; cover.Visibility = Visibility.Collapsed; }
            model.MixStarting -= OnMixStarting; model.AudioEffectsChanged -= PictureEffectsChanged;
            mixBeams?.Dispose(); mixBeams = null;
        });
    }

    private static (Border Frame, Image Image) MixCover()
    {
        var image = new Image { Stretch = Stretch.UniformToFill };
        var frame = new Border { CornerRadius = new(8), Background = Ui.Brush("#FFFFFF12"), Child = image, Visibility = Visibility.Collapsed, IsHitTestVisible = false };
        return (frame, image);
    }

    /// <summary>A transition mode change shows or retires the "A continuación" card at once.</summary>
    private void PictureEffectsChanged() { if (Full && pictureRoot != null && Visible) UpdatePicture(); }

    /// <summary>Loads the next cover silently during the last seconds, so the mix never starts on an empty slot.</summary>
    private void PrefetchMixCover(SongRow next)
    {
        if (mixInImage == null || mixScene != null || next.Artwork == null) return;
        string queueId = next.Entry.QueueId;
        if (mixCover is { } cached && cached.QueueId == queueId && cached.Artwork == next.Artwork || mixCoverLoading == queueId) return;
        if (mixCoverFailed is { } failed && failed.QueueId == queueId && failed.Artwork == next.Artwork) return;
        _ = LoadMixCoverAsync(next, ++mixCoverGeneration);
    }

    private async Task LoadMixCoverAsync(SongRow row, int own)
    {
        mixCoverLoading = row.Entry.QueueId;
        try {
            var result = await model.Artwork.GetAsync(row.Artwork!, 1024);
            if (released || own != mixCoverGeneration || mixInImage == null) return;
            mixCover = (row.Entry.QueueId, row.Artwork, result.Path);
            if (mixScene == null || mixScene.Incoming.Entry.QueueId == row.Entry.QueueId)
                Ui.Cover(mixInImage, result.Path, 1024, 1024, result.Width, result.Height);
        } catch { if (own == mixCoverGeneration) mixCoverFailed = (row.Entry.QueueId, row.Artwork); /* The slot keeps its placeholder, like the card's cover. */ }
        finally { if (own == mixCoverGeneration) mixCoverLoading = null; }
    }

    private void OnMixStarting(MixStart mix)
    {
        if (!Full || pictureRoot == null || released || !Visible || VideoStageOn || ScenesOn || !PictureMotion
            || !MixScene.Presents(mix.DurationSec) || mixOut == null || mixIn == null || mixOutImage == null || mixInImage == null) return;
        if (mixScene != null) CancelMix(immediate: true);
        if (previewSong != null || promoting) CancelPreview(immediate: true);
        CancelSceneFade();
        UpdatePresentation();
        mixSlot = mixSlotFrom = mixSlotTo = SlotBox();
        mixScene = mix; mixSeen = false; mixStarted = Stopwatch.GetTimestamp(); mixSlotMoveStarted = 0;
        mixClock = 0; mixClocked = false;

        mixOutImage.Source = artwork.Source;
        string queueId = mix.Incoming.Entry.QueueId;
        if (mixCover is not { } cached || cached.QueueId != queueId || cached.Artwork != mix.Incoming.Artwork) {
            mixInImage.Source = null;
            if (mix.Incoming.Artwork != null && mixCoverLoading != queueId) _ = LoadMixCoverAsync(mix.Incoming, ++mixCoverGeneration);
        }
        foreach (var cover in new[] { mixOut, mixIn }) { cover.OpacityTransition = null; cover.Opacity = 1; cover.Visibility = Visibility.Visible; }
        PlaceMix(MixScene.Frame(0, mix.DurationSec, mixSlot, pictureRoot.ActualWidth));

        ElementCompositionPreview.GetElementVisual(artworkFrame).StopAnimation("Opacity");
        artworkFrame.Opacity = 0;
        if (lyricsHost != null) AnimateFade(lyricsHost, false, true);
        _ = SwapMixInfoAsync(mix.Incoming, ++mixInfoGeneration);
        mixBeams?.Show();
        CompositionTarget.Rendering += MixFrame;
    }

    /// <summary>Title and artist cross-fade to the incoming song as the mix begins, as the audio already promoted it.</summary>
    private async Task SwapMixInfoAsync(SongRow incoming, int own)
    {
        if (info != null) AnimateFade(info, false, true, 160);
        await Task.Delay(160);
        if (released || own != mixInfoGeneration) return;
        title.Text = incoming.Title; artist.Text = incoming.Artist;
        if (info != null) AnimateFade(info, true, true, 240, explicitStart: true);
    }

    private MixScene.Box SlotBox() => new(presentationArtBounds.X, presentationArtBounds.Y, presentationArtBounds.Width, presentationArtBounds.Height);

    private void MixFrame(object? sender, object args)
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

        // Idle (compact) mode or a resize moves the slot: glide with it instead of jumping.
        var target = SlotBox();
        long now = Stopwatch.GetTimestamp();
        if (target != mixSlotTo) { mixSlotFrom = mixSlot; mixSlotTo = target; mixSlotMoveStarted = now; }
        if (mixSlotMoveStarted != 0) {
            double raw = Math.Clamp((now - mixSlotMoveStarted) * 1000.0 / (Immersive.CompactMilliseconds * (double)Stopwatch.Frequency), 0, 1), t = raw * raw * (3 - 2 * raw);
            double Mix(double a, double b) => a + (b - a) * t;
            mixSlot = new(Mix(mixSlotFrom.X, mixSlotTo.X), Mix(mixSlotFrom.Y, mixSlotTo.Y), Mix(mixSlotFrom.Width, mixSlotTo.Width), Mix(mixSlotFrom.Height, mixSlotTo.Height));
            if (raw >= 1) mixSlotMoveStarted = 0;
        }
        double frameTime = args is RenderingEventArgs rendering ? rendering.RenderingTime.TotalSeconds : now / (double)Stopwatch.Frequency;
        PlaceMix(MixScene.Frame(AdvanceMixClock(live, progress, mix.DurationSec, frameTime), mix.DurationSec, mixSlot, pictureRoot.ActualWidth));
        // The mix ended: finish once the frame clock has caught up, so the incoming cover lands on the slot smoothly.
        if (live && progress >= 1 && mixClock >= mix.DurationSec) FinishMix(abrupt: false);
    }

    /// <summary>
    /// Seconds into the mix for this frame. Between two mixer reports the clock extrapolates by frame time (never more
    /// than <see cref="MixClockMaxLead"/> past the last report, so a stall holds it), and eases toward that estimate.
    /// </summary>
    private double AdvanceMixClock(bool live, double progress, double duration, double frameTime)
    {
        double dt = mixClocked ? Math.Clamp(frameTime - mixLastFrame, 0, 0.1) : 0;
        mixLastFrame = frameTime;
        if (!live) return mixClock = 0;
        double reported = Math.Clamp(progress, 0, 1) * duration;
        if (!mixClocked || reported != mixReported) { mixReported = reported; mixReportedAt = frameTime; }
        double estimate = mixReported + Math.Min(frameTime - mixReportedAt, MixClockMaxLead);
        if (!mixClocked) { mixClocked = true; mixClock = estimate; }
        // Reported end: catch up at three times real speed (at most ~0.1 s for the largest lag) instead of jumping.
        else if (reported >= duration) mixClock += Math.Max(3 * dt, 0.001);
        else {
            mixClock += dt;
            double error = estimate - mixClock;
            mixClock = Math.Abs(error) > MixClockResync ? estimate : mixClock + error * MixClockPull;
        }
        return mixClock = Math.Clamp(mixClock, 0, duration);
    }

    /// <summary>
    /// Places both covers through composition-backed Translation, Scale and Opacity: each keeps the slot's size, so a
    /// frame never runs layout or rescales the bitmap, and the scene keeps up with high refresh rates.
    /// </summary>
    private void PlaceMix(MixScene.State state)
    {
        double baseWidth = Math.Max(1, mixSlot.Width), baseHeight = Math.Max(1, mixSlot.Height);
        void Place(Border? cover, MixScene.Box box, double opacity)
        {
            if (cover == null) return;
            if (cover.Width != baseWidth || cover.Height != baseHeight) {
                cover.Width = baseWidth; cover.Height = baseHeight;
                Canvas.SetLeft(cover, 0); Canvas.SetTop(cover, 0);
            }
            cover.Translation = new System.Numerics.Vector3((float)box.X, (float)box.Y, 0);
            cover.Scale = new System.Numerics.Vector3((float)(box.Width / baseWidth), (float)(box.Height / baseHeight), 1);
            cover.Opacity = opacity;
        }
        Place(mixOut, state.Outgoing, state.OutgoingOpacity);
        Place(mixIn, state.Incoming, state.IncomingOpacity);
    }

    private void FinishMix(bool abrupt)
    {
        if (mixScene is not { } mix) return;
        CompositionTarget.Rendering -= MixFrame;
        mixScene = null; mixInfoGeneration++;
        mixBeams?.Hide();
        ElementCompositionPreview.GetElementVisual(artworkFrame).StopAnimation("Opacity");
        bool landed = !abrupt && model.Current?.Entry.QueueId == mix.Incoming.Entry.QueueId && model.Error.Length == 0;
        if (mixOut != null) mixOut.Visibility = Visibility.Collapsed;
        if (landed) {
            // The incoming cover rests exactly on the slot: the real artwork takes over under it.
            SyncPicture();
            // Reuse the incoming cover already decoded: a fresh decode of model.Cover could show the old bitmap for a frame.
            if (mixInImage?.Source != null && mixCover?.QueueId == mix.Incoming.Entry.QueueId)
            {
                artwork.Source = mixInImage.Source;
                // SyncPicture's Ui.Cover may have parked the artwork visual at opacity 0 waiting for ImageOpened
                // of its own still-decoding bitmap; this already-decoded reuse may never raise that event again,
                // which would leave the placeholder showing for the whole song. Restore opacity explicitly.
                MotionUi.SetOpacity(artwork, 1f, durationMs: 0, requireRich: false);
            }
            artworkFrame.Opacity = 1;
            if (mixIn != null) {
                // The frame clock trails the last report by a few milliseconds: land exactly on the slot first.
                PlaceMix(MixScene.Frame(mix.DurationSec, mix.DurationSec, mixSlot, pictureRoot?.ActualWidth ?? 0));
                var cover = mixIn;
                cover.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(MixHandoffMilliseconds) };
                cover.Opacity = 0;
                _ = CollapseMixInAsync(cover);
            }
            if (info != null) AnimateFade(info, true, true, 240);
            BuildLyrics();
            if (lyricsHost != null) AnimateFade(lyricsHost, true, true, explicitStart: true);
        } else {
            // Paused, skipped or cut short: the slot is already empty, so the current song simply fades in.
            if (mixIn != null) mixIn.Visibility = Visibility.Collapsed;
            CancelSceneFade(); SyncPicture();
            artworkFrame.Opacity = 1;
            AnimateFade(artworkFrame, true, PictureMotion, 240, explicitStart: true);
            if (info != null) AnimateFade(info, true, PictureMotion, 240);
            BuildLyrics();
            if (lyricsHost != null) AnimateFade(lyricsHost, true, PictureMotion, 240, explicitStart: true);
        }
        QueuePresentation();
        UpdatePicture();
    }

    private async Task CollapseMixInAsync(Border cover)
    {
        await Task.Delay(MixHandoffMilliseconds + 40);
        if (released || mixScene != null) return;
        cover.Visibility = Visibility.Collapsed; cover.OpacityTransition = null; cover.Opacity = 1;
    }

    /// <summary>Drops the scene without animation (window hidden or closing, video stage, a new mix).</summary>
    private void CancelMix(bool immediate)
    {
        if (mixScene == null) return;
        CompositionTarget.Rendering -= MixFrame;
        mixScene = null; mixInfoGeneration++;
        mixBeams?.Hide(immediate);
        foreach (var cover in new[] { mixOut, mixIn }) if (cover != null) { cover.OpacityTransition = null; cover.Visibility = Visibility.Collapsed; cover.Opacity = 1; }
        foreach (var element in new FrameworkElement?[] { artworkFrame, info, lyricsHost }) {
            if (element == null) continue;
            var visual = ElementCompositionPreview.GetElementVisual(element);
            visual.StopAnimation("Opacity"); visual.StopAnimation("Translation.Y");
            element.Opacity = 1; element.Translation = System.Numerics.Vector3.Zero;
        }
        // Lyrics that arrived during the mix were held back; hidden windows mark them stale for the next show.
        if (!released) BuildLyrics();
    }
}
