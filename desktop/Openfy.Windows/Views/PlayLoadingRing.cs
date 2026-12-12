using System.Numerics;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Openfy.Windows.Services;
using Windows.UI;

namespace Openfy.Windows.Views;

/// <summary>
/// Spotify-style loading ring rendered on the WinUI Composition thread around a play/pause button.
/// </summary>
internal sealed class PlayLoadingRing : IDisposable
{
    public Grid Overlay { get; }

    private readonly Action animationsChanged;
    private bool disposed;
    private bool active;
    private double buttonSize;
    private double cornerRadius;
    private double outset;
    private double strokeWidth;
    private Color color;

    private ShapeVisual? shapeVisual;
    private CompositionEllipseGeometry? trackEllipseGeo;
    private CompositionEllipseGeometry? arcEllipseGeo;
    private CompositionRoundedRectangleGeometry? trackRectGeo;
    private CompositionRoundedRectangleGeometry? arcRectGeo;
    private CompositionSpriteShape? trackShape;
    private CompositionSpriteShape? arcShape;
    private CompositionColorBrush? trackBrush;
    private CompositionColorBrush? arcBrush;
    private bool? animatedKindCircular;
    private bool animationsRunning;

    public PlayLoadingRing()
    {
        Overlay = new Grid
        {
            IsHitTestVisible = false,
            Visibility = Visibility.Collapsed,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
        };
        AutomationProperties.SetAccessibilityView(Overlay, AccessibilityView.Raw);
        animationsChanged = () => Overlay.DispatcherQueue?.TryEnqueue(SyncVisual);
        WindowsIntegration.AnimationsEnabledChanged += animationsChanged;
        Ui.OnRelease(Overlay, Dispose);
    }

    public static Grid Wrap(FrameworkElement control, out PlayLoadingRing ring)
    {
        ring = new PlayLoadingRing();
        return new Grid
        {
            HorizontalAlignment = control.HorizontalAlignment,
            VerticalAlignment = control.VerticalAlignment,
            Children = { control, ring.Overlay },
        };
    }

    public void Update(
        bool isActive,
        double size,
        double radius,
        Color ringColor,
        double ringOutset = 3.5,
        double stroke = 2.4)
    {
        if (disposed) return;
        bool changed = active != isActive
            || Math.Abs(buttonSize - size) > 0.25
            || Math.Abs(cornerRadius - radius) > 0.25
            || Math.Abs(outset - ringOutset) > 0.25
            || Math.Abs(strokeWidth - stroke) > 0.1
            || color != ringColor;
        active = isActive;
        buttonSize = size;
        cornerRadius = radius;
        outset = ringOutset;
        strokeWidth = stroke;
        color = ringColor;
        if (!changed && (!active || shapeVisual != null)) return;
        SyncVisual();
    }

    private void SyncVisual()
    {
        if (disposed) return;
        if (!active || buttonSize <= 0)
        {
            StopAnimations();
            Overlay.Visibility = Visibility.Collapsed;
            return;
        }

        double diameter = Math.Max(8, buttonSize + outset * 2);
        double marginOffset = outset > 0 ? -outset : 0;
        Overlay.Width = diameter;
        Overlay.Height = diameter;
        Overlay.Margin = new Thickness(marginOffset);
        Overlay.Visibility = Visibility.Visible;

        EnsureComposition();
        if (shapeVisual == null || trackShape == null || arcShape == null || trackBrush == null || arcBrush == null)
            return;

        float dim = (float)diameter;
        float stroke = (float)Math.Max(1.0, strokeWidth);
        float half = dim * 0.5f;
        bool circular = cornerRadius >= buttonSize * 0.5 - 0.5;

        shapeVisual.Size = new Vector2(dim, dim);
        shapeVisual.CenterPoint = new Vector3(half, half, 0f);
        trackBrush.Color = Color.FromArgb((byte)Math.Round(color.A * 0.18), color.R, color.G, color.B);
        arcBrush.Color = Color.FromArgb((byte)Math.Round(color.A * 0.95), color.R, color.G, color.B);
        trackShape.StrokeThickness = stroke;
        arcShape.StrokeThickness = stroke;

        CompositionGeometry? activeArcGeo = null;
        if (circular && trackEllipseGeo != null && arcEllipseGeo != null)
        {
            float r = Math.Max(1f, half - stroke * 0.5f);
            trackEllipseGeo.Center = arcEllipseGeo.Center = new Vector2(half, half);
            trackEllipseGeo.Radius = arcEllipseGeo.Radius = new Vector2(r, r);
            trackShape.Geometry = trackEllipseGeo;
            arcShape.Geometry = arcEllipseGeo;
            activeArcGeo = arcEllipseGeo;
        }
        else if (trackRectGeo != null && arcRectGeo != null)
        {
            float inset = stroke * 0.5f;
            float span = Math.Max(2f, dim - stroke);
            float r = (float)Math.Max(0, cornerRadius + Math.Max(0, outset) - inset);
            trackRectGeo.Offset = arcRectGeo.Offset = new Vector2(inset, inset);
            trackRectGeo.Size = arcRectGeo.Size = new Vector2(span, span);
            trackRectGeo.CornerRadius = arcRectGeo.CornerRadius = new Vector2(r, r);
            trackShape.Geometry = trackRectGeo;
            arcShape.Geometry = arcRectGeo;
            activeArcGeo = arcRectGeo;
        }

        if (activeArcGeo == null) return;

        bool animate = WindowsIntegration.AnimationsEnabled;
        if (!animate)
        {
            StopAnimations();
            shapeVisual.RotationAngleInDegrees = 0f;
            activeArcGeo.TrimStart = 0f;
            activeArcGeo.TrimEnd = 0.68f;
            activeArcGeo.TrimOffset = 0f;
            return;
        }

        if (animationsRunning && animatedKindCircular == circular) return;
        StopAnimations();
        animatedKindCircular = circular;
        animationsRunning = true;

        var compositor = shapeVisual.Compositor;
        if (circular)
        {
            activeArcGeo.TrimOffset = 0f;
            activeArcGeo.TrimStart = 0f;

            using var linear = compositor.CreateLinearEasingFunction();
            using var spin = compositor.CreateScalarKeyFrameAnimation();
            spin.InsertKeyFrame(0f, 0f, linear);
            spin.InsertKeyFrame(1f, 360f, linear);
            spin.Duration = TimeSpan.FromMilliseconds(1150);
            spin.IterationBehavior = AnimationIterationBehavior.Forever;
            shapeVisual.StartAnimation(nameof(Visual.RotationAngleInDegrees), spin);

            using var ease = MotionTokens.EaseStandard(compositor);
            using var sweep = compositor.CreateScalarKeyFrameAnimation();
            sweep.InsertKeyFrame(0f, 0.22f, ease);
            sweep.InsertKeyFrame(0.5f, 0.68f, ease);
            sweep.InsertKeyFrame(1f, 0.22f, ease);
            sweep.Duration = TimeSpan.FromMilliseconds(1500);
            sweep.IterationBehavior = AnimationIterationBehavior.Forever;
            activeArcGeo.StartAnimation(nameof(CompositionGeometry.TrimEnd), sweep);
        }
        else
        {
            shapeVisual.RotationAngleInDegrees = 0f;
            activeArcGeo.TrimStart = 0f;
            activeArcGeo.TrimEnd = 0.34f;

            using var linear = compositor.CreateLinearEasingFunction();
            using var orbit = compositor.CreateScalarKeyFrameAnimation();
            orbit.InsertKeyFrame(0f, 0f, linear);
            orbit.InsertKeyFrame(1f, 1f, linear);
            orbit.Duration = TimeSpan.FromMilliseconds(1150);
            orbit.IterationBehavior = AnimationIterationBehavior.Forever;
            activeArcGeo.StartAnimation(nameof(CompositionGeometry.TrimOffset), orbit);
        }
    }

    private void EnsureComposition()
    {
        if (shapeVisual != null) return;
        var hostVisual = ElementCompositionPreview.GetElementVisual(Overlay);
        var compositor = hostVisual.Compositor;
        trackBrush = compositor.CreateColorBrush();
        arcBrush = compositor.CreateColorBrush();
        trackEllipseGeo = compositor.CreateEllipseGeometry();
        arcEllipseGeo = compositor.CreateEllipseGeometry();
        trackRectGeo = compositor.CreateRoundedRectangleGeometry();
        arcRectGeo = compositor.CreateRoundedRectangleGeometry();

        trackShape = compositor.CreateSpriteShape(trackEllipseGeo);
        trackShape.StrokeBrush = trackBrush;

        arcShape = compositor.CreateSpriteShape(arcEllipseGeo);
        arcShape.StrokeBrush = arcBrush;
        arcShape.StrokeStartCap = CompositionStrokeCap.Round;
        arcShape.StrokeEndCap = CompositionStrokeCap.Round;
        arcEllipseGeo.TrimStart = 0f;
        arcEllipseGeo.TrimEnd = 0.68f;

        shapeVisual = compositor.CreateShapeVisual();
        shapeVisual.Shapes.Add(trackShape);
        shapeVisual.Shapes.Add(arcShape);
        ElementCompositionPreview.SetElementChildVisual(Overlay, shapeVisual);
    }

    private void StopAnimations()
    {
        if (!animationsRunning && shapeVisual == null) return;
        animationsRunning = false;
        animatedKindCircular = null;
        try { shapeVisual?.StopAnimation(nameof(Visual.RotationAngleInDegrees)); } catch { }
        try { arcEllipseGeo?.StopAnimation(nameof(CompositionGeometry.TrimEnd)); } catch { }
        try { arcEllipseGeo?.StopAnimation(nameof(CompositionGeometry.TrimOffset)); } catch { }
        try { arcRectGeo?.StopAnimation(nameof(CompositionGeometry.TrimEnd)); } catch { }
        try { arcRectGeo?.StopAnimation(nameof(CompositionGeometry.TrimOffset)); } catch { }
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        WindowsIntegration.AnimationsEnabledChanged -= animationsChanged;
        StopAnimations();
        try { ElementCompositionPreview.SetElementChildVisual(Overlay, null); } catch { }
        if (shapeVisual != null)
        {
            try { shapeVisual.Shapes.Clear(); } catch { }
            shapeVisual.Dispose();
            shapeVisual = null;
        }
        trackShape?.Dispose(); trackShape = null;
        arcShape?.Dispose(); arcShape = null;
        trackEllipseGeo?.Dispose(); trackEllipseGeo = null;
        arcEllipseGeo?.Dispose(); arcEllipseGeo = null;
        trackRectGeo?.Dispose(); trackRectGeo = null;
        arcRectGeo?.Dispose(); arcRectGeo = null;
        trackBrush?.Dispose(); trackBrush = null;
        arcBrush?.Dispose(); arcBrush = null;
    }
}
