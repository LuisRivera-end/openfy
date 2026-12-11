using Openfy.Core;
using Xunit;

/// <summary>Big Picture two-cover AutoMix/Crossfade scene geometry (Windows-only for now).</summary>
public sealed class MixSceneTests
{
    static readonly MixScene.Box Slot = new(400, 200, 600, 600);
    const double Viewport = 1600;

    [Fact]
    public void StartsWithOutgoingInSlotAndIncomingOffTheRightEdge()
    {
        var s = MixScene.Frame(0, 6, Slot, Viewport);
        Assert.Equal(Slot, s.Outgoing);
        Assert.Equal(1, s.OutgoingOpacity);
        Assert.True(s.Incoming.X >= Viewport);
        Assert.Equal(0, s.Beams);
    }

    [Fact]
    public void EndsWithIncomingInSlotAndOutgoingGone()
    {
        var s = MixScene.Frame(6, 6, Slot, Viewport);
        Assert.Equal(Slot, s.Incoming);
        Assert.Equal(1, s.IncomingOpacity);
        Assert.Equal(0, s.OutgoingOpacity);
        Assert.Equal(0, s.Beams);
    }

    [Fact]
    public void PairRestsCentredInsideTheSlotWithEqualSizeAndFivePercentGap()
    {
        var s = MixScene.Frame(3, 6, Slot, Viewport);
        Assert.Equal(1, s.Beams);
        Assert.Equal(s.Outgoing.Width, s.Incoming.Width, 9);
        Assert.Equal(Slot.Width * MixScene.PairScale, s.Outgoing.Width, 9);
        Assert.Equal(Slot.Width * MixScene.PairGap, s.Incoming.X - (s.Outgoing.X + s.Outgoing.Width), 9);
        Assert.True(s.Outgoing.X >= Slot.X && s.Incoming.X + s.Incoming.Width <= Slot.X + Slot.Width);
        Assert.Equal(Slot.X + Slot.Width / 2, (s.Outgoing.X + s.Incoming.X + s.Incoming.Width) / 2, 9);
        Assert.Equal(Slot.Y + Slot.Height / 2, s.Outgoing.Y + s.Outgoing.Height / 2, 9);
    }

    [Fact]
    public void ShortMixFinishesEnteringBeforeItStartsLeaving()
    {
        const double d = MixScene.MinPresentSeconds;
        double e = MixScene.PhaseSeconds(d);
        Assert.True(e < d - e);
        var (left, right) = MixScene.Pair(Slot);
        var rest = MixScene.Frame(e, d, Slot, Viewport);
        Assert.Equal(left, rest.Outgoing);
        Assert.Equal(right, rest.Incoming);
        Assert.Equal(1, rest.Beams);
    }

    [Theory]
    [InlineData(1.5)]
    [InlineData(6)]
    [InlineData(12)]
    public void MovesContinuouslyWithoutJumps(double d)
    {
        var previous = MixScene.Frame(0, d, Slot, Viewport);
        for (double t = 0.001; t <= d + 1e-9; t += 0.001)
        {
            var s = MixScene.Frame(t, d, Slot, Viewport);
            Assert.True(Math.Abs(s.Outgoing.X - previous.Outgoing.X) < 12, $"outgoing jump at {t}");
            Assert.True(Math.Abs(s.Incoming.X - previous.Incoming.X) < 12, $"incoming jump at {t}");
            Assert.True(Math.Abs(s.Incoming.Width - previous.Incoming.Width) < 4, $"incoming size jump at {t}");
            Assert.True(Math.Abs(s.OutgoingOpacity - previous.OutgoingOpacity) < 0.05, $"opacity jump at {t}");
            previous = s;
        }
    }

    [Fact]
    public void ClampsOutOfRangeTimes()
    {
        Assert.Equal(MixScene.Frame(0, 6, Slot, Viewport), MixScene.Frame(-2, 6, Slot, Viewport));
        Assert.Equal(MixScene.Frame(6, 6, Slot, Viewport), MixScene.Frame(9, 6, Slot, Viewport));
        Assert.Equal(MixScene.Frame(0, 6, Slot, Viewport), MixScene.Frame(double.NaN, 6, Slot, Viewport));
        Assert.True(MixScene.Presents(1.5));
        Assert.False(MixScene.Presents(1.49));
    }
}
