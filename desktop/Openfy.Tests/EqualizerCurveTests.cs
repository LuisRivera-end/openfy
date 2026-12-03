using Openfy.Core;
using Xunit;

namespace Openfy.Tests;

public sealed class EqualizerCurveTests
{
    [Fact]
    public void CurvePassesDirectlyThroughEveryBandAndTranslatesByPreamp()
    {
        double[] bands = [-11, -7.5, -1, 4.5, 5.5, 4.5, 7.5, 1.5, 9, -8];
        foreach (double preamp in new[] { 0.0, -3.5, 6.0 })
        {
            var geometry = EqualizerCurve.BuildGeometry(bands, preamp);
            for (int i = 0; i < Equalizer.BandCount; i++)
            {
                double expected = bands[i] + preamp;
                double actual = EqualizerCurve.EvaluateDbAtX(geometry, EqualizerCurve.BandNormalizedX[i]);
                Assert.InRange(Math.Abs(actual - expected), 0.0, 1e-6);
            }
        }
    }

    [Fact]
    public void CurveMaintainsC1SlopeContinuityAcrossAllSegments()
    {
        double[] bands = [-6, 6, -6, 12, 4, -7.5, 8, -6, -2, 9.5];
        var geometry = EqualizerCurve.BuildGeometry(bands, 1.5);
        Assert.Equal(Equalizer.BandCount + 1, geometry.Segments.Length);

        for (int i = 0; i < geometry.Segments.Length - 1; i++)
        {
            var prev = geometry.Segments[i];
            var next = geometry.Segments[i + 1];
            Assert.Equal(prev.X1, next.X0, precision: 8);
            Assert.Equal(prev.Y1, next.Y0, precision: 8);

            double endSlope = 3.0 * (prev.Y1 - prev.Cy2) / (prev.X1 - prev.X0);
            double startSlope = 3.0 * (next.Cy1 - next.Y0) / (next.X1 - next.X0);
            Assert.InRange(Math.Abs(endSlope - startSlope), 0.0, 1e-6);
        }

        // Outer margins enter/exit horizontally at 0 and 1.
        var first = geometry.Segments[0];
        var last = geometry.Segments[^1];
        Assert.Equal(0.0, first.X0, precision: 8);
        Assert.Equal(first.Y0, first.Cy1, precision: 8);
        Assert.Equal(1.0, last.X1, precision: 8);
        Assert.Equal(last.Y1, last.Cy2, precision: 8);
    }

    [Fact]
    public void CurvePreservesFlatPlateausAndHasZeroOvershootAcrossAllPresets()
    {
        foreach (var preset in Equalizer.Presets)
        {
            var geometry = EqualizerCurve.BuildGeometry(preset.Bands, 0.0);
            for (int s = 0; s < geometry.Segments.Length; s++)
            {
                var seg = geometry.Segments[s];
                double minEnd = Math.Min(seg.Y0, seg.Y1);
                double maxEnd = Math.Max(seg.Y0, seg.Y1);
                for (int step = 0; step <= 20; step++)
                {
                    double x = seg.X0 + (seg.X1 - seg.X0) * (step / 20.0);
                    double y = EqualizerCurve.EvaluateDbAtX(geometry, x);
                    Assert.True(y >= minEnd - 1e-6 && y <= maxEnd + 1e-6,
                        $"Overshoot on preset {preset.Id} segment {s}: y={y}, bounds=[{minEnd}, {maxEnd}]");
                }
            }
        }

        double[] plateau = [4, 4, 4, -5, -5, 0, 0, 0, 8, 8];
        var plateauGeo = EqualizerCurve.BuildGeometry(plateau, 0);
        for (int step = 0; step <= 10; step++)
        {
            double x = EqualizerCurve.BandNormalizedX[0] +
                       (EqualizerCurve.BandNormalizedX[2] - EqualizerCurve.BandNormalizedX[0]) * (step / 10.0);
            Assert.Equal(4.0, EqualizerCurve.EvaluateDbAtX(plateauGeo, x), precision: 6);
        }
    }

    [Fact]
    public void CurveHandlesNonFiniteInputsAndClampsOuterTailsWithinGainBounds()
    {
        var nonFinite = EqualizerCurve.BuildGeometry([double.NaN, 3, double.PositiveInfinity], double.NegativeInfinity);
        foreach (var seg in nonFinite.Segments)
        {
            Assert.True(double.IsFinite(seg.Y0) && double.IsFinite(seg.Cy1) && double.IsFinite(seg.Cy2) && double.IsFinite(seg.Y1));
        }

        double[] extreme = [12, -12, 12, -12, 12, -12, 12, -12, 12, -12];
        var extremeGeo = EqualizerCurve.BuildGeometry(extreme, 0);
        Assert.InRange(extremeGeo.StartDb, -Equalizer.MaxGainDb, Equalizer.MaxGainDb);
        Assert.InRange(extremeGeo.EndDb, -Equalizer.MaxGainDb, Equalizer.MaxGainDb);
    }
}
