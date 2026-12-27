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
        Assert.Equal(0.6, middle.Fader, 9);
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
        Assert.Equal(0.0625, MixScene.Grow(growStart + 0.175 * e, d), 9);
    }

    [Theory]
    [InlineData(1.0)]
    [InlineData(1.5)]
    [InlineData(6)]
    [InlineData(12)]
    public void InfoWaitsUntilTheEasedCoverIsNearTheSlot(double d)
    {
        double phase = MixScene.PhaseSeconds(d);
        var slot = Slot with { X = MixScene.Pair(Stage, Viewport).Right.X - 600 };
        bool info = false, lyrics = false;
        for (int i = 0; i <= 1000; i++) {
            double t = d - phase * (1 - i / 1000.0);
            double grow = MixScene.Grow(t, d);
            if (grow < MixScene.InfoLands) continue;
            var state = MixScene.Frame(t, d, slot, Stage, Viewport);
            Assert.InRange(Math.Abs(state.Incoming.X - slot.X), 0, 24);
            Assert.Equal(0, state.Captions, 9);
            if (grow >= MixScene.LyricsLand) { Assert.True(info); lyrics = true; }
            info = true;
        }
        Assert.True(lyrics);
    }

    [Theory]
    [InlineData(1.0, 0.05)]
    [InlineData(1.5, 0.05)]
    [InlineData(6, 0.016)]
    [InlineData(12, 0.033)]
    public void AdvancedFirstReportStartsAtZeroAndCatchesUpWithoutSnapping(double d, double dt)
    {
        double t = MixScene.StepClock(null, d, d, dt);
        Assert.Equal(0, t);
        double phase = MixScene.PhaseSeconds(d);
        for (int i = 0; i < 2000 && t < d; i++) {
            double next = MixScene.StepClock(t, d, d, dt);
            double limit = t < phase ? 1.6 : next > d - phase ? 1.35 : 3;
            Assert.InRange(next - t, 0, dt * limit + 1e-9);
            if (next == d) Assert.InRange(Math.Abs(At(t, d).Incoming.X - Slot.X), 0, 2);
            t = next;
        }
        Assert.Equal(d, t);
        Assert.Equal(Slot.X, At(t, d).Incoming.X, 9);
    }

    [Fact]
    public void JitteryMixerReportsKeepRestAndLandingStepsWithinTwentyFivePercent()
    {
        const double d = 12, dt = 1.0 / 60, block = 0.05;
        double phase = MixScene.PhaseSeconds(d);
        double reported = 0.2, received = 0;
        double t = MixScene.StepClock(null, reported, d, dt);
        Assert.Equal(0, t);
        int report = 1, rest = 0, landing = 0;
        double lastStep = dt;
        for (int frame = 1; frame <= 12 * 60 && t < d; frame++) {
            double now = frame * dt;
            double arrival = report * block + (report % 2 == 0 ? -0.01 : 0.01);
            if (now >= arrival) {
                reported = Math.Min(d, 0.2 + report++ * block);
                received = now;
            }
            double estimate = reported + Math.Clamp(now - received, 0, 0.1);
            double next = MixScene.StepClock(t, estimate, d, dt);
            double step = next - t;
            // The last partial step is clipped to the exact duration.
            if (t >= phase && next < d) {
                Assert.InRange(step, 0.75 * dt, 1.25 * dt);
                Assert.InRange(Math.Abs(step - lastStep), 0, 0.25 * dt);
                if (t < d - phase) rest++;
                else landing++;
            }
            lastStep = step;
            t = next;
        }
        Assert.True(rest > 500 && landing > 50);
        Assert.Equal(d, t);
    }

    [Fact]
    public void StalledEstimateAllowsOnlyFiftyMillisecondsOfLead()
    {
        double t = 2;
        for (int i = 0; i < 60; i++) t = MixScene.StepClock(t, 2, 6, 1.0 / 60);
        Assert.Equal(2.05, t, 9);
    }

    [Fact]
    public void SlowFramesAreCappedAndOldReportsCannotRewindTheClock()
    {
        Assert.Equal(0.05 * 1.6, MixScene.StepClock(0, 4, 6, 2), 9);
        Assert.Equal(5.2 + 0.05 * 1.35, MixScene.StepClock(5.2, 6, 6, 2), 9);
        Assert.Equal(2, MixScene.StepClock(2, 1, 6, 0.016));
        Assert.Equal(2, MixScene.StepClock(2, 5, 6, -1));
    }

    [Fact]
    public void FaderReachesTheEndAsCaptionsStartFadingWithoutChangingGains()
    {
        const double d = 6;
        double exit = d - MixScene.PhaseSeconds(d);
        Assert.True(At(exit - 0.01, d).Fader < 1);
        Assert.Equal(1, At(exit, d).Fader);
        Assert.Equal(1, At(exit, d).Captions, 9);
        Assert.True(At(exit + 0.01, d).Captions < 1);
        Assert.Equal(Math.Sin(exit / d * Math.PI / 2), At(exit, d).IncomingGain, 9);
    }

    [Fact]
    public void CoverAndBeamOpacityFollowSmoothStep()
    {
        const double quarter = 0.15625;
        Assert.Equal(quarter, At(0.25, 6).Beams, 9);
        Assert.Equal(quarter, At(5.75, 6).Beams, 9);
        var entering = At(0.25 + 0.55 / 4, 6);
        Assert.Equal(quarter * MixScene.Dim(entering.IncomingGain), entering.IncomingOpacity, 9);
        var leaving = At(5 + 0.7 / 4, 6);
        Assert.Equal((1 - quarter) * MixScene.Dim(leaving.OutgoingGain), leaving.OutgoingOpacity, 9);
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
    [InlineData(1.0)]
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
        Assert.True(MixScene.Presents(1.0));
        Assert.False(MixScene.Presents(0.999));
    }

    [Theory]
    [InlineData(24)]
    [InlineData(60)]
    [InlineData(100)]
    [InlineData(144)]
    [InlineData(240)]
    [InlineData(360)]
    public void JitteryMixerReportsStaySmoothAcrossRefreshRatesAndPowerSaving(double hz)
    {
        const double d = 10, block = 0.05;
        double dt = 1.0 / hz, phase = MixScene.PhaseSeconds(d);
        double reported = 0.15, received = 0;
        double t = MixScene.StepClock(null, reported, d, dt);
        Assert.Equal(0, t);
        int report = 1, rest = 0, landing = 0;
        double lastStep = dt;
        int totalFrames = (int)Math.Ceiling(d * hz) + 10;
        for (int frame = 1; frame <= totalFrames && t < d; frame++)
        {
            double now = frame * dt;
            double arrival = report * block + (report % 2 == 0 ? -0.01 : 0.01);
            if (now >= arrival)
            {
                reported = Math.Min(d, 0.15 + report++ * block);
                received = now;
            }
            double estimate = reported + Math.Clamp(now - received, 0, 0.1);
            double next = MixScene.StepClock(t, estimate, d, dt);
            double step = next - t;
            if (t >= phase && next < d)
            {
                Assert.InRange(step, 0.75 * dt, 1.25 * dt);
                Assert.InRange(Math.Abs(step - lastStep), 0, 0.25 * dt);
                if (t < d - phase) rest++;
                else landing++;
            }
            lastStep = step;
            t = next;
        }
        Assert.True(rest > hz * 5 && landing > hz * 0.5);
        Assert.Equal(d, t);
    }

    [Fact]
    public void SummarizePacingCountsDropsAgainstEffectiveTargetFps()
    {
        Assert.Equal(new MixScene.Pacing(0, 0, 0, 0, 0, 0), MixScene.SummarizePacing([], 240));

        // 24 FPS power-saving mode: ~41.67 ms frames must not count as drops.
        double[] powerSaving = [0.041, 0.042, 0.0415, 0.042, 0.0418, 0.070];
        var saved = MixScene.SummarizePacing(powerSaving, 24);
        Assert.Equal(6, saved.Frames);
        Assert.InRange(saved.ActualFps, 20, 23);
        Assert.Equal(1, saved.Drops); // Only 70 ms exceeds 1.5 / 24 = 62.5 ms.
        Assert.Equal(70, saved.MaxMs, 6);

        // High-refresh display (240 Hz): 4.17 ms frames are smooth; 10 ms counts as a drop (> 6.25 ms).
        double[] highRefresh = [0.0041, 0.0042, 0.0042, 0.0041, 0.010];
        var fast = MixScene.SummarizePacing(highRefresh, 240);
        Assert.Equal(5, fast.Frames);
        Assert.Equal(1, fast.Drops);
        Assert.Equal(4.2, fast.MedianMs, 6);
        Assert.Equal(10, fast.MaxMs, 6);
    }

    public static TheoryData<int, bool, double, double, double, double, double> Arrangements()
    {
        var data = new TheoryData<int, bool, double, double, double, double, double>();
        foreach (int a in new[] { 0, 1, 2 })
        {
            data.Add(a, true, 0, 96, 390, 580, 390);
            data.Add(a, true, 0, 96, 412, 643, 412);
            data.Add(a, true, 0, 80, 360, 400, 360);
            data.Add(a, false, 0, 100, 1901, 942, 1901);
            data.Add(a, false, 0, 56, 915, 300, 915);
        }
        return data;
    }

    static bool Overlaps(MixScene.Box a, MixScene.Box b) =>
        a.X < b.Right - 1e-6 && b.X < a.Right - 1e-6 && a.Y < b.Bottom - 1e-6 && b.Y < a.Bottom - 1e-6;

    [Theory]
    [MemberData(nameof(Arrangements))]
    public void ArrangementsStayOnStageAndCaptionsClearTheOtherCover(int arrangement, bool portrait,
        double x, double y, double w, double h, double vw)
    {
        var a = (MixScene.Arrangement)arrangement;
        var stage = new MixScene.Box(x, y, w, h);
        var l = MixScene.Arrange(a, portrait, stage, vw);
        foreach (var box in new[] { l.Left, l.Right, l.Bridge, l.LeftCaption, l.RightCaption })
        {
            Assert.True(box.X >= -1e-6 && box.Right <= vw + 1e-6, $"{a}: {box} leaves the viewport");
            Assert.True(box.Y >= stage.Y - 1e-6 && box.Bottom <= stage.Bottom + 1e-6, $"{a}: {box} leaves the stage");
        }
        Assert.Equal(l.Left.Width, l.Right.Width, 9);
        Assert.False(Overlaps(l.LeftCaption, l.Right), $"{a}: outgoing caption covers the incoming cover");
        Assert.False(Overlaps(l.RightCaption, l.Left), $"{a}: incoming caption covers the outgoing cover");
        Assert.False(Overlaps(l.Bridge, l.Left) || Overlaps(l.Bridge, l.Right), $"{a}: crossfader covers a cover");
        if (a == MixScene.Arrangement.Diagonal)
        {
            Assert.True(l.ShowRoles);
            Assert.Equal(l.Left.Width * MixScene.DiagonalOverlapShare, l.Left.Bottom - l.Right.Y, 9);
            Assert.True(l.Right.X > l.Left.X && l.Right.Right > l.Left.Right);
        }
        else
        {
            Assert.False(l.ShowRoles);
            Assert.False(Overlaps(l.Left, l.Right), $"{a}: covers overlap");
        }
        if (a == MixScene.Arrangement.Stacked)
            Assert.True(l.Bridge.Y >= l.Left.Y + l.Left.Height - 1e-6 && l.Bridge.Bottom <= l.Right.Y + 1e-6);
    }

    [Fact]
    public void DiagonalHandsDepthToIncomingAtTheMidpoint()
    {
        double c = Math.Cos(Math.PI / 4);
        Assert.False(MixScene.IncomingInFront(MixScene.Arrangement.Diagonal, 0.8, 0.6));
        Assert.True(MixScene.IncomingInFront(MixScene.Arrangement.Diagonal, c, c));
        Assert.False(MixScene.IncomingInFront(MixScene.Arrangement.Pair, 0, 1));
        Assert.False(MixScene.IncomingInFront(MixScene.Arrangement.Stacked, 0, 1));
    }

    [Fact]
    public void PairArrangementMatchesTheExistingGeometry()
    {
        Assert.Equal(MixScene.Pair(Stage, Viewport), MixScene.Arrange(MixScene.Arrangement.Pair, false, Stage, Viewport));
        var phone = new MixScene.Box(0, 96, 390, 580);
        Assert.Equal(MixScene.PortraitPair(phone, 390), MixScene.Arrange(MixScene.Arrangement.Pair, true, phone, 390));
        Assert.Equal(At(2, 6), MixScene.FrameFor(MixScene.Arrangement.Pair, false, 2, 6, Slot, Stage, Viewport));
    }

    [Fact]
    public void UnknownKeysFallBackToPair()
    {
        Assert.Equal(MixScene.Arrangement.Pair, MixScene.ParseArrangement(null));
        Assert.Equal(MixScene.Arrangement.Pair, MixScene.ParseArrangement("columns"));
        Assert.Equal(MixScene.Arrangement.Diagonal, MixScene.ParseArrangement(" Diagonal "));
        Assert.Equal("stacked", MixScene.ArrangementKey(MixScene.ParseArrangement("stacked")));
    }
}
