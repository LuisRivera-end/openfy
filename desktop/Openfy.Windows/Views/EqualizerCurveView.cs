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
/// Renders the combined 10-band equalizer + preamp frequency response curve and dB reference grid
/// using WinUI Path/Polyline/Canvas geometry. Recomputes strictly on state or size changes and
/// performs zero per-frame work when idle.
/// </summary>
internal sealed class EqualizerCurveView
{
    public const double SampleRate = 44100.0;
    public const int PointCount = 120;
    // Maps the 10 octave bands (32 Hz..16 kHz) onto the 10 equal-width slider column centres (0.05..0.95)
    // while keeping every evaluated point safely below Nyquist (22050 Hz at 44.1 kHz).
    private const double MinFrequency = 22.65;
    private const double MaxFrequency = 21800.0;
    private const double MorphDurationMs = 175.0;
    private static readonly double[] GridDbLevels = [12, 6, 0, -6, -12];
    private static readonly double[] Frequencies = BuildFrequencies();

    private readonly Canvas canvas;
    private readonly Line[] gridLines = new Line[GridDbLevels.Length];
    private readonly Microsoft.UI.Xaml.Shapes.Path fillPath;
    private readonly PathFigure fillFigure;
    private readonly PolyLineSegment fillSegment;
    private readonly Polyline strokeLine;
    private readonly RectangleGeometry clipGeometry = new();

    private readonly double verticalPadding;
    private readonly double[] currentDb = new double[PointCount];
    private readonly double[] startDb = new double[PointCount];
    private readonly double[] targetDb = new double[PointCount];
    private readonly double[] lastBands = new double[Equalizer.BandCount];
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

        fillSegment = new PolyLineSegment();
        fillFigure = new PathFigure { IsClosed = true, IsFilled = true };
        fillFigure.Segments.Add(fillSegment);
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

        strokeLine = new Polyline
        {
            Stroke = Ui.Brush(Ui.P.Accent),
            StrokeThickness = 2.0,
            StrokeLineJoin = PenLineJoin.Round,
            StrokeStartLineCap = PenLineCap.Round,
            StrokeEndLineCap = PenLineCap.Round,
            IsHitTestVisible = false
        };
        canvas.Children.Add(strokeLine);

        SizeChangedEventHandler sized = (_, args) =>
        {
            plotWidth = args.NewSize.Width;
            plotHeight = args.NewSize.Height;
            clipGeometry.Rect = new global::Windows.Foundation.Rect(0, 0, Math.Max(0, plotWidth), Math.Max(0, plotHeight));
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
        double usable = Math.Max(0, height - verticalPadding * 2.0);
        double clamped = Math.Clamp(db, -Equalizer.MaxGainDb, Equalizer.MaxGainDb);
        return (height * 0.5) - (clamped / Equalizer.MaxGainDb) * (usable * 0.5);
    }

    public void SetResponse(IReadOnlyList<double> bands, double preamp, bool animate)
    {
        if (released) return;
        if (hasState && Math.Abs(lastPreamp - preamp) < 1e-6 && BandsEqual(bands))
            return;

        for (int i = 0; i < Equalizer.BandCount; i++)
            lastBands[i] = i < bands.Count ? bands[i] : 0;
        lastPreamp = preamp;

        ComputeTargetCurve(lastBands, preamp, targetDb);

        bool shouldAnimate = animate && hasState && MotionUi.RichMotion && plotWidth > 1 && plotHeight > 1;
        hasState = true;

        if (!shouldAnimate)
        {
            StopMorph(snapToTarget: false);
            Array.Copy(targetDb, currentDb, PointCount);
            RedrawCurve();
            return;
        }

        Array.Copy(currentDb, startDb, PointCount);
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
            if (Math.Abs(lastBands[i] - value) >= 1e-6) return false;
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
        for (int i = 0; i < PointCount; i++)
            currentDb[i] = startDb[i] + (targetDb[i] - startDb[i]) * eased;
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
            Array.Copy(targetDb, currentDb, PointCount);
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
        double centerY = YForDb(0, plotHeight);
        var strokePoints = new PointCollection();
        var fillPoints = new PointCollection();

        fillFigure.StartPoint = new Point(0, centerY);
        for (int i = 0; i < PointCount; i++)
        {
            double x = plotWidth * i / (PointCount - 1);
            double y = YForDb(currentDb[i], plotHeight);
            var pt = new Point(x, y);
            strokePoints.Add(pt);
            fillPoints.Add(pt);
        }
        fillPoints.Add(new Point(plotWidth, centerY));

        fillSegment.Points = fillPoints;
        strokeLine.Points = strokePoints;
    }

    private static double[] BuildFrequencies()
    {
        var list = new double[PointCount];
        double logMin = Math.Log(MinFrequency);
        double logSpan = Math.Log(MaxFrequency / MinFrequency);
        for (int i = 0; i < PointCount; i++)
            list[i] = Math.Exp(logMin + logSpan * i / (PointCount - 1));
        return list;
    }

    private static void ComputeTargetCurve(double[] bands, double preamp, double[] output)
    {
        var filters = new Biquad[Equalizer.BandCount];
        for (int b = 0; b < Equalizer.BandCount; b++)
            filters[b] = Equalizer.BandCoefficients(b, bands[b], SampleRate);

        for (int i = 0; i < PointCount; i++)
        {
            double f = Frequencies[i];
            double total = preamp;
            for (int b = 0; b < Equalizer.BandCount; b++)
            {
                if (Math.Abs(bands[b]) < 1e-6) continue;
                double mag = Equalizer.MagnitudeDb(filters[b], f, SampleRate);
                if (double.IsFinite(mag)) total += mag;
            }
            output[i] = double.IsFinite(total) ? total : 0;
        }
    }
}
