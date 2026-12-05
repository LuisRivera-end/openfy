namespace Openfy.Core;

/// <summary>
/// Monotone cubic Hermite (PCHIP) spline builder for the 10-band equalizer curve.
/// Produces C1 cubic Bezier segments passing directly through every band handle
/// without overshoot or ringing, keeping audio DSP biquad filters untouched.
/// </summary>
public static class EqualizerCurve
{
    public const int BandCount = Equalizer.BandCount;

    /// <summary>Normalized X centres of the 10 equal-width band columns (0.05..0.95).</summary>
    public static readonly double[] BandNormalizedX = BuildBandNormalizedX();

    public readonly record struct CubicSegment(
        double X0,
        double Y0,
        double Cx1,
        double Cy1,
        double Cx2,
        double Cy2,
        double X1,
        double Y1);

    public readonly record struct CurveGeometry(
        double StartX,
        double StartDb,
        double EndX,
        double EndDb,
        CubicSegment[] Segments);

    private static double[] BuildBandNormalizedX()
    {
        var xs = new double[BandCount];
        for (int i = 0; i < BandCount; i++)
            xs[i] = (i + 0.5) / BandCount;
        return xs;
    }

    private static double FiniteOrZero(double value) => double.IsFinite(value) ? value : 0.0;

    /// <summary>
    /// Computes Fritsch-Carlson monotone piecewise cubic Hermite slopes (dB per normalized X)
    /// for strictly increasing knot positions <paramref name="xs"/>.
    /// </summary>
    public static double[] ComputeBandSlopes(IReadOnlyList<double> xs, IReadOnlyList<double> values)
    {
        int count = Math.Min(xs.Count, values.Count);
        var slopes = new double[count];
        if (count <= 1) return slopes;

        var h = new double[count - 1];
        var sec = new double[count - 1];
        for (int i = 0; i < count - 1; i++)
        {
            h[i] = xs[i + 1] - xs[i];
            sec[i] = h[i] > 1e-12 ? (FiniteOrZero(values[i + 1]) - FiniteOrZero(values[i])) / h[i] : 0.0;
        }

        for (int i = 1; i < count - 1; i++)
        {
            double prev = sec[i - 1];
            double next = sec[i];
            if (prev * next > 0)
            {
                double w1 = 2.0 * h[i] + h[i - 1];
                double w2 = h[i] + 2.0 * h[i - 1];
                slopes[i] = (w1 + w2) / (w1 / prev + w2 / next);
            }
        }

        static double EndpointSlope(double h0, double h1, double sec0, double sec1)
        {
            if (sec0 == 0) return 0;
            double denom = h0 + h1;
            double slope = denom > 1e-12 ? ((2.0 * h0 + h1) * sec0 - h0 * sec1) / denom : sec0;
            if (slope * sec0 <= 0) return 0;
            if (sec0 * sec1 <= 0 && Math.Abs(slope) > 2.0 * Math.Abs(sec0))
                return 2.0 * sec0;
            return slope;
        }

        if (count == 2)
        {
            slopes[0] = sec[0];
            slopes[1] = sec[0];
        }
        else
        {
            slopes[0] = EndpointSlope(h[0], h[1], sec[0], sec[1]);
            slopes[count - 1] = EndpointSlope(h[count - 2], h[count - 3], sec[count - 2], sec[count - 3]);
        }

        return slopes;
    }

    /// <summary>
    /// Builds C1 cubic Bezier geometry spanning [0, 1] in normalized X and passing directly
    /// through (normalizedXs[i], bands[i] + preamp) for every band.
    /// </summary>
    public static CurveGeometry BuildGeometry(IReadOnlyList<double> bands, double preamp, IReadOnlyList<double>? normalizedXs = null)
    {
        var xs = normalizedXs ?? BandNormalizedX;
        int count = xs.Count;
        double safePreamp = FiniteOrZero(preamp);
        if (count == 0) return new CurveGeometry(0, safePreamp, 1, safePreamp, []);

        var values = new double[count];
        for (int i = 0; i < count; i++)
            values[i] = (i < bands.Count ? FiniteOrZero(bands[i]) : 0.0) + safePreamp;

        if (count == 1)
        {
            return new CurveGeometry(0, values[0], 1, values[0], [
                MakeSegment(0, values[0], 0, 1, values[0], 0)
            ]);
        }

        var slopes = ComputeBandSlopes(xs, values);

        double minTailDb = safePreamp - Equalizer.MaxGainDb;
        double maxTailDb = safePreamp + Equalizer.MaxGainDb;

        bool hasLeftTail = xs[0] > 1e-6;
        double startX = hasLeftTail ? 0.0 : xs[0];
        double startDb = values[0];
        if (hasLeftTail)
        {
            double hL = xs[0];
            double rawLeft = values[0] - 0.5 * slopes[0] * hL;
            double low = Math.Min(values[0], minTailDb);
            double high = Math.Max(values[0], maxTailDb);
            startDb = Math.Clamp(rawLeft, low, high);
            double chordL = (values[0] - startDb) / hL;
            if (slopes[0] * chordL <= 0)
                slopes[0] = 0;
            else if (Math.Abs(slopes[0]) > 3.0 * Math.Abs(chordL))
                slopes[0] = 3.0 * chordL;
        }

        bool hasRightTail = 1.0 - xs[count - 1] > 1e-6;
        double endX = hasRightTail ? 1.0 : xs[count - 1];
        double endDb = values[count - 1];
        if (hasRightTail)
        {
            double hR = 1.0 - xs[count - 1];
            double rawRight = values[count - 1] + 0.5 * slopes[count - 1] * hR;
            double low = Math.Min(values[count - 1], minTailDb);
            double high = Math.Max(values[count - 1], maxTailDb);
            endDb = Math.Clamp(rawRight, low, high);
            double chordR = (endDb - values[count - 1]) / hR;
            if (slopes[count - 1] * chordR <= 0)
                slopes[count - 1] = 0;
            else if (Math.Abs(slopes[count - 1]) > 3.0 * Math.Abs(chordR))
                slopes[count - 1] = 3.0 * chordR;
        }

        int segmentCount = (count - 1) + (hasLeftTail ? 1 : 0) + (hasRightTail ? 1 : 0);
        var segments = new CubicSegment[segmentCount];
        int cursor = 0;
        if (hasLeftTail)
            segments[cursor++] = MakeSegment(0.0, startDb, 0.0, xs[0], values[0], slopes[0]);
        for (int i = 0; i < count - 1; i++)
            segments[cursor++] = MakeSegment(xs[i], values[i], slopes[i], xs[i + 1], values[i + 1], slopes[i + 1]);
        if (hasRightTail)
            segments[cursor] = MakeSegment(xs[count - 1], values[count - 1], slopes[count - 1], 1.0, endDb, 0.0);

        return new CurveGeometry(startX, startDb, endX, endDb, segments);
    }

    /// <summary>
    /// Evaluates the visual spline in dB at <paramref name="normalizedX"/> in [0, 1].
    /// </summary>
    public static double EvaluateDbAtX(CurveGeometry geometry, double normalizedX)
    {
        if (geometry.Segments.Length == 0) return geometry.StartDb;
        double clampedX = Math.Clamp(FiniteOrZero(normalizedX), geometry.StartX, geometry.EndX);
        for (int i = 0; i < geometry.Segments.Length; i++)
        {
            var seg = geometry.Segments[i];
            if (clampedX <= seg.X1 || i == geometry.Segments.Length - 1)
            {
                double dx = seg.X1 - seg.X0;
                double t = dx > 1e-12 ? Math.Clamp((clampedX - seg.X0) / dx, 0.0, 1.0) : 0.0;
                double u = 1.0 - t;
                return (u * u * u * seg.Y0)
                    + (3.0 * u * u * t * seg.Cy1)
                    + (3.0 * u * t * t * seg.Cy2)
                    + (t * t * t * seg.Y1);
            }
        }
        return geometry.EndDb;
    }

    private static CubicSegment MakeSegment(double x0, double y0, double m0, double x1, double y1, double m1)
    {
        double dx = x1 - x0;
        return new CubicSegment(
            x0,
            y0,
            x0 + dx / 3.0,
            y0 + (m0 * dx) / 3.0,
            x1 - dx / 3.0,
            y1 - (m1 * dx) / 3.0,
            x1,
            y1);
    }
}
