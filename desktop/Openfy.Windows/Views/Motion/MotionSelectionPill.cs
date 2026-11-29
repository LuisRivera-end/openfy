using System.Numerics;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Color = Windows.UI.Color;
using Rect = Windows.Foundation.Rect;

namespace Openfy.Windows.Views;

/// <summary>
/// Gliding spring selection pill (<c>Offset</c> + <c>Size</c> with <see cref="MotionTokens.SpringResponsiveVector3"/> /
/// <see cref="MotionTokens.SpringResponsiveVector2"/>) for Sidebar nav, Library tabs, and Search category tabs.
/// </summary>
internal sealed class MotionSelectionPill : IDisposable
{
    private static readonly Dictionary<string, Rect> GroupRects = [];

    private readonly Grid host;
    private readonly Border pillLayer;
    private readonly float cornerRadius;
    private readonly float underlineHeight;
    private readonly string? groupKey;

    private SpriteVisual? visual;
    private CompositionColorBrush? brush;
    private CompositionRoundedRectangleGeometry? clipGeo;
    private CompositionGeometricClip? clip;
    private ExpressionAnimation? clipSizeExpr;
    private Color currentColor;
    private FrameworkElement? currentTarget;
    private bool hasPlacement;
    private bool disposed;

    public bool IsActive => !disposed && MotionUi.RichMotion;

    private MotionSelectionPill(Grid host, Border pillLayer, Color color, float cornerRadius, string? groupKey, float underlineHeight)
    {
        this.host = host;
        this.pillLayer = pillLayer;
        this.currentColor = color;
        this.cornerRadius = cornerRadius;
        this.groupKey = groupKey;
        this.underlineHeight = underlineHeight;

        SizeChangedEventHandler hostSized = (_, _) => Place(snap: true);
        RoutedEventHandler hostLoaded = (_, _) => Place(snap: true);
        host.SizeChanged += hostSized;
        host.Loaded += hostLoaded;

        Action motionChanged = () =>
        {
            if (disposed) return;
            if (!MotionUi.RichMotion) ReleaseVisual();
            else Place(snap: true);
        };
        MotionUi.Changed += motionChanged;

        MotionUi.TrackRelease(host, () =>
        {
            host.SizeChanged -= hostSized;
            host.Loaded -= hostLoaded;
            MotionUi.Changed -= motionChanged;
            Dispose();
        });
    }

    public static Grid Wrap(Panel itemsPanel, out MotionSelectionPill pill, Color color, float cornerRadius = 8f, string? groupKey = null, float underlineHeight = 0f)
    {
        var layer = new Border { IsHitTestVisible = false };
        var host = underlineHeight > 0f
            ? new Grid { Children = { itemsPanel, layer } }
            : new Grid { Children = { layer, itemsPanel } };
        pill = new MotionSelectionPill(host, layer, color, cornerRadius, groupKey, underlineHeight);
        return host;
    }

    public static void ClearRememberedGroup(string groupKey) => GroupRects.Remove(groupKey);

    public void SetColor(Color color)
    {
        currentColor = color;
        if (brush != null) brush.Color = color;
    }

    public void Select(FrameworkElement? target)
    {
        if (disposed) return;
        if (!ReferenceEquals(currentTarget, target))
        {
            if (currentTarget != null) currentTarget.SizeChanged -= TargetSized;
            currentTarget = target;
            if (currentTarget != null) currentTarget.SizeChanged += TargetSized;
        }
        Place(snap: false);
    }

    private void TargetSized(object sender, SizeChangedEventArgs e) => Place(snap: true);

    private void EnsureVisual()
    {
        if (visual != null || disposed) return;
        var layerVisual = ElementCompositionPreview.GetElementVisual(pillLayer);
        var compositor = layerVisual.Compositor;

        brush = compositor.CreateColorBrush(currentColor);
        visual = compositor.CreateSpriteVisual();
        visual.Brush = brush;
        visual.Opacity = 0f;

        clipGeo = compositor.CreateRoundedRectangleGeometry();
        clipGeo.CornerRadius = new Vector2(cornerRadius, cornerRadius);
        clipSizeExpr = compositor.CreateExpressionAnimation("pill.Size");
        clipSizeExpr.SetReferenceParameter("pill", visual);
        clipGeo.StartAnimation("Size", clipSizeExpr);
        clip = compositor.CreateGeometricClip(clipGeo);
        visual.Clip = clip;

        ElementCompositionPreview.SetElementChildVisual(pillLayer, visual);
    }

    private void ReleaseVisual()
    {
        hasPlacement = false;
        if (visual == null) return;
        try
        {
            ElementCompositionPreview.SetElementChildVisual(pillLayer, null);
            visual.StopAnimation("Offset");
            visual.StopAnimation("Size");
            visual.StopAnimation("Opacity");
            visual.Clip = null;
            visual.Brush = null;
            visual.Dispose();
            visual = null;
            if (clipGeo != null) { clipGeo.StopAnimation("Size"); clipGeo.Dispose(); clipGeo = null; }
            clip?.Dispose(); clip = null;
            clipSizeExpr?.Dispose(); clipSizeExpr = null;
            brush?.Dispose(); brush = null;
        }
        catch { }
    }

    private void Place(bool snap)
    {
        if (disposed) return;
        if (!MotionUi.RichMotion)
        {
            ReleaseVisual();
            return;
        }

        if (currentTarget == null)
        {
            if (visual != null)
            {
                using var fade = visual.Compositor.CreateScalarKeyFrameAnimation();
                fade.InsertKeyFrame(1f, 0f, MotionTokens.EaseExit(visual.Compositor));
                fade.Duration = TimeSpan.FromMilliseconds(140);
                visual.StartAnimation("Opacity", fade);
            }
            return;
        }

        if (pillLayer.XamlRoot == null || currentTarget.XamlRoot == null || !currentTarget.IsLoaded) return;
        double w = currentTarget.ActualWidth, h = currentTarget.ActualHeight;
        if (w <= 0 || h <= 0) return;

        Rect bounds;
        try { bounds = currentTarget.TransformToVisual(pillLayer).TransformBounds(new Rect(0, 0, w, h)); }
        catch { return; }
        if (bounds.Width <= 0 || bounds.Height <= 0) return;

        EnsureVisual();
        if (visual == null) return;

        Vector3 targetOffset;
        Vector2 targetSize;
        if (underlineHeight > 0f)
        {
            float barHeight = MathF.Min(underlineHeight, (float)bounds.Height);
            targetOffset = new Vector3((float)bounds.X, (float)(bounds.Y + bounds.Height - barHeight), 0f);
            targetSize = new Vector2((float)bounds.Width, barHeight);
        }
        else
        {
            targetOffset = new Vector3((float)bounds.X, (float)bounds.Y, 0f);
            targetSize = new Vector2((float)bounds.Width, (float)bounds.Height);
        }
        var targetRect = new Rect(targetOffset.X, targetOffset.Y, targetSize.X, targetSize.Y);

        if (clipGeo != null)
        {
            float r = Math.Min(cornerRadius, targetSize.Y * 0.5f);
            clipGeo.CornerRadius = new Vector2(r, r);
        }

        if (!hasPlacement)
        {
            if (groupKey != null && GroupRects.TryGetValue(groupKey, out var previous) && previous.Width > 0 && previous.Height > 0
                && (underlineHeight <= 0f || Math.Abs(previous.Height - targetSize.Y) <= 4))
            {
                visual.Offset = new Vector3((float)previous.X, (float)previous.Y, 0f);
                visual.Size = new Vector2((float)previous.Width, (float)previous.Height);
                visual.Opacity = 1f;
                hasPlacement = true;
            }
            else
            {
                visual.Offset = targetOffset;
                visual.Size = targetSize;
                visual.Opacity = 1f;
                hasPlacement = true;
                if (groupKey != null) GroupRects[groupKey] = targetRect;
                return;
            }
        }

        if (groupKey != null) GroupRects[groupKey] = targetRect;

        if (snap)
        {
            visual.StopAnimation("Offset");
            visual.StopAnimation("Size");
            visual.Offset = targetOffset;
            visual.Size = targetSize;
            visual.Opacity = 1f;
            return;
        }

        var compositor = visual.Compositor;
        using var offsetSpring = MotionTokens.SpringResponsiveVector3(compositor, targetOffset);
        using var sizeSpring = MotionTokens.SpringResponsiveVector2(compositor, targetSize);
        visual.StartAnimation("Offset", offsetSpring);
        visual.StartAnimation("Size", sizeSpring);

        if (visual.Opacity < 0.99f)
        {
            using var fade = compositor.CreateScalarKeyFrameAnimation();
            fade.InsertKeyFrame(1f, 1f, MotionTokens.EaseStandard(compositor));
            fade.Duration = TimeSpan.FromMilliseconds(140);
            visual.StartAnimation("Opacity", fade);
        }
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        if (currentTarget != null) { currentTarget.SizeChanged -= TargetSized; currentTarget = null; }
        ReleaseVisual();
    }
}
