using System.Diagnostics;
using System.Numerics;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Openfy.Core;
using Windows.Foundation;

namespace Openfy.Windows.Views;

public sealed partial class PlayerWindow
{
    private Grid? pictureArtworkSlot, pictureInfoSlot, pictureLyricsSlot;
    private Grid? pictureArtView, pictureInfoView, pictureLyricsView, pictureMiniView;
    private Canvas? picturePresentation;
    private (double Width, double Height, bool Idle, bool Card, string Layout)? presentationKey;
    private Rect presentationArtBounds, presentationLyricsBounds;
    // Free height for the AutoMix/Crossfade pair: under the header, above the dock (or the bottom edge when idle).
    private Rect presentationStageBounds;
    private Rect? presentationColumnBounds;
    private double pictureScale = 1;
    private double lyricsAnchorOffset;
    private bool presentationQueued, presentationPlaced;
    private long presentationAnimatingUntil;
    private bool lyricsAlignOnViewChanged, lyricsCorrectionQueued;

    private void InitializePresentation()
    {
        if (stage == null || pictureCapture == null || lyricsHost == null || info == null) return;
        picturePresentation = new Canvas(); pictureCapture.Children.Add(picturePresentation);
        (Grid Slot, Grid View) Separate(FrameworkElement child) {
            var slot = new Grid { IsHitTestVisible = false, HorizontalAlignment = child.HorizontalAlignment, VerticalAlignment = child.VerticalAlignment };
            stage.Children.Remove(child); stage.Children.Add(slot);
            child.Margin = new Thickness(0);
            var view = new Grid(); view.Children.Add(child); picturePresentation.Children.Add(view);
            return (slot, view);
        }
        (pictureArtworkSlot, pictureArtView) = Separate(artworkFrame);
        (pictureInfoSlot, pictureInfoView) = Separate(info);
        (pictureLyricsSlot, pictureLyricsView) = Separate(lyricsHost);
        lyricsScroll.ViewChanged += LyricsDepthChanged;
        QueuePresentation();
    }

    private void QueuePresentation()
    {
        if (picturePresentation == null || presentationQueued || released) return;
        presentationQueued = true;
        DispatcherQueue.TryEnqueue(() => {
            presentationQueued = false;
            if (released || pictureRoot == null) return;
            bool slide = layoutSlide && PictureMotion; layoutSlide = false;
            stage?.UpdateLayout(); presentationKey = null; UpdatePresentation(slide, slide ? Immersive.LayoutMilliseconds : Immersive.CompactMilliseconds);
        });
    }

    /// <summary>`duration`: the idle change (CompactMilliseconds) or the split ↔ cover slide when the lyrics column comes or goes (LayoutMilliseconds).</summary>
    private void UpdatePresentation(bool animate = false, int duration = Immersive.CompactMilliseconds)
    {
        if (pictureRoot == null || pictureArtworkSlot == null || pictureInfoSlot == null || pictureLyricsSlot == null || pictureArtView == null || pictureInfoView == null || pictureLyricsView == null || header == null || seekBlock == null || stage == null || info == null || lyricsHost == null || pictureArtworkSlot.ActualWidth <= 0) return;
        double width = pictureRoot.ActualWidth, height = pictureRoot.ActualHeight;
        var key = (width, height, pictureIdle, previewSong != null, layout);
        if (presentationKey == key) return;
        presentationKey = key;
        Rect Bounds(FrameworkElement child) { var p = child.TransformToVisual(pictureRoot).TransformPoint(default); return new(p.X, p.Y, child.ActualWidth, child.ActualHeight); }
        var art = Bounds(pictureArtworkSlot); var copy = Bounds(pictureInfoSlot); var lyrics = Bounds(pictureLyricsSlot); var head = Bounds(header); var content = Bounds(stage); var dock = Bounds(seekBlock);
        bool split = layout == Immersive.Split, cover = layout == Immersive.Cover;
        // The docked cover shares the split rows: same vertical placement and idle centring.
        bool column = split || cover;
        pictureScale = pictureIdle ? Math.Min(Immersive.CompactScale, Math.Max(1, (height - head.Bottom - 48) / Math.Max(1, art.Height + copy.Height + 62))) : 1;
        double scale = pictureScale, side = art.Width * scale;
        double x = Math.Max(content.Left, art.X - (side - art.Width) / 2);
        double group = side + (copy.Height + 62) * scale;
        double y = column && pictureIdle ? Math.Max(head.Bottom + 24, Math.Min(art.Y, (head.Bottom + 24 + height - 24 - group) / 2)) : art.Y;
        double infoY = column ? y + side + 22 * scale : copy.Y;
        bool motion = animate && PictureMotion;
        if (motion) presentationAnimatingUntil = Stopwatch.GetTimestamp() + duration * Stopwatch.Frequency / 1000;
        else if (!PictureMotion) presentationAnimatingUntil = 0;
        bool keepInFlight = PictureMotion && presentationPlaced && Stopwatch.GetTimestamp() < presentationAnimatingUntil;
        void Move(Grid view, double left, double top, double w, double h, bool animated = true) {
            view.Width = Math.Max(1, w); view.Height = Math.Max(1, h);
            if (!PictureMotion || !presentationPlaced || !animated) {
                view.ScaleTransition = null;
                view.TranslationTransition = null;
            } else if (motion) {
                view.ScaleTransition = new Vector3Transition { Duration = TimeSpan.FromMilliseconds(duration) };
                view.TranslationTransition = new Vector3Transition { Duration = TimeSpan.FromMilliseconds(duration) };
            } else if (!keepInFlight) {
                view.ScaleTransition = null;
                view.TranslationTransition = null;
            }
            view.Scale = new((float)scale, (float)scale, 1); view.Translation = new((float)left, (float)top, 0);
        }
        Move(pictureArtView, x, y, art.Width, art.Height);
        double infoX = column ? x : Math.Max(content.Left, copy.X - copy.Width * (scale - 1) / 2);
        double infoWidth = Math.Min(copy.Width, (content.Right - infoX) / scale);
        info.Width = infoWidth; Move(pictureInfoView, infoX, infoY, infoWidth, copy.Height);
        if (cover) {
            double colX = Math.Min(x, infoX);
            double colRight = Math.Max(x + side, infoX + infoWidth * scale);
            double colBottom = Math.Max(y + side, infoY + copy.Height * scale + 40 * scale);
            presentationColumnBounds = new Rect(colX, y, Math.Max(0, colRight - colX), Math.Max(0, colBottom - y));
        }
        else presentationColumnBounds = null;
        // The enlarged artwork keeps the full-size gap; the lyrics shift into the empty outer margin instead of narrowing.
        double gap = Math.Max(32, lyrics.X - art.Right);
        double left = split ? Math.Max(lyrics.X, x + side + gap) : lyrics.X;
        double right = split ? Math.Max(content.Right, Math.Min(width - Immersive.SideMargin, content.Right + left - lyrics.X)) : content.Right;
        double top = split ? y + side * Immersive.LyricsTop : Math.Max(lyrics.Top, infoY + copy.Height * scale + 48);
        // Docked above the controls or in the compact corner, the lyrics end 16 px before the card.
        double cardTop = previewSong != null ? CardTarget().Y - 16 : double.PositiveInfinity;
        double bottom = Math.Min(pictureIdle ? height - 24 : dock.Top - 20, cardTop);
        double lyricWidth = Math.Max(1, right - left), lyricHeight = Math.Max(48, bottom - top);
        presentationArtBounds = new(x, y, side, side);
        double stageTop = head.Bottom + 24, stageBottom = pictureIdle ? height - 24 : dock.Top - 20;
        presentationStageBounds = new(0, stageTop, width, Math.Max(1, stageBottom - stageTop));
        // Without a lyrics column the fading view keeps its last place. A column that has just appeared is placed
        // directly; its own fade (ShowLyricsPane) reveals it once the song has moved aside.
        if (!cover) {
            double viewport = lyricHeight / scale;
            double viewportWidth = lyricWidth / scale;
            double rightPadding = Math.Max(28, Math.Ceiling(viewportWidth * 0.04) + 12);
            // Keep the verse level with the centre of the cover when there is room below it.
            lyricsAnchorOffset = split ? Math.Min(y + side / 2 - top, lyricHeight / 2) / scale : viewport / 2;
            lyricsPanel.Padding = new Thickness(6, lyricsAnchorOffset, rightPadding, viewport - lyricsAnchorOffset);
            lyricsHost.Width = viewportWidth; lyricsHost.Height = viewport;
            Move(pictureLyricsView, left, top, viewportWidth, viewport, duration == Immersive.CompactMilliseconds);
            presentationLyricsBounds = new(left, top, lyricWidth, lyricHeight);
            pictureLyricsView.UpdateLayout();
            FollowFullscreenLyrics(snap: true);
            UpdateLyricsDepth();
        }
        else presentationLyricsBounds = Rect.Empty;
        if (miniProgress != null) {
            miniProgress.Width = infoWidth;
            if (pictureMiniView != null) Move(pictureMiniView, infoX, infoY + copy.Height * scale + 12 * scale, infoWidth, 28);
        }
        presentationPlaced = true;
    }

    private void FollowFullscreenLyrics(bool snap = false, bool settle = true)
    {
        int index = Math.Max(0, activeIndex);
        if (released || hidden || !following || layout == Immersive.Cover || index >= lyricsPanel.Children.Count || lyricsPanel.Children[index] is not Button current) return;
        snap |= lyricsNeedSnap;
        if (snap) (pictureLyricsView ?? (FrameworkElement)lyricsScroll).UpdateLayout();
        if (lyricsScroll.ViewportHeight <= 0 || current.ActualHeight <= 0) return;
        double lineY = current.TransformToVisual(lyricsPanel).TransformPoint(default).Y;
        double offset = Math.Clamp(lineY + current.ActualHeight / 2 - lyricsAnchorOffset, 0, lyricsScroll.ScrollableHeight);
        if (Math.Abs(lyricsScroll.VerticalOffset - offset) > 1) {
            lyricsAlignOnViewChanged = settle;
            lyricsScroll.ChangeView(null, offset, null, snap || !PictureMotion);
        }
        if (snap && settle) QueueLyricsCorrection();
        lyricsNeedSnap = false;
        UpdateLyricsDepth();
    }

    private void QueueLyricsCorrection()
    {
        if (lyricsCorrectionQueued) return;
        lyricsCorrectionQueued = DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Normal, () => {
            lyricsCorrectionQueued = false;
            FollowFullscreenLyrics(snap: true, settle: false);
        });
    }

    private void LyricsDepthChanged(object? sender, ScrollViewerViewChangedEventArgs args)
    {
        UpdateLyricsDepth();
        // ScrollViewer can adjust the offset after a resize or rounding pass. Recheck when its view settles.
        if (!args.IsIntermediate && lyricsAlignOnViewChanged) {
            lyricsAlignOnViewChanged = false;
            QueueLyricsCorrection();
        }
    }

    /// <summary>Lines fade out at both edges of the viewport over the same band (web: .has-depth mask).</summary>
    private void UpdateLyricsDepth()
    {
        if (picturePresentation == null || lyricsScroll.ViewportHeight <= 0) return;
        double viewport = lyricsScroll.ViewportHeight, edge = Math.Max(1, viewport * Immersive.LyricsEdge);
        foreach (var button in lyricsPanel.Children.OfType<Button>()) {
            double y = button.TransformToVisual(lyricsPanel).TransformPoint(default).Y - lyricsScroll.VerticalOffset;
            double fade = Math.Clamp((y + button.ActualHeight) / edge, 0, 1) * Math.Clamp((viewport - y) / edge, 0, 1);
            button.Opacity = fade;
        }
    }

    private void ReleasePresentation()
    {
        presentationColumnBounds = null;
        lyricsScroll.ViewChanged -= LyricsDepthChanged;
    }
}
