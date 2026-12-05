using System.Diagnostics;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Openfy.Core;
using Point = global::Windows.Foundation.Point;

namespace Openfy.Windows.Views;

/// <summary>
/// Renders the 10-band equalizer + preamp monotone cubic Hermite (PCHIP) response curve and dB reference grid
/// using WinUI Path/BezierSegment geometry. Recomputes strictly on state or size changes and
/// performs zero per-frame work when idle.
/// </summary>
internal sealed class EqualizerCurveView
{
    private const double MorphDurationMs = 175.0;
    private static readonly double[] GridDbLevels = [12, 6, 0, -6, -12];

    private readonly Canvas canvas;
    private readonly Line[] gridLines = new Line[GridDbLevels.Length];
    private readonly Microsoft.UI.Xaml.Shapes.Path fillPath;
    private readonly PathFigure fillFigure;
    private readonly Microsoft.UI.Xaml.Shapes.Path strokePath;
    private readonly PathFigure strokeFigure;
    private readonly RectangleGeometry clipGeometry = new();

    private readonly double verticalPadding;
    private readonly double[] currentBands = new double[Equalizer.BandCount];
    private readonly double[] startBands = new double[Equalizer.BandCount];
    private readonly double[] targetBands = new double[Equalizer.BandCount];
    private double currentPreamp;
    private double startPreamp;
    private double targetPreamp;
    private double lastPreamp = double.NaN;
    private bool hasState;
    private bool morphing;
    private bool released;
    private long morphStartTicks;
    private double plotWidth;
    private double plotHeight;

    public FrameworkElement View => canvas;

    public EqualizerCurveView(double verticalPadding)
    {
        this.verticalPadding = verticalPadding;
        canvas = new Canvas
        {
            IsHitTestVisible = false,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch,
            Clip = clipGeometry
        };
        AutomationProperties.SetAccessibilityView(canvas, AccessibilityView.Raw);

        var centerBrush = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, Ui.IsClay ? (byte)0x52 : ThemeStartup.Light ? (byte)0x38 : (byte)0x34));
        var gridBrush = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, ThemeStartup.Light ? (byte)0x1C : (byte)0x16));
        for (int i = 0; i < GridDbLevels.Length; i++)
        {
            bool zero = GridDbLevels[i] == 0;
            var line = new Line
            {
                Stroke = zero ? centerBrush : gridBrush,
                StrokeThickness = zero ? 1.25 : 1.0,
                IsHitTestVisible = false
            };
            if (!zero) line.StrokeDashArray = [2, 4];
            gridLines[i] = line;
            canvas.Children.Add(line);
        }

        fillFigure = new PathFigure { IsClosed = true, IsFilled = true };
        var fillGeometry = new PathGeometry();
        fillGeometry.Figures.Add(fillFigure);

        byte edgeAlpha = ThemeStartup.Light ? (byte)0x30 : (byte)0x38;
        byte centerAlpha = ThemeStartup.Light ? (byte)0x0D : (byte)0x12;
        var fillBrush = new LinearGradientBrush
        {
            StartPoint = new Point(0, 0),
            EndPoint = new Point(0, 1),
            GradientStops =
            {
                new GradientStop { Color = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Accent, edgeAlpha)).Color, Offset = 0.0 },
                new GradientStop { Color = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Accent, centerAlpha)).Color, Offset = 0.5 },
                new GradientStop { Color = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Accent, edgeAlpha)).Color, Offset = 1.0 }
            }
        };

        fillPath = new Microsoft.UI.Xaml.Shapes.Path
        {
            Data = fillGeometry,
            Fill = fillBrush,
            IsHitTestVisible = false
        };
        canvas.Children.Add(fillPath);

        strokeFigure = new PathFigure { IsClosed = false, IsFilled = false };
        var strokeGeometry = new PathGeometry();
        strokeGeometry.Figures.Add(strokeFigure);

        strokePath = new Microsoft.UI.Xaml.Shapes.Path
        {
            Data = strokeGeometry,
            Stroke = Ui.Brush(Ui.P.Accent),
            StrokeThickness = 2.0,
            StrokeLineJoin = PenLineJoin.Round,
            StrokeStartLineCap = PenLineCap.Round,
            StrokeEndLineCap = PenLineCap.Round,
            IsHitTestVisible = false
        };
        canvas.Children.Add(strokePath);

        SizeChangedEventHandler sized = (_, args) =>
        {
            plotWidth = args.NewSize.Width;
            plotHeight = args.NewSize.Height;
            double clipPadTop = Math.Max(0, verticalPadding - 1.5);
            clipGeometry.Rect = new global::Windows.Foundation.Rect(
                0,
                clipPadTop,
                Math.Max(0, plotWidth),
                Math.Max(0, plotHeight - clipPadTop * 2.0));
            UpdateGridLines();
            RedrawCurve();
        };
        RoutedEventHandler unloaded = (_, _) => StopMorph(snapToTarget: true);
        canvas.SizeChanged += sized;
        canvas.Unloaded += unloaded;
        Ui.OnRelease(canvas, () =>
        {
            released = true;
            StopMorph(snapToTarget: false);
            canvas.SizeChanged -= sized;
            canvas.Unloaded -= unloaded;
        });
    }

    public double YForDb(double db, double height)
    {
        double clamped = Math.Clamp(db, -Equalizer.MaxGainDb, Equalizer.MaxGainDb);
        return RawYForDb(clamped, height);
    }

    private double RawYForDb(double db, double height)
    {
        double usable = Math.Max(0, height - verticalPadding * 2.0);
        return (height * 0.5) - (db / Equalizer.MaxGainDb) * (usable * 0.5);
    }

    public void SetResponse(IReadOnlyList<double> bands, double preamp, bool animate)
    {
        if (released) return;
        if (hasState && Math.Abs(lastPreamp - preamp) < 1e-6 && BandsEqual(bands))
            return;

        for (int i = 0; i < Equalizer.BandCount; i++)
            targetBands[i] = i < bands.Count ? bands[i] : 0;
        targetPreamp = preamp;
        lastPreamp = preamp;

        bool shouldAnimate = animate && hasState && MotionUi.RichMotion && plotWidth > 1 && plotHeight > 1;
        hasState = true;

        if (!shouldAnimate)
        {
            StopMorph(snapToTarget: false);
            Array.Copy(targetBands, currentBands, Equalizer.BandCount);
            currentPreamp = targetPreamp;
            RedrawCurve();
            return;
        }

        Array.Copy(currentBands, startBands, Equalizer.BandCount);
        startPreamp = currentPreamp;
        morphStartTicks = Stopwatch.GetTimestamp();
        if (!morphing)
        {
            morphing = true;
            CompositionTarget.Rendering += OnRendering;
        }
    }

    public void OnMotionPreferenceChanged()
    {
        if (morphing && !MotionUi.RichMotion)
            StopMorph(snapToTarget: true);
    }

    private bool BandsEqual(IReadOnlyList<double> bands)
    {
        for (int i = 0; i < Equalizer.BandCount; i++)
        {
            double value = i < bands.Count ? bands[i] : 0;
            if (Math.Abs(targetBands[i] - value) >= 1e-6) return false;
        }
        return true;
    }

    private void OnRendering(object? sender, object args)
    {
        if (released || !morphing) { StopMorph(snapToTarget: false); return; }
        double elapsedMs = (Stopwatch.GetTimestamp() - morphStartTicks) * 1000.0 / Stopwatch.Frequency;
        if (elapsedMs >= MorphDurationMs || !MotionUi.RichMotion)
        {
            StopMorph(snapToTarget: true);
            return;
        }

        double raw = Math.Clamp(elapsedMs / MorphDurationMs, 0.0, 1.0);
        double rest = 1.0 - raw;
        double eased = 1.0 - rest * rest * rest;
        for (int i = 0; i < Equalizer.BandCount; i++)
            currentBands[i] = startBands[i] + (targetBands[i] - startBands[i]) * eased;
        currentPreamp = startPreamp + (targetPreamp - startPreamp) * eased;
        RedrawCurve();
    }

    private void StopMorph(bool snapToTarget)
    {
        if (morphing)
        {
            morphing = false;
            CompositionTarget.Rendering -= OnRendering;
        }
        if (snapToTarget && hasState)
        {
            Array.Copy(targetBands, currentBands, Equalizer.BandCount);
            currentPreamp = targetPreamp;
            RedrawCurve();
        }
    }

    private void UpdateGridLines()
    {
        if (plotWidth <= 0 || plotHeight <= 0) return;
        for (int i = 0; i < GridDbLevels.Length; i++)
        {
            double y = Math.Round(YForDb(GridDbLevels[i], plotHeight)) + 0.5;
            var line = gridLines[i];
            line.X1 = 0;
            line.X2 = plotWidth;
            line.Y1 = y;
            line.Y2 = y;
        }
    }

    private void RedrawCurve()
    {
        if (plotWidth <= 1 || plotHeight <= 1 || !hasState) return;
        var geometry = EqualizerCurve.BuildGeometry(currentBands, currentPreamp);
        double centerY = YForDb(0, plotHeight);
        double startX = geometry.StartX * plotWidth;
        double startY = RawYForDb(geometry.StartDb, plotHeight);
        double endX = geometry.EndX * plotWidth;

        fillFigure.Segments.Clear();
        strokeFigure.Segments.Clear();

        fillFigure.StartPoint = new Point(startX, centerY);
        fillFigure.Segments.Add(new LineSegment { Point = new Point(startX, startY) });
        strokeFigure.StartPoint = new Point(startX, startY);

        foreach (var seg in geometry.Segments)
        {
            var p1 = new Point(seg.Cx1 * plotWidth, RawYForDb(seg.Cy1, plotHeight));
            var p2 = new Point(seg.Cx2 * plotWidth, RawYForDb(seg.Cy2, plotHeight));
            var p3 = new Point(seg.X1 * plotWidth, RawYForDb(seg.Y1, plotHeight));
            fillFigure.Segments.Add(new BezierSegment { Point1 = p1, Point2 = p2, Point3 = p3 });
            strokeFigure.Segments.Add(new BezierSegment { Point1 = p1, Point2 = p2, Point3 = p3 });
        }

        fillFigure.Segments.Add(new LineSegment { Point = new Point(endX, centerY) });
    }
}
