namespace Openfy.Core;

/// <summary>
/// Big Picture two-cover AutoMix/Crossfade scene: the outgoing cover shrinks to the left, the incoming one
/// arrives from the right edge, both rest side by side across the stage, then the outgoing leaves to the left
/// and the incoming grows back to the full slot. Paced by the real mix progress, not by a clock of its own.
/// Windows-only for now; port it with a shared fixture when Web/Android adopt it (it is not part of
/// <see cref="Immersive"/>, whose values must match BIG_PICTURE in TypeScript).
/// </summary>
public static class MixScene
{
    /// <summary>Shorter mixes keep the existing scene fade.</summary>
    public const double MinPresentSeconds = 1.5;
    /// <summary>Enter and exit last min(cap, share of the mix) each.</summary>
    public const double MaxPhaseSeconds = 1.0, PhaseShare = 0.3;
    /// <summary>
    /// Each cover of the pair keeps 85 % of the slot side. The pair spreads across the stage: the left cover on the
    /// slot's left edge, the right one mirrored on the right margin, at least 8 % of a cover apart.
    /// </summary>
    public const double PairScale = 0.85, PairMinGap = 0.08;
    /// <summary>The margins follow the slot's left edge, capped at 10 % of the viewport (centred layouts).</summary>
    public const double PairMaxMargin = 0.10;
    public const int BeamsFadeMilliseconds = 600;
    public const double VeilOpacity = 0.30, BeamAlpha = 0.10;

    public readonly record struct Box(double X, double Y, double Width, double Height);

    public readonly record struct State(Box Outgoing, double OutgoingOpacity, Box Incoming, double IncomingOpacity, double Beams);

    /// <summary>Length of the enter (and exit) phase for a mix of <paramref name="durationSec"/>.</summary>
    public static double PhaseSeconds(double durationSec) =>
        double.IsFinite(durationSec) && durationSec > 0 ? Math.Min(MaxPhaseSeconds, PhaseShare * durationSec) : 0;

    /// <summary>True when a mix of <paramref name="durationSec"/> is long enough for the two-cover scene.</summary>
    public static bool Presents(double durationSec) => double.IsFinite(durationSec) && durationSec >= MinPresentSeconds;

    /// <summary>
    /// Left and right cover of the resting pair, spread across a viewport of <paramref name="viewportWidth"/> with
    /// symmetric margins and centred vertically on <paramref name="slot"/>; smaller when the stage is too narrow.
    /// </summary>
    public static (Box Left, Box Right) Pair(Box slot, double viewportWidth)
    {
        double vw = double.IsFinite(viewportWidth) && viewportWidth > 0 ? viewportWidth : slot.X + slot.Width;
        double margin = Math.Clamp(slot.X, 0, vw * PairMaxMargin), span = Math.Max(0, vw - 2 * margin);
        double side = Math.Min(Math.Min(slot.Width, slot.Height) * PairScale, span / (2 + PairMinGap));
        double y = slot.Y + (slot.Height - side) / 2;
        return (new Box(margin, y, side, side), new Box(margin + span - side, y, side, side));
    }

    /// <summary>
    /// The scene at <paramref name="elapsedSec"/> into a mix of <paramref name="durationSec"/>. <paramref name="slot"/>
    /// and the result share the viewport's coordinates; the incoming cover always enters from its right edge
    /// (<paramref name="viewportWidth"/>) and the outgoing one leaves past x = 0.
    /// </summary>
    public static State Frame(double elapsedSec, double durationSec, Box slot, double viewportWidth)
    {
        if (!double.IsFinite(durationSec) || durationSec <= 0) return new State(slot, 0, slot, 1, 0);
        double d = durationSec, t = double.IsFinite(elapsedSec) ? Math.Clamp(elapsedSec, 0, d) : 0;
        double e = PhaseSeconds(d), x = e;
        var (left, right) = Pair(slot, viewportWidth);
        var offRight = right with { X = Math.Max(viewportWidth, right.X + right.Width) };

        Box outgoing;
        double outgoingOpacity = 1;
        double exitStart = d - x, outEnd = d - 0.3 * x;
        if (t <= 0.6 * e) outgoing = Lerp(slot, left, EaseOutCubic(Unit(t, 0, 0.6 * e)));
        else if (t < exitStart) outgoing = left;
        else
        {
            double u = EaseInCubic(Unit(t, exitStart, outEnd));
            outgoing = left with { X = Mix(left.X, -left.Width, u) };
            outgoingOpacity = 1 - u;
        }

        Box incoming;
        double growStart = d - 0.7 * x;
        if (t < growStart)
            incoming = Lerp(offRight, right, EaseOutCubic(Unit(t, 0.3 * e, e)));
        else incoming = Lerp(right, slot, EaseInOutCubic(Unit(t, growStart, d)));

        double beams = e > 0 ? Math.Clamp(Math.Min(t / e, (d - t) / x), 0, 1) : 0;
        return new State(outgoing, outgoingOpacity, incoming, 1, beams);
    }

    static double Unit(double t, double from, double to) => to <= from ? (t >= to ? 1 : 0) : Math.Clamp((t - from) / (to - from), 0, 1);
    static double Mix(double a, double b, double u) => a + (b - a) * u;
    static Box Lerp(Box a, Box b, double u) => new(Mix(a.X, b.X, u), Mix(a.Y, b.Y, u), Mix(a.Width, b.Width, u), Mix(a.Height, b.Height, u));
    static double EaseOutCubic(double u) => 1 - Math.Pow(1 - u, 3);
    static double EaseInCubic(double u) => u * u * u;
    static double EaseInOutCubic(double u) => u < 0.5 ? 4 * u * u * u : 1 - Math.Pow(-2 * u + 2, 3) / 2;
}
