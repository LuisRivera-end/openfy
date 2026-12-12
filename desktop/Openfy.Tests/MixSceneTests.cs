using Openfy.Core;
using Xunit;

/// <summary>Big Picture "Cruce" AutoMix/Crossfade scene geometry (Windows-only for now).</summary>
public sealed class MixSceneTests
{
    static readonly MixScene.Box Slot = new(174, 214, 530, 530);
    // Compact Big Picture at 1901 × 1066: the stage runs from under the header to 24 px above the bottom edge.
    static readonly MixScene.Box Stage = new(0, 100, 1901, 942);
    const double Viewport = 1901;

    static MixScene.State At(double t, double d) => MixScene.Frame(t, d, Slot, Stage, Viewport);

    [Fact]
    public void StartsWithOutgoingInSlotAndIncomingOffTheRightEdge()
    {
        var s = At(0, 6);
        Assert.Equal(Slot, s.Outgoing);
        Assert.Equal(1, s.OutgoingOpacity);
        Assert.True(s.Incoming.X >= Viewport);
        Assert.Equal(0, s.IncomingOpacity);
        Assert.Equal(0, s.Beams);
        Assert.Equal(0, s.Captions);
        Assert.Equal(0, s.Fader);
    }

    [Fact]
    public void EndsWithIncomingInSlotAndOutgoingGone()
    {
        var s = At(6, 6);
        Assert.Equal(Slot.X, s.Incoming.X, 9); Assert.Equal(Slot.Y, s.Incoming.Y, 9);
        Assert.Equal(Slot.Width, s.Incoming.Width, 9); Assert.Equal(Slot.Height, s.Incoming.Height, 9);
        Assert.Equal(1, s.IncomingOpacity, 9);
        Assert.Equal(0, s.OutgoingOpacity, 9);
        Assert.Equal(0, s.Beams);
        Assert.Equal(0, s.Captions);
        Assert.Equal(1, s.Fader);
    }

    [Fact]
    public void PairIsCentredLargeAndLeavesRoomForTheCrossfader()
    {
        var (left, right, bridge) = MixScene.Pair(Stage, Viewport);
        // Larger than the compact slot it replaces (530 px in the reported capture).
        Assert.True(left.Width > Slot.Width * 1.1, $"cover {left.Width:0}");
        Assert.Equal(left.Width, right.Width, 9);
        Assert.Equal(Stage.Height * MixScene.MaxHeightShare, left.Width, 9);
        // Centred on the viewport, with the bridge exactly between the covers.
        Assert.Equal(Viewport - right.Right, left.X, 9);
        Assert.Equal(left.Right, bridge.X, 9);
        Assert.Equal(right.X, bridge.Right, 9);
        Assert.True(bridge.Width >= MixScene.BridgeMin);
        // Cover plus caption centred in the stage.
        Assert.Equal(Stage.Y + Stage.Height / 2, left.Y + (left.Height + MixScene.CaptionSpace) / 2, 9);
    }

    [Fact]
    public void NarrowAndShortStagesShrinkThePairInsideTheMargins()
    {
        var (left, right, bridge) = MixScene.Pair(new(0, 90, 1100, 900), 1100);
        Assert.True(left.X >= 1100 * MixScene.StageMargin - 1e-9);
        Assert.True(right.Right <= 1100 * (1 - MixScene.StageMargin) + 1e-9);
        Assert.True(bridge.Width >= MixScene.BridgeMin - 1e-9);

        var shortStage = new MixScene.Box(0, 80, 1920, 420);
        var (low, _, _) = MixScene.Pair(shortStage, 1920);
        Assert.True(low.Bottom + MixScene.CaptionSpace <= shortStage.Bottom + 1e-9);
        Assert.True(low.Y >= shortStage.Y - 1e-9);
    }

    [Fact]
    public void RestingCoversFollowTheEqualPowerGains()
    {
        var (left, right, _) = MixScene.Pair(Stage, Viewport);
        // A quarter in: the outgoing deck is louder, so its cover is larger and brighter than the incoming one.
        var early = At(1.5, 6);
        Assert.True(early.OutgoingGain > early.IncomingGain);
        Assert.True(early.Outgoing.Width > early.Incoming.Width);
        Assert.True(early.OutgoingOpacity > early.IncomingOpacity);
        // Halfway: equal gains, equal covers, each shrunk about its own centre.
        var middle = At(3, 6);
        Assert.Equal(middle.OutgoingGain, middle.IncomingGain, 9);
        Assert.Equal(middle.Outgoing.Width, middle.Incoming.Width, 9);
        Assert.Equal(left.X + left.Width / 2, middle.Outgoing.X + middle.Outgoing.Width / 2, 9);
        Assert.Equal(right.Y + right.Height / 2, middle.Incoming.Y + middle.Incoming.Height / 2, 9);
        Assert.Equal(1, middle.Beams);
        Assert.Equal(1, middle.Captions);
        Assert.Equal(0.5, middle.Fader, 9);
        // Late: the incoming cover leads.
        var late = At(4.5, 6);
        Assert.True(late.Incoming.Width > late.Outgoing.Width);
        Assert.True(late.Incoming.Width <= right.Width + 1e-9 && late.Outgoing.Width >= left.Width * (1 - MixScene.DepthScale) - 1e-9);
    }

    [Fact]
    public void CaptionsLeaveBeforeTheIncomingCoverGrowsBack()
    {
        double d = 6, e = MixScene.PhaseSeconds(d);
        Assert.Equal(0, At(d - 0.7 * e, d).Captions, 9);
        Assert.Equal(1, At(e, d).Captions, 9);
    }

    [Fact]
    public void IncomingCoverWaitsForTheLyricsToLeave()
    {
        double d = 6, e = MixScene.PhaseSeconds(d);
        Assert.Equal(0, At(MixScene.ArriveShare * e, d).IncomingOpacity, 9);
        Assert.True(At(MixScene.ArriveShare * e + 0.05, d).IncomingOpacity > 0);
    }

    [Fact]
    public void GrowTracksTheWayBackToTheSlot()
    {
        double d = 6, e = MixScene.PhaseSeconds(d), growStart = d - 0.7 * e;
        Assert.Equal(0, MixScene.Grow(growStart, d), 9);
        Assert.Equal(0, MixScene.Grow(e, d), 9);
        Assert.Equal(1, MixScene.Grow(d, d), 9);
        Assert.Equal(0, MixScene.Grow(double.NaN, d));
        Assert.Equal(0, MixScene.Grow(1, 0));
        // The picture's info and lyrics return during the grow, after the captions have left.
        Assert.True(MixScene.InfoLands is > 0 and < 1 && MixScene.LyricsLand > MixScene.InfoLands && MixScene.LyricsLand < 1);
        double infoAt = growStart + MixScene.InfoLands * 0.7 * e;
        Assert.Equal(0, At(infoAt, d).Captions, 9);
        // By the time the lyrics return the cover is close to the slot.
        var lyrics = At(growStart + MixScene.LyricsLand * 0.7 * e, d);
        Assert.True(lyrics.Incoming.X - Slot.X < 0.1 * (MixScene.Pair(Stage, Viewport).Right.X - Slot.X));
    }

    [Fact]
    public void ShortMixFinishesEnteringBeforeItStartsLeaving()
    {
        const double d = MixScene.MinPresentSeconds;
        double e = MixScene.PhaseSeconds(d);
        Assert.True(e < d - e);
        var rest = At(e, d);
        Assert.Equal(1, rest.Beams);
        var (left, right, _) = MixScene.Pair(Stage, Viewport);
        Assert.Equal(left.Scaled(MixScene.Depth(rest.OutgoingGain)), rest.Outgoing);
        Assert.Equal(right.Scaled(MixScene.Depth(rest.IncomingGain)), rest.Incoming);
    }

    [Theory]
    [InlineData(1.5)]
    [InlineData(6)]
    [InlineData(12)]
    public void MovesContinuouslyWithoutJumps(double d)
    {
        var previous = At(0, d);
        for (double t = 0.001; t <= d + 1e-9; t += 0.001)
        {
            var s = At(t, d);
            Assert.True(Math.Abs(s.Outgoing.X - previous.Outgoing.X) < 14, $"outgoing jump at {t}");
            Assert.True(Math.Abs(s.Incoming.X - previous.Incoming.X) < 14, $"incoming jump at {t}");
            Assert.True(Math.Abs(s.Incoming.Width - previous.Incoming.Width) < 4, $"incoming size jump at {t}");
            Assert.True(Math.Abs(s.OutgoingOpacity - previous.OutgoingOpacity) < 0.05, $"outgoing opacity jump at {t}");
            Assert.True(Math.Abs(s.IncomingOpacity - previous.IncomingOpacity) < 0.05, $"incoming opacity jump at {t}");
            Assert.True(Math.Abs(s.Captions - previous.Captions) < 0.05, $"captions jump at {t}");
            previous = s;
        }
    }

    [Fact]
    public void ClampsOutOfRangeTimes()
    {
        Assert.Equal(At(0, 6), At(-2, 6));
        Assert.Equal(At(6, 6), At(9, 6));
        Assert.Equal(At(0, 6), MixScene.Frame(double.NaN, 6, Slot, Stage, Viewport));
        Assert.True(MixScene.Presents(1.5));
        Assert.False(MixScene.Presents(1.49));
    }
}
