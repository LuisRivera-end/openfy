using System.Text.Json;
using System.Text.Json.Serialization;
using Openfy.Core;
using Xunit;

public sealed class MixSceneContractTests
{
    private const double Tolerance = 1e-9;

    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        WriteIndented = true,
        DefaultIgnoreCondition = JsonIgnoreCondition.Never,
    };

    private sealed record BoxDto(double X, double Y, double Width, double Height)
    {
        public static BoxDto From(MixScene.Box box) => new(box.X, box.Y, box.Width, box.Height);
        public MixScene.Box ToBox() => new(X, Y, Width, Height);
    }

    private sealed record LayoutDto(BoxDto Left, BoxDto Right, BoxDto Bridge)
    {
        public static LayoutDto From(MixScene.Layout layout) => new(
            BoxDto.From(layout.Left),
            BoxDto.From(layout.Right),
            BoxDto.From(layout.Bridge));
    }

    private sealed record StateDto(
        BoxDto Outgoing,
        double OutgoingOpacity,
        BoxDto Incoming,
        double IncomingOpacity,
        double Beams,
        double Captions,
        double Fader,
        double OutgoingGain,
        double IncomingGain)
    {
        public static StateDto From(MixScene.State state) => new(
            BoxDto.From(state.Outgoing),
            state.OutgoingOpacity,
            BoxDto.From(state.Incoming),
            state.IncomingOpacity,
            state.Beams,
            state.Captions,
            state.Fader,
            state.OutgoingGain,
            state.IncomingGain);
    }

    private sealed record ConstantsDto(
        double MinPresentSeconds,
        double MaxPhaseSeconds,
        double PhaseShare,
        double StageMargin,
        double BridgeShare,
        double BridgeMin,
        double MaxHeightShare,
        double CaptionSpace,
        double CaptionGap,
        double DepthScale,
        double DepthDim,
        double PulseScale,
        double ArriveShare,
        double InfoLands,
        double LyricsLand,
        double VeilOpacity,
        double BeamAlpha,
        double PortraitPairGap,
        double PortraitCaptionSpace,
        double PortraitCaptionGap,
        double PortraitBridgeGap,
        double PortraitBridgeHeight,
        double PortraitMaxHeightShare,
        double PortraitFootRoom);

    private sealed record ArrangedLayoutDto(
        BoxDto Left, BoxDto Right, BoxDto Bridge, BoxDto LeftCaption, BoxDto RightCaption,
        string LeftCaptionAlign, string RightCaptionAlign, bool ShowRoles)
    {
        public static ArrangedLayoutDto From(MixScene.Layout l) => new(
            BoxDto.From(l.Left), BoxDto.From(l.Right), BoxDto.From(l.Bridge),
            BoxDto.From(l.LeftCaption), BoxDto.From(l.RightCaption),
            AlignKey(l.LeftCaptionAlign), AlignKey(l.RightCaptionAlign), l.ShowRoles);
    }

    private static string AlignKey(MixScene.CaptionAlign align) => align switch
    {
        MixScene.CaptionAlign.Start => "start",
        MixScene.CaptionAlign.End => "end",
        _ => "center",
    };

    private sealed record ArrangementConstantsDto(
        double DiagonalSideShare, double DiagonalOverlapShare, double DiagonalPocketGap, double DiagonalBridgeGap,
        double DiagonalBridgeHeight, double DiagonalFootRoom,
        double StackedMaxWidthShare, double StackedBridgeShare, double StackedBridgeMin, double StackedBridgeMinWidth,
        double StackedBridgeWidthShare, double StackedCaptionSpace, double StackedCaptionGap, double StackedVerticalPad,
        double LandscapeDiagonalBridgeGap, double LandscapeDiagonalBridgeMinWidth, double LandscapeDiagonalBridgeWidthShare,
        double LandscapeStackedBridgeMin,
        double LandscapeStackedWidthShare, double LandscapeStackedBridgeShare, double LandscapeStackedBridgeMinWidth,
        double LandscapeStackedBridgeWidthShare, double LandscapeStackedCaptionShare,
        double LandscapeStackedCaptionMin, double LandscapeStackedGap);

    private sealed record ArrangementKeyCase(string? Key, string Expected);
    private sealed record ArrangeCase(string Name, string Arrangement, bool Portrait, BoxDto Stage, double ViewportWidth,
        ArrangedLayoutDto Expected);
    private sealed record FrameForCase(string Name, string Arrangement, bool Portrait, double ElapsedSec, double DurationSec,
        BoxDto Slot, BoxDto Stage, double ViewportWidth, StateDto Expected);
    private sealed record InFrontCase(string Arrangement, double OutgoingGain, double IncomingGain, bool Expected);

    private sealed record PhaseSecondsCase(double DurationSec, double Expected);
    private sealed record PresentsCase(double DurationSec, bool Expected);
    private sealed record GainCase(double Gain, double Expected);
    private sealed record GrowCase(double ElapsedSec, double DurationSec, double Expected);
    private sealed record PairCase(string Name, BoxDto Stage, double ViewportWidth, LayoutDto Expected);
    private sealed record FrameCase(
        string Name,
        double ElapsedSec,
        double DurationSec,
        BoxDto Slot,
        BoxDto Stage,
        double ViewportWidth,
        StateDto Expected);
    private sealed record StepClockCase(
        string Name,
        double? Previous,
        double Estimate,
        double DurationSec,
        double Dt,
        double Expected);

    private sealed record MixSceneContract(
        double Tolerance,
        ConstantsDto Constants,
        List<PhaseSecondsCase> PhaseSeconds,
        List<PresentsCase> Presents,
        List<GainCase> Depth,
        List<GainCase> Dim,
        List<GrowCase> Grow,
        List<PairCase> Pair,
        List<FrameCase> Frame,
        List<StepClockCase> StepClock,
        List<PairCase> PortraitPair,
        List<FrameCase> PortraitFrame,
        ArrangementConstantsDto ArrangementConstants,
        List<ArrangementKeyCase> ParseArrangement,
        List<ArrangeCase> Arrange,
        List<FrameForCase> FrameFor,
        List<InFrontCase> IncomingInFront);

    private static string FindRepoRoot()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null)
        {
            if (File.Exists(Path.Combine(dir.FullName, "package.json")))
                return dir.FullName;
            dir = dir.Parent;
        }
        throw new InvalidOperationException($"Could not locate repo root (package.json) above {AppContext.BaseDirectory}.");
    }

    private static MixSceneContract BuildContract()
    {
        var constants = new ConstantsDto(
            MixScene.MinPresentSeconds,
            MixScene.MaxPhaseSeconds,
            MixScene.PhaseShare,
            MixScene.StageMargin,
            MixScene.BridgeShare,
            MixScene.BridgeMin,
            MixScene.MaxHeightShare,
            MixScene.CaptionSpace,
            MixScene.CaptionGap,
            MixScene.DepthScale,
            MixScene.DepthDim,
            MixScene.PulseScale,
            MixScene.ArriveShare,
            MixScene.InfoLands,
            MixScene.LyricsLand,
            MixScene.VeilOpacity,
            MixScene.BeamAlpha,
            MixScene.PortraitPairGap,
            MixScene.PortraitCaptionSpace,
            MixScene.PortraitCaptionGap,
            MixScene.PortraitBridgeGap,
            MixScene.PortraitBridgeHeight,
            MixScene.PortraitMaxHeightShare,
            MixScene.PortraitFootRoom);

        double[] durations = [-1, 0, 0.001, 0.999, 1.0, 1.19, 1.49, 1.5, 2, 3.33, 6, 12];
        var phaseSeconds = durations
            .Select(d => new PhaseSecondsCase(d, MixScene.PhaseSeconds(d)))
            .ToList();
        var presents = durations
            .Select(d => new PresentsCase(d, MixScene.Presents(d)))
            .ToList();

        double[] gains = [-0.5, 0, 0.25, 0.5, 1, 1.5];
        var depth = gains.Select(g => new GainCase(g, MixScene.Depth(g))).ToList();
        var dim = gains.Select(g => new GainCase(g, MixScene.Dim(g))).ToList();

        var grow = new List<GrowCase>();
        foreach (double d in new[] { 6.0, 2.5 })
        {
            double start = d - 0.7 * MixScene.PhaseSeconds(d);
            double[] times = [0, start - 0.01, start, start + 0.01, (start + d) / 2, d - 0.01, d, d + 1];
            foreach (double t in times)
                grow.Add(new GrowCase(t, d, MixScene.Grow(t, d)));
        }
        grow.Add(new GrowCase(0, 0, MixScene.Grow(0, 0)));

        var desktopStage = new MixScene.Box(0, 96, 1920, 840);
        var compactStage = new MixScene.Box(0, 60, 1280, 600);
        var androidStage = new MixScene.Box(0, 24, 915, 340);
        var tinyStage = new MixScene.Box(0, 16, 320, 200);

        var pair = new List<PairCase>
        {
            MakePair("desktop 1920x1080", desktopStage, 1920),
            MakePair("compact 1280x720", compactStage, 1280),
            MakePair("android landscape 915x412", androidStage, 915),
            MakePair("tiny 320x200", tinyStage, 320),
            MakePair("zero viewport fallback", desktopStage, 0),
        };

        var desktopSlot = new MixScene.Box(180, 200, 560, 560);
        var androidSlot = new MixScene.Box(40, 60, 280, 280);

        var frame = new List<FrameCase>();
        var viewports = new (string Label, MixScene.Box Slot, MixScene.Box Stage, double ViewportWidth)[]
        {
            ("desktop 1920x1080", desktopSlot, desktopStage, 1920),
            ("android 915x412", androidSlot, androidStage, 915),
        };

        foreach (var (label, slot, stage, vw) in viewports)
        {
            foreach (double d in new[] { 6.0, 2.5, 12.0 })
            {
                double e = MixScene.PhaseSeconds(d);
                var samples = new (string Phase, double Time)[]
                {
                    ("start", 0),
                    ("enter 0.2e", 0.2 * e),
                    ("enter 0.5e", 0.5 * e),
                    ("enter 0.7e", 0.7 * e),
                    ("enter 0.9e", 0.9 * e),
                    ("mid-rest", d / 2),
                    ("exit start", d - e),
                    ("mid-exit", d - 0.85 * e),
                    ("grow start", d - 0.7 * e),
                    ("mid-grow", d - 0.35 * e),
                    ("near end", d - 0.02),
                    ("end", d),
                };
                foreach (var (phase, t) in samples)
                {
                    frame.Add(new FrameCase(
                        $"{label} d={d}s {phase}",
                        t,
                        d,
                        BoxDto.From(slot),
                        BoxDto.From(stage),
                        vw,
                        StateDto.From(MixScene.Frame(t, d, slot, stage, vw))));
                }
            }
        }
        // Sample entry, rest, exit and landing at the shortest visible duration.
        foreach (double t in new[] { 0.15, 0.5, 0.895, 1.0 })
        {
            frame.Add(new FrameCase(
                $"one-second mix at {t}s", t, 1.0,
                BoxDto.From(androidSlot), BoxDto.From(androidStage), 915,
                StateDto.From(MixScene.Frame(t, 1.0, androidSlot, androidStage, 915))));
        }
        frame.Add(new FrameCase(
            "degenerate duration 0",
            0.5,
            0,
            BoxDto.From(desktopSlot),
            BoxDto.From(desktopStage),
            1920,
            StateDto.From(MixScene.Frame(0.5, 0, desktopSlot, desktopStage, 1920))));

        var stepClock = new List<StepClockCase>
        {
            MakeStep("null previous starts at 0", null, 0.4, 6, 0.016),
            MakeStep("null previous short mix", null, 0, 2.5, 0.016),
            MakeStep("zero dt holds clock", 1.2, 1.5, 6, 0),
            MakeStep("negative dt holds clock", 1.2, 1.5, 6, -1),
            MakeStep("large dt clamped to 0.05", 2.0, 4.0, 6, 0.2),
            MakeStep("clock advances on a one-second mix", 0.3, 0.5, 1.0, 0.016),
            MakeStep("non-presenting duration 0 returns 0", 0.0, 0.1, 0, 0.016),
            MakeStep("non-presenting duration 0.999 returns 0", 0.5, 0.6, 0.999, 0.016),
            MakeStep("enter normal pace", 0.3, 0.316, 6, 0.016),
            MakeStep("enter far ahead hits 1.6x cap", 0.3, 2.0, 6, 0.02),
            MakeStep("rest normal pace", 2.5, 2.516, 6, 0.016),
            MakeStep("rest far ahead hits 3x cap", 2.5, 5.0, 6, 0.02),
            MakeStep("exit normal pace", 5.2, 5.216, 6, 0.016),
            MakeStep("exit far ahead hits 1.35x cap", 5.2, 6.0, 6, 0.02),
            MakeStep("estimate slightly behind capped by ceiling", 2.0, 1.97, 6, 0.05),
            MakeStep("estimate far behind holds at previous", 2.0, 1.5, 6, 0.016),
            MakeStep("crossing into exit capped at 1.35x dt", 4.98, 5.9, 6, 0.02),
            MakeStep("settle sample near end on 1.5s mix", 1.46, 1.5, 1.5, 0.05),
            MakeStep("after settle reaches duration on 1.5s mix", 1.4811, 1.5, 1.5, 0.05),
            MakeStep("negative previous clamped to 0", -0.5, 0.2, 6, 0.016),
            MakeStep("previous above duration clamped", 7.0, 6.0, 6, 0.016),
            MakeStep("estimate above duration clamped", 5.95, 10.0, 6, 0.05),
        };

        var iphoneStage = new MixScene.Box(0, 96, 390, 580);
        var androidPortraitStage = new MixScene.Box(0, 96, 412, 643);
        var smallPhoneStage = new MixScene.Box(0, 96, 375, 403);
        var tinyPortraitStage = new MixScene.Box(0, 40, 240, 260);

        var portraitPair = new List<PairCase>
        {
            MakePortraitPair("iPhone 390x844", iphoneStage, 390),
            MakePortraitPair("Android 412x915", androidPortraitStage, 412),
            MakePortraitPair("small phone 375x667", smallPhoneStage, 375),
            MakePortraitPair("tiny 240x260", tinyPortraitStage, 240),
        };

        var iphoneSlot = new MixScene.Box(24, 120, 342, 342);
        var androidPortraitSlot = new MixScene.Box(24, 120, 364, 364);

        var portraitFrame = new List<FrameCase>();
        var portraitViewports = new (string Label, MixScene.Box Slot, MixScene.Box Stage, double ViewportWidth)[]
        {
            ("iPhone 390x844", iphoneSlot, iphoneStage, 390),
            ("Android 412x915", androidPortraitSlot, androidPortraitStage, 412),
        };

        foreach (var (label, slot, stage, vw) in portraitViewports)
        {
            foreach (double d in new[] { 6.0, 2.5 })
            {
                double e = MixScene.PhaseSeconds(d);
                var samples = new (string Phase, double Time)[]
                {
                    ("start", 0),
                    ("enter 0.2e", 0.2 * e),
                    ("enter 0.5e", 0.5 * e),
                    ("enter 0.7e", 0.7 * e),
                    ("enter 0.9e", 0.9 * e),
                    ("mid-rest", d / 2),
                    ("exit start", d - e),
                    ("mid-exit", d - 0.85 * e),
                    ("grow start", d - 0.7 * e),
                    ("mid-grow", d - 0.35 * e),
                    ("near end", d - 0.02),
                    ("end", d),
                };
                foreach (var (phase, t) in samples)
                {
                    portraitFrame.Add(new FrameCase(
                        $"{label} d={d}s {phase}",
                        t,
                        d,
                        BoxDto.From(slot),
                        BoxDto.From(stage),
                        vw,
                        StateDto.From(MixScene.PortraitFrame(t, d, slot, stage, vw))));
                }
            }
        }

        var arrangementConstants = new ArrangementConstantsDto(
            MixScene.DiagonalSideShare, MixScene.DiagonalOverlapShare, MixScene.DiagonalPocketGap, MixScene.DiagonalBridgeGap,
            MixScene.DiagonalBridgeHeight, MixScene.DiagonalFootRoom,
            MixScene.StackedMaxWidthShare, MixScene.StackedBridgeShare, MixScene.StackedBridgeMin, MixScene.StackedBridgeMinWidth,
            MixScene.StackedBridgeWidthShare, MixScene.StackedCaptionSpace, MixScene.StackedCaptionGap, MixScene.StackedVerticalPad,
            MixScene.LandscapeDiagonalBridgeGap, MixScene.LandscapeDiagonalBridgeMinWidth, MixScene.LandscapeDiagonalBridgeWidthShare,
            MixScene.LandscapeStackedBridgeMin,
            MixScene.LandscapeStackedWidthShare, MixScene.LandscapeStackedBridgeShare, MixScene.LandscapeStackedBridgeMinWidth,
            MixScene.LandscapeStackedBridgeWidthShare, MixScene.LandscapeStackedCaptionShare,
            MixScene.LandscapeStackedCaptionMin, MixScene.LandscapeStackedGap);

        var parseArrangement = new List<ArrangementKeyCase>();
        foreach (string? key in new[] { "pair", "diagonal", "stacked", " Diagonal ", "STACKED", "columns", "", null })
            parseArrangement.Add(new(key, MixScene.ArrangementKey(MixScene.ParseArrangement(key))));

        var arrangements = new[] { MixScene.Arrangement.Pair, MixScene.Arrangement.Diagonal, MixScene.Arrangement.Stacked };
        var narrowStage = new MixScene.Box(0, 80, 360, 400);
        var portraitViewportsForArrange = new (string Label, MixScene.Box Stage, double Vw)[]
        {
            ("iPhone 390x844", iphoneStage, 390),
            ("Android 412x915", androidPortraitStage, 412),
            ("narrow 360x640", narrowStage, 360),
            ("tiny 240x260", tinyPortraitStage, 240),
        };
        var bigPictureStage = new MixScene.Box(0, 120, 1920, 820);
        var phoneLandscapeStage = new MixScene.Box(0, 56, 915, 300);
        var compactLandscapeStage = new MixScene.Box(0, 64, 1280, 560);
        var landscapeViewportsForArrange = new (string Label, MixScene.Box Stage, double Vw)[]
        {
            ("Big Picture 1920x1080", bigPictureStage, 1920),
            ("compact 1280x720", compactLandscapeStage, 1280),
            ("phone landscape 915x412", phoneLandscapeStage, 915),
        };
        var arrange = new List<ArrangeCase>();
        foreach (var a in arrangements)
        {
            foreach (var (label, stage, vw) in portraitViewportsForArrange)
                arrange.Add(new($"{MixScene.ArrangementKey(a)} portrait {label}", MixScene.ArrangementKey(a), true,
                    BoxDto.From(stage), vw, ArrangedLayoutDto.From(MixScene.Arrange(a, true, stage, vw))));
            foreach (var (label, stage, vw) in landscapeViewportsForArrange)
                arrange.Add(new($"{MixScene.ArrangementKey(a)} landscape {label}", MixScene.ArrangementKey(a), false,
                    BoxDto.From(stage), vw, ArrangedLayoutDto.From(MixScene.Arrange(a, false, stage, vw))));
        }

        var frameFor = new List<FrameForCase>();
        var bigPictureSlot = new MixScene.Box(160, 200, 600, 600);
        var frameForViewports = new (string Label, bool Portrait, MixScene.Box Slot, MixScene.Box Stage, double Vw)[]
        {
            ("iPhone 390x844", true, iphoneSlot, iphoneStage, 390),
            ("Big Picture 1920x1080", false, bigPictureSlot, bigPictureStage, 1920),
        };
        foreach (var a in new[] { MixScene.Arrangement.Diagonal, MixScene.Arrangement.Stacked })
        foreach (var (label, portrait, slot, stage, vw) in frameForViewports)
        {
            const double d = 6.0;
            foreach (double share in new[] { 0, 0.25, 0.5, 0.75, 1 })
            {
                double t = share * d;
                frameFor.Add(new($"{MixScene.ArrangementKey(a)} {label} t={share}d", MixScene.ArrangementKey(a), portrait,
                    t, d, BoxDto.From(slot), BoxDto.From(stage), vw,
                    StateDto.From(MixScene.FrameFor(a, portrait, t, d, slot, stage, vw))));
            }
        }

        var inFront = new List<InFrontCase>();
        foreach (var a in arrangements)
        foreach (double share in new[] { 0, 0.25, 0.49, 0.5, 0.51, 0.75, 1 })
        {
            double angle = share * Math.PI / 2, outGain = Math.Cos(angle), inGain = Math.Sin(angle);
            inFront.Add(new(MixScene.ArrangementKey(a), outGain, inGain, MixScene.IncomingInFront(a, outGain, inGain)));
        }

        return new MixSceneContract(
            Tolerance, constants, phaseSeconds, presents, depth, dim, grow, pair, frame, stepClock,
            portraitPair, portraitFrame, arrangementConstants, parseArrangement, arrange, frameFor, inFront);
    }

    private static PairCase MakePair(string name, MixScene.Box stage, double viewportWidth) =>
        new(name, BoxDto.From(stage), viewportWidth, LayoutDto.From(MixScene.Pair(stage, viewportWidth)));

    private static PairCase MakePortraitPair(string name, MixScene.Box stage, double viewportWidth) =>
        new(name, BoxDto.From(stage), viewportWidth, LayoutDto.From(MixScene.PortraitPair(stage, viewportWidth)));

    private static StepClockCase MakeStep(string name, double? previous, double estimate, double durationSec, double dt) =>
        new(name, previous, estimate, durationSec, dt, MixScene.StepClock(previous, estimate, durationSec, dt));

    private static void AssertClose(double expected, double actual, double tol, string label)
    {
        double diff = Math.Abs(expected - actual);
        Assert.True(diff <= tol, $"{label}: expected {expected:R}, got {actual:R} (diff {diff:E} > {tol:E})");
    }

    private static void AssertBoxClose(BoxDto expected, MixScene.Box actual, double tol, string label)
    {
        AssertClose(expected.X, actual.X, tol, $"{label}.x");
        AssertClose(expected.Y, actual.Y, tol, $"{label}.y");
        AssertClose(expected.Width, actual.Width, tol, $"{label}.width");
        AssertClose(expected.Height, actual.Height, tol, $"{label}.height");
    }

    [Fact]
    public void MatchesSharedMixSceneContract()
    {
        string fixturePath;
        if (Environment.GetEnvironmentVariable("OPENFY_WRITE_MIX_SCENE_FIXTURE") == "1")
        {
            string repoRoot = FindRepoRoot();
            fixturePath = Path.Combine(repoRoot, "tests", "fixtures", "mix-scene-contract.json");
            Directory.CreateDirectory(Path.GetDirectoryName(fixturePath)!);
            var generated = BuildContract();
            File.WriteAllText(fixturePath, JsonSerializer.Serialize(generated, JsonOptions) + "\n");
        }
        else
        {
            fixturePath = Path.Combine(AppContext.BaseDirectory, "mix-scene-contract.json");
        }

        var contract = JsonSerializer.Deserialize<MixSceneContract>(File.ReadAllText(fixturePath), JsonOptions)
            ?? throw new InvalidOperationException("Failed to deserialize mix-scene-contract.json.");

        double tol = contract.Tolerance;

        AssertClose(contract.Constants.MinPresentSeconds, MixScene.MinPresentSeconds, tol, "constants.minPresentSeconds");
        AssertClose(contract.Constants.MaxPhaseSeconds, MixScene.MaxPhaseSeconds, tol, "constants.maxPhaseSeconds");
        AssertClose(contract.Constants.PhaseShare, MixScene.PhaseShare, tol, "constants.phaseShare");
        AssertClose(contract.Constants.StageMargin, MixScene.StageMargin, tol, "constants.stageMargin");
        AssertClose(contract.Constants.BridgeShare, MixScene.BridgeShare, tol, "constants.bridgeShare");
        AssertClose(contract.Constants.BridgeMin, MixScene.BridgeMin, tol, "constants.bridgeMin");
        AssertClose(contract.Constants.MaxHeightShare, MixScene.MaxHeightShare, tol, "constants.maxHeightShare");
        AssertClose(contract.Constants.CaptionSpace, MixScene.CaptionSpace, tol, "constants.captionSpace");
        AssertClose(contract.Constants.CaptionGap, MixScene.CaptionGap, tol, "constants.captionGap");
        AssertClose(contract.Constants.DepthScale, MixScene.DepthScale, tol, "constants.depthScale");
        AssertClose(contract.Constants.DepthDim, MixScene.DepthDim, tol, "constants.depthDim");
        AssertClose(contract.Constants.PulseScale, MixScene.PulseScale, tol, "constants.pulseScale");
        AssertClose(contract.Constants.ArriveShare, MixScene.ArriveShare, tol, "constants.arriveShare");
        AssertClose(contract.Constants.InfoLands, MixScene.InfoLands, tol, "constants.infoLands");
        AssertClose(contract.Constants.LyricsLand, MixScene.LyricsLand, tol, "constants.lyricsLand");
        AssertClose(contract.Constants.VeilOpacity, MixScene.VeilOpacity, tol, "constants.veilOpacity");
        AssertClose(contract.Constants.BeamAlpha, MixScene.BeamAlpha, tol, "constants.beamAlpha");
        AssertClose(contract.Constants.PortraitPairGap, MixScene.PortraitPairGap, tol, "constants.portraitPairGap");
        AssertClose(contract.Constants.PortraitCaptionSpace, MixScene.PortraitCaptionSpace, tol, "constants.portraitCaptionSpace");
        AssertClose(contract.Constants.PortraitCaptionGap, MixScene.PortraitCaptionGap, tol, "constants.portraitCaptionGap");
        AssertClose(contract.Constants.PortraitBridgeGap, MixScene.PortraitBridgeGap, tol, "constants.portraitBridgeGap");
        AssertClose(contract.Constants.PortraitBridgeHeight, MixScene.PortraitBridgeHeight, tol, "constants.portraitBridgeHeight");
        AssertClose(contract.Constants.PortraitMaxHeightShare, MixScene.PortraitMaxHeightShare, tol, "constants.portraitMaxHeightShare");
        AssertClose(contract.Constants.PortraitFootRoom, MixScene.PortraitFootRoom, tol, "constants.portraitFootRoom");

        foreach (var c in contract.PhaseSeconds)
            AssertClose(c.Expected, MixScene.PhaseSeconds(c.DurationSec), tol, $"phaseSeconds({c.DurationSec})");

        foreach (var c in contract.Presents)
            Assert.Equal(c.Expected, MixScene.Presents(c.DurationSec));

        foreach (var c in contract.Depth)
            AssertClose(c.Expected, MixScene.Depth(c.Gain), tol, $"depth({c.Gain})");

        foreach (var c in contract.Dim)
            AssertClose(c.Expected, MixScene.Dim(c.Gain), tol, $"dim({c.Gain})");

        foreach (var c in contract.Grow)
            AssertClose(c.Expected, MixScene.Grow(c.ElapsedSec, c.DurationSec), tol, $"grow({c.ElapsedSec}, {c.DurationSec})");

        foreach (var c in contract.Pair)
        {
            var actual = MixScene.Pair(c.Stage.ToBox(), c.ViewportWidth);
            AssertBoxClose(c.Expected.Left, actual.Left, tol, $"pair[{c.Name}].left");
            AssertBoxClose(c.Expected.Right, actual.Right, tol, $"pair[{c.Name}].right");
            AssertBoxClose(c.Expected.Bridge, actual.Bridge, tol, $"pair[{c.Name}].bridge");
        }

        foreach (var c in contract.Frame)
        {
            var actual = MixScene.Frame(c.ElapsedSec, c.DurationSec, c.Slot.ToBox(), c.Stage.ToBox(), c.ViewportWidth);
            AssertBoxClose(c.Expected.Outgoing, actual.Outgoing, tol, $"frame[{c.Name}].outgoing");
            AssertClose(c.Expected.OutgoingOpacity, actual.OutgoingOpacity, tol, $"frame[{c.Name}].outgoingOpacity");
            AssertBoxClose(c.Expected.Incoming, actual.Incoming, tol, $"frame[{c.Name}].incoming");
            AssertClose(c.Expected.IncomingOpacity, actual.IncomingOpacity, tol, $"frame[{c.Name}].incomingOpacity");
            AssertClose(c.Expected.Beams, actual.Beams, tol, $"frame[{c.Name}].beams");
            AssertClose(c.Expected.Captions, actual.Captions, tol, $"frame[{c.Name}].captions");
            AssertClose(c.Expected.Fader, actual.Fader, tol, $"frame[{c.Name}].fader");
            AssertClose(c.Expected.OutgoingGain, actual.OutgoingGain, tol, $"frame[{c.Name}].outgoingGain");
            AssertClose(c.Expected.IncomingGain, actual.IncomingGain, tol, $"frame[{c.Name}].incomingGain");
        }

        foreach (var c in contract.StepClock)
        {
            var actual = MixScene.StepClock(c.Previous, c.Estimate, c.DurationSec, c.Dt);
            AssertClose(c.Expected, actual, tol, $"stepClock[{c.Name}]");
        }

        foreach (var c in contract.PortraitPair)
        {
            var actual = MixScene.PortraitPair(c.Stage.ToBox(), c.ViewportWidth);
            AssertBoxClose(c.Expected.Left, actual.Left, tol, $"portraitPair[{c.Name}].left");
            AssertBoxClose(c.Expected.Right, actual.Right, tol, $"portraitPair[{c.Name}].right");
            AssertBoxClose(c.Expected.Bridge, actual.Bridge, tol, $"portraitPair[{c.Name}].bridge");
        }

        foreach (var c in contract.PortraitFrame)
        {
            var actual = MixScene.PortraitFrame(c.ElapsedSec, c.DurationSec, c.Slot.ToBox(), c.Stage.ToBox(), c.ViewportWidth);
            AssertBoxClose(c.Expected.Outgoing, actual.Outgoing, tol, $"portraitFrame[{c.Name}].outgoing");
            AssertClose(c.Expected.OutgoingOpacity, actual.OutgoingOpacity, tol, $"portraitFrame[{c.Name}].outgoingOpacity");
            AssertBoxClose(c.Expected.Incoming, actual.Incoming, tol, $"portraitFrame[{c.Name}].incoming");
            AssertClose(c.Expected.IncomingOpacity, actual.IncomingOpacity, tol, $"portraitFrame[{c.Name}].incomingOpacity");
            AssertClose(c.Expected.Beams, actual.Beams, tol, $"portraitFrame[{c.Name}].beams");
            AssertClose(c.Expected.Captions, actual.Captions, tol, $"portraitFrame[{c.Name}].captions");
            AssertClose(c.Expected.Fader, actual.Fader, tol, $"portraitFrame[{c.Name}].fader");
            AssertClose(c.Expected.OutgoingGain, actual.OutgoingGain, tol, $"portraitFrame[{c.Name}].outgoingGain");
            AssertClose(c.Expected.IncomingGain, actual.IncomingGain, tol, $"portraitFrame[{c.Name}].incomingGain");
        }

        var k = contract.ArrangementConstants;
        AssertClose(k.DiagonalSideShare, MixScene.DiagonalSideShare, tol, "arrangementConstants.diagonalSideShare");
        AssertClose(k.DiagonalOverlapShare, MixScene.DiagonalOverlapShare, tol, "arrangementConstants.diagonalOverlapShare");
        AssertClose(k.DiagonalPocketGap, MixScene.DiagonalPocketGap, tol, "arrangementConstants.diagonalPocketGap");
        AssertClose(k.DiagonalBridgeGap, MixScene.DiagonalBridgeGap, tol, "arrangementConstants.diagonalBridgeGap");
        AssertClose(k.DiagonalBridgeHeight, MixScene.DiagonalBridgeHeight, tol, "arrangementConstants.diagonalBridgeHeight");
        AssertClose(k.DiagonalFootRoom, MixScene.DiagonalFootRoom, tol, "arrangementConstants.diagonalFootRoom");
        AssertClose(k.StackedMaxWidthShare, MixScene.StackedMaxWidthShare, tol, "arrangementConstants.stackedMaxWidthShare");
        AssertClose(k.StackedBridgeShare, MixScene.StackedBridgeShare, tol, "arrangementConstants.stackedBridgeShare");
        AssertClose(k.StackedBridgeMin, MixScene.StackedBridgeMin, tol, "arrangementConstants.stackedBridgeMin");
        AssertClose(k.StackedBridgeMinWidth, MixScene.StackedBridgeMinWidth, tol, "arrangementConstants.stackedBridgeMinWidth");
        AssertClose(k.StackedBridgeWidthShare, MixScene.StackedBridgeWidthShare, tol, "arrangementConstants.stackedBridgeWidthShare");
        AssertClose(k.StackedCaptionSpace, MixScene.StackedCaptionSpace, tol, "arrangementConstants.stackedCaptionSpace");
        AssertClose(k.StackedCaptionGap, MixScene.StackedCaptionGap, tol, "arrangementConstants.stackedCaptionGap");
        AssertClose(k.StackedVerticalPad, MixScene.StackedVerticalPad, tol, "arrangementConstants.stackedVerticalPad");
        AssertClose(k.LandscapeDiagonalBridgeGap, MixScene.LandscapeDiagonalBridgeGap, tol, "arrangementConstants.landscapeDiagonalBridgeGap");
        AssertClose(k.LandscapeDiagonalBridgeMinWidth, MixScene.LandscapeDiagonalBridgeMinWidth, tol, "arrangementConstants.landscapeDiagonalBridgeMinWidth");
        AssertClose(k.LandscapeDiagonalBridgeWidthShare, MixScene.LandscapeDiagonalBridgeWidthShare, tol, "arrangementConstants.landscapeDiagonalBridgeWidthShare");
        AssertClose(k.LandscapeStackedBridgeMin, MixScene.LandscapeStackedBridgeMin, tol, "arrangementConstants.landscapeStackedBridgeMin");
        AssertClose(k.LandscapeStackedWidthShare, MixScene.LandscapeStackedWidthShare, tol, "arrangementConstants.landscapeStackedWidthShare");
        AssertClose(k.LandscapeStackedBridgeShare, MixScene.LandscapeStackedBridgeShare, tol, "arrangementConstants.landscapeStackedBridgeShare");
        AssertClose(k.LandscapeStackedBridgeMinWidth, MixScene.LandscapeStackedBridgeMinWidth, tol, "arrangementConstants.landscapeStackedBridgeMinWidth");
        AssertClose(k.LandscapeStackedBridgeWidthShare, MixScene.LandscapeStackedBridgeWidthShare, tol, "arrangementConstants.landscapeStackedBridgeWidthShare");
        AssertClose(k.LandscapeStackedCaptionShare, MixScene.LandscapeStackedCaptionShare, tol, "arrangementConstants.landscapeStackedCaptionShare");
        AssertClose(k.LandscapeStackedCaptionMin, MixScene.LandscapeStackedCaptionMin, tol, "arrangementConstants.landscapeStackedCaptionMin");
        AssertClose(k.LandscapeStackedGap, MixScene.LandscapeStackedGap, tol, "arrangementConstants.landscapeStackedGap");

        foreach (var c in contract.ParseArrangement)
            Assert.Equal(c.Expected, MixScene.ArrangementKey(MixScene.ParseArrangement(c.Key)));

        foreach (var c in contract.Arrange)
        {
            var actual = MixScene.Arrange(MixScene.ParseArrangement(c.Arrangement), c.Portrait, c.Stage.ToBox(), c.ViewportWidth);
            AssertBoxClose(c.Expected.Left, actual.Left, tol, $"arrange[{c.Name}].left");
            AssertBoxClose(c.Expected.Right, actual.Right, tol, $"arrange[{c.Name}].right");
            AssertBoxClose(c.Expected.Bridge, actual.Bridge, tol, $"arrange[{c.Name}].bridge");
            AssertBoxClose(c.Expected.LeftCaption, actual.LeftCaption, tol, $"arrange[{c.Name}].leftCaption");
            AssertBoxClose(c.Expected.RightCaption, actual.RightCaption, tol, $"arrange[{c.Name}].rightCaption");
            Assert.Equal(c.Expected.LeftCaptionAlign, AlignKey(actual.LeftCaptionAlign));
            Assert.Equal(c.Expected.RightCaptionAlign, AlignKey(actual.RightCaptionAlign));
            Assert.Equal(c.Expected.ShowRoles, actual.ShowRoles);
        }

        foreach (var c in contract.FrameFor)
        {
            var actual = MixScene.FrameFor(MixScene.ParseArrangement(c.Arrangement), c.Portrait, c.ElapsedSec, c.DurationSec,
                c.Slot.ToBox(), c.Stage.ToBox(), c.ViewportWidth);
            AssertBoxClose(c.Expected.Outgoing, actual.Outgoing, tol, $"frameFor[{c.Name}].outgoing");
            AssertClose(c.Expected.OutgoingOpacity, actual.OutgoingOpacity, tol, $"frameFor[{c.Name}].outgoingOpacity");
            AssertBoxClose(c.Expected.Incoming, actual.Incoming, tol, $"frameFor[{c.Name}].incoming");
            AssertClose(c.Expected.IncomingOpacity, actual.IncomingOpacity, tol, $"frameFor[{c.Name}].incomingOpacity");
            AssertClose(c.Expected.Beams, actual.Beams, tol, $"frameFor[{c.Name}].beams");
            AssertClose(c.Expected.Captions, actual.Captions, tol, $"frameFor[{c.Name}].captions");
            AssertClose(c.Expected.Fader, actual.Fader, tol, $"frameFor[{c.Name}].fader");
            AssertClose(c.Expected.OutgoingGain, actual.OutgoingGain, tol, $"frameFor[{c.Name}].outgoingGain");
            AssertClose(c.Expected.IncomingGain, actual.IncomingGain, tol, $"frameFor[{c.Name}].incomingGain");
        }

        foreach (var c in contract.IncomingInFront)
            Assert.Equal(c.Expected, MixScene.IncomingInFront(MixScene.ParseArrangement(c.Arrangement), c.OutgoingGain, c.IncomingGain));
    }
}
