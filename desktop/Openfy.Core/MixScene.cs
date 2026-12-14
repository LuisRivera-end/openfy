namespace Openfy.Core;

/// <summary>
/// Big Picture "Cruce" scene while AutoMix/Crossfade mixes two songs. The outgoing cover leaves the slot for the
/// left half of a centred pair and the incoming one arrives from the right edge; while both rest, each cover's size
/// and brightness follow its equal-power gain (the fading song recedes, the arriving one comes forward) and a
/// crossfader between them shows how far the mix has gone. Then the outgoing drifts out to the left and the incoming
/// grows back to the slot. Paced by the real mix progress, not by a clock of its own. In portrait (phone) viewports,
/// <see cref="PortraitPair"/> and <see cref="PortraitFrame"/> keep the two covers side by side and place the crossfader
/// full width underneath them.
/// Twins: shared/utils/mix-scene.ts and Android ui/MixScene.kt, pinned by tests/fixtures/mix-scene-contract.json
/// (it is not part of <see cref="Immersive"/>).
/// </summary>
public static class MixScene
{
    /// <summary>Shorter mixes keep the existing scene fade.</summary>
    public const double MinPresentSeconds = 1.5;
    /// <summary>Enter and exit last min(cap, share of the mix) each.</summary>
    public const double MaxPhaseSeconds = 1.0, PhaseShare = 0.3;
    /// <summary>The pair is centred on the viewport, keeping at least 6 % of its width on each side.</summary>
    public const double StageMargin = 0.06;
    /// <summary>The crossfader between the covers takes half a cover side, never less than 168 px.</summary>
    public const double BridgeShare = 0.5, BridgeMin = 168;
    /// <summary>A cover side is at most 66 % of the stage height, and cover plus caption always fit the stage.</summary>
    public const double MaxHeightShare = 0.66;
    /// <summary>Room under each cover for its title and artist, and the gap above them.</summary>
    public const double CaptionSpace = 76, CaptionGap = 18;
    /// <summary>A silent deck rests at 88 % of the pair size and 55 % opacity; a full one at 100 %.</summary>
    public const double DepthScale = 0.12, DepthDim = 0.45;
    /// <summary>Largest bass pulse of the louder cover (the view scales by 1 + PulseScale × bass × gain).</summary>
    public const double PulseScale = 0.02;
    /// <summary>The incoming cover starts to arrive after a quarter of the enter phase, once the lyrics have left.</summary>
    public const double ArriveShare = 0.25;
    /// <summary>
    /// How far the incoming cover has grown back (see <see cref="Grow"/>) when the picture's title and mini progress
    /// return under the slot, and when the lyrics return beside it (the cover has cleared their column by then).
    /// </summary>
    public const double InfoLands = 0.98, LyricsLand = 0.997;
    public const double VeilOpacity = 0.30, BeamAlpha = 0.12;
    /// <summary>Portrait (phone) pair: covers side by side, the crossfader full width underneath.</summary>
    public const double PortraitPairGap = 18, PortraitCaptionSpace = 50, PortraitCaptionGap = 10,
        PortraitBridgeGap = 28, PortraitBridgeHeight = 128, PortraitMaxHeightShare = 0.44, PortraitFootRoom = 24;

    public readonly record struct Box(double X, double Y, double Width, double Height)
    {
        public double Right => X + Width;
        public double Bottom => Y + Height;
        /// <summary>The box scaled by <paramref name="k"/> about its centre.</summary>
        public Box Scaled(double k) => new(X + Width * (1 - k) / 2, Y + Height * (1 - k) / 2, Width * k, Height * k);
    }

    /// <summary>
    /// One frame. <c>OutgoingGain</c>/<c>IncomingGain</c> are the equal-power levels (cos/sin of the mix position),
    /// <c>Fader</c> the cap position (0..1 before captions fade), <c>Beams</c> the light beams and veil, <c>Captions</c> the
    /// captions and crossfader (they leave before the incoming cover grows back).
    /// </summary>
    public readonly record struct State(
        Box Outgoing, double OutgoingOpacity, Box Incoming, double IncomingOpacity,
        double Beams, double Captions, double Fader, double OutgoingGain, double IncomingGain);

    /// <summary>The resting pair and the room between them for the crossfader.</summary>
    public readonly record struct Layout(Box Left, Box Right, Box Bridge);

    /// <summary>Length of the enter (and exit) phase for a mix of <paramref name="durationSec"/>.</summary>
    public static double PhaseSeconds(double durationSec) =>
        double.IsFinite(durationSec) && durationSec > 0 ? Math.Min(MaxPhaseSeconds, PhaseShare * durationSec) : 0;

    /// <summary>True when a mix of <paramref name="durationSec"/> is long enough for the two-cover scene.</summary>
    public static bool Presents(double durationSec) => double.IsFinite(durationSec) && durationSec >= MinPresentSeconds;

    /// <summary>Frame pacing summary for a mix scene (used by diagnostics and QA).</summary>
    public readonly record struct Pacing(int Frames, double ActualFps, double MedianMs, double P95Ms, double MaxMs, int Drops);

    /// <summary>Time constant (seconds) for pulling the visual clock toward WASAPI progress reports, independent of frame rate.</summary>
    public const double ClockPullTauSeconds = 0.16;

    /// <summary>
    /// Summarises inter-frame intervals (in seconds) against <paramref name="targetFps"/> (native monitor refresh rate
    /// or 24 FPS in power-saving mode). A frame counts as dropped when its interval exceeds 1.5× the target frame time.
    /// </summary>
    public static Pacing SummarizePacing(ReadOnlySpan<double> intervals, double targetFps)
    {
        if (intervals.Length == 0) return new(0, 0, 0, 0, 0, 0);
        double[] sorted = new double[intervals.Length];
        double total = 0;
        double dropThreshold = double.IsFinite(targetFps) && targetFps > 0 ? 1.5 / targetFps : 0.025;
        int drops = 0;
        for (int i = 0; i < intervals.Length; i++) {
            double v = intervals[i];
            sorted[i] = v;
            total += v;
            if (v > dropThreshold) drops++;
        }
        Array.Sort(sorted);
        double fps = total > 0 ? intervals.Length / total : 0;
        double medianMs = sorted[sorted.Length / 2] * 1000;
        double p95Ms = sorted[(int)Math.Min(sorted.Length - 1, Math.Ceiling(sorted.Length * 0.95) - 1)] * 1000;
        double maxMs = sorted[^1] * 1000;
        return new(intervals.Length, fps, medianMs, p95Ms, maxMs, drops);
    }

    /// <summary>Advance from the last presented frame. A null clock always presents the start first.</summary>
    public static double StepClock(double? previous, double estimate, double duration, double dt)
    {
        if (previous is not double t || !Presents(duration) || !double.IsFinite(t)) return 0;
        t = Math.Clamp(t, 0, duration);
        if (!double.IsFinite(dt) || dt <= 0 || !double.IsFinite(estimate)) return t;
        dt = Math.Min(dt, 0.05);
        double phase = PhaseSeconds(duration), exit = duration - phase;
        double target = Math.Clamp(estimate, 0, duration);
        // Filter late reports without freezing a frame. A stalled estimate still stops us within 50 ms.
        double ceiling = Math.Clamp(target + 0.05, t, duration);
        // Recover larger delays only while the pair rests. Never spend that extra step in the exit.
        double speed = t < phase ? 1.6 : t < exit ? 3 : 1.35;
        // Frame-rate-independent pull so 24 FPS power-saving and 60..360+ Hz displays react identically in real time.
        double pull = 1 - Math.Exp(-dt / ClockPullTauSeconds);
        double step = Math.Clamp(dt + pull * (target - t - dt), 0, speed * dt);
        if (t < exit && t + step > exit) step = Math.Min(step, 1.35 * dt);
        // Sample the flat end of the cubic even on short mixes with a slow final frame.
        double settle = duration - 0.06 * 0.7 * phase;
        double next = Math.Min(ceiling, t + step);
        return t < settle && next >= duration ? settle : next;
    }

    /// <summary>
    /// The resting pair: two equal covers centred on a viewport of <paramref name="viewportWidth"/> with the
    /// crossfader between them, as large as the margins and <paramref name="stage"/> (the free height between the
    /// header and the dock, or the bottom edge in compact mode) allow; cover plus caption are centred in the stage.
    /// </summary>
    public static Layout Pair(Box stage, double viewportWidth)
    {
        double vw = double.IsFinite(viewportWidth) && viewportWidth > 0 ? viewportWidth : stage.Right;
        double available = Math.Max(0, vw * (1 - 2 * StageMargin));
        double side = Math.Min(Math.Min(available / (2 + BridgeShare), (available - BridgeMin) / 2),
            Math.Min(stage.Height * MaxHeightShare, stage.Height - CaptionSpace));
        side = Math.Max(1, side);
        double gap = Math.Max(BridgeMin, side * BridgeShare);
        double x = (vw - 2 * side - gap) / 2, y = stage.Y + (stage.Height - side - CaptionSpace) / 2;
        return new(new Box(x, y, side, side), new Box(x + side + gap, y, side, side), new Box(x + side, y, gap, side));
    }

    /// <summary>
    /// Portrait (phone) resting pair: two equal covers side by side centred on <paramref name="viewportWidth"/> with
    /// the crossfader full width underneath them, as large as the margins and <paramref name="stage"/> allow.
    /// </summary>
    public static Layout PortraitPair(Box stage, double viewportWidth)
    {
        double vw = double.IsFinite(viewportWidth) && viewportWidth > 0 ? viewportWidth : stage.Right;
        double available = Math.Max(0, vw * (1 - 2 * StageMargin));
        double side = Math.Max(1, Math.Min((available - PortraitPairGap) / 2,
            Math.Min(stage.Height * PortraitMaxHeightShare,
                stage.Height - PortraitCaptionSpace - PortraitBridgeGap - PortraitBridgeHeight - PortraitFootRoom)));
        double pairW = 2 * side + PortraitPairGap;
        double totalH = side + PortraitCaptionSpace + PortraitBridgeGap + PortraitBridgeHeight;
        double x = (vw - pairW) / 2, y = stage.Y + (stage.Height - totalH) / 2;
        return new(
            new Box(x, y, side, side),
            new Box(x + side + PortraitPairGap, y, side, side),
            new Box(x, y + side + PortraitCaptionSpace + PortraitBridgeGap, pairW, PortraitBridgeHeight));
    }

    /// <summary>
    /// The scene at <paramref name="elapsedSec"/> into a mix of <paramref name="durationSec"/>. <paramref name="slot"/>,
    /// <paramref name="stage"/> and the result share the viewport's coordinates; the incoming cover enters past its
    /// right edge (<paramref name="viewportWidth"/>).
    /// </summary>
    public static State Frame(double elapsedSec, double durationSec, Box slot, Box stage, double viewportWidth) =>
        FrameIn(Pair(stage, viewportWidth), elapsedSec, durationSec, slot, viewportWidth);

    /// <summary>
    /// The portrait (phone) scene at <paramref name="elapsedSec"/> into a mix of <paramref name="durationSec"/>,
    /// using <see cref="PortraitPair"/> for the resting covers.
    /// </summary>
    public static State PortraitFrame(double elapsedSec, double durationSec, Box slot, Box stage, double viewportWidth) =>
        FrameIn(PortraitPair(stage, viewportWidth), elapsedSec, durationSec, slot, viewportWidth);

    static State FrameIn(Layout pair, double elapsedSec, double durationSec, Box slot, double viewportWidth)
    {
        if (!double.IsFinite(durationSec) || durationSec <= 0) return new State(slot, 0, slot, 1, 0, 0, 1, 0, 1);
        double d = durationSec, t = double.IsFinite(elapsedSec) ? Math.Clamp(elapsedSec, 0, d) : 0;
        double e = PhaseSeconds(d), x = e;
        var (left, right, _) = pair;

        double angle = t / d * Math.PI / 2, outGain = Math.Cos(angle), inGain = Math.Sin(angle);
        var restOut = left.Scaled(Depth(outGain));
        var restIn = right.Scaled(Depth(inGain));
        double outDim = Dim(outGain), inDim = Dim(inGain);

        Box outgoing;
        double outgoingOpacity;
        double exitStart = d - x, outEnd = d - 0.3 * x;
        if (t <= 0.7 * e)
        {
            double u = EaseOutCubic(Unit(t, 0, 0.7 * e));
            outgoing = Lerp(slot, restOut, u);
            outgoingOpacity = Mix(1, outDim, u);
        }
        else if (t < exitStart) { outgoing = restOut; outgoingOpacity = outDim; }
        else
        {
            // A short drift to the left while it fades: a full trip off-screen reads as a cut.
            double drift = Unit(t, exitStart, outEnd), u = EaseInCubic(drift);
            var shrunk = restOut.Scaled(1 - 0.08 * u);
            outgoing = shrunk with { X = shrunk.X - 0.35 * restOut.Width * u };
            outgoingOpacity = outDim * (1 - SmoothStep(drift));
        }

        Box incoming;
        double incomingOpacity;
        double growStart = d - 0.7 * x;
        if (t < growStart)
        {
            var offRight = restIn with { X = Math.Max(viewportWidth, restIn.Right) };
            incoming = Lerp(offRight, restIn, EaseOutCubic(Unit(t, ArriveShare * e, e)));
            incomingOpacity = inDim * SmoothStep(Unit(t, ArriveShare * e, 0.8 * e));
        }
        else
        {
            double u = Grow(t, d);
            incoming = Lerp(restIn, slot, u);
            incomingOpacity = Mix(inDim, 1, u);
        }

        double beams = e > 0 ? Math.Clamp(Math.Min(t / e, (d - t) / x), 0, 1) : 0;
        double captions = e > 0 ? Math.Clamp(Math.Min((t - 0.4 * e) / (0.6 * e), (growStart - t) / (0.3 * x)), 0, 1) : 0;
        return new State(outgoing, outgoingOpacity, incoming, incomingOpacity, SmoothStep(beams), captions, Unit(t, 0, exitStart), outGain, inGain);
    }

    /// <summary>
    /// Progress (0..1, eased) of the incoming cover's way back to the slot at <paramref name="elapsedSec"/>: 0 while
    /// the pair rests, 1 when it lands.
    /// </summary>
    public static double Grow(double elapsedSec, double durationSec)
    {
        if (!double.IsFinite(durationSec) || durationSec <= 0 || !double.IsFinite(elapsedSec)) return 0;
        return EaseInOutCubic(Unit(elapsedSec, durationSec - 0.7 * PhaseSeconds(durationSec), durationSec));
    }

    /// <summary>Relative size of a resting cover whose deck plays at <paramref name="gain"/>.</summary>
    public static double Depth(double gain) => 1 - DepthScale * (1 - Math.Clamp(gain, 0, 1));
    /// <summary>Opacity of a resting cover whose deck plays at <paramref name="gain"/>.</summary>
    public static double Dim(double gain) => 1 - DepthDim * (1 - Math.Clamp(gain, 0, 1));

    static double Unit(double t, double from, double to) => to <= from ? (t >= to ? 1 : 0) : Math.Clamp((t - from) / (to - from), 0, 1);
    static double Mix(double a, double b, double u) => a + (b - a) * u;
    static Box Lerp(Box a, Box b, double u) => new(Mix(a.X, b.X, u), Mix(a.Y, b.Y, u), Mix(a.Width, b.Width, u), Mix(a.Height, b.Height, u));
    static double SmoothStep(double u) => u * u * (3 - 2 * u);
    static double EaseOutCubic(double u) => 1 - Math.Pow(1 - u, 3);
    static double EaseInCubic(double u) => u * u * u;
    static double EaseInOutCubic(double u) => u < 0.5 ? 4 * u * u * u : 1 - Math.Pow(-2 * u + 2, 3) / 2;
}
