using System.Runtime.InteropServices;
using NAudio.Wave;
using Openfy.Core;

namespace Openfy.Windows.Audio;

internal interface IDeckFrameBuffer
{
    long SkipFrames(long frames);
}

/// <summary>
/// Per-deck audio channel feeding <see cref="DeckMixerProvider"/>. Wraps a 32-bit IEEE float
/// <see cref="IWaveProvider"/> (mono, stereo, or multichannel at any sample rate >= 8 kHz),
/// adapts channels to stereo, resamples to the mix rate using 4-point cubic Hermite interpolation,
/// changes the tempo without moving the pitch (<see cref="TempoSplicer"/>), applies per-deck LUFS normalization with a 50 ms ramp, and
/// applies a 220 Hz low-shelf biquad filter for DJ bass-swap transitions.
/// All methods called from <see cref="DeckMixerProvider.Read(Span{byte})"/> are lock-free and
/// zero-allocation.
/// </summary>
public sealed class DeckChannel
{
    private const int PullBlockMax = 2048;
    private const double BassSwapFrequencyHz = 220.0;
    private const double BassSwapQ = 0.7071067811865475; // 1 / sqrt(2) Butterworth shelf

    private readonly IWaveProvider source;
    private readonly int sourceBlockAlign;
    private readonly int ringCapacity;
    private readonly int ringMask;
    private readonly float[] ringL;
    private readonly float[] ringR;
    private readonly TempoSplicer splicer;
    private readonly byte[] pullBytes;

    // Control -> render lock-free normalization target and EOF signal.
    private long targetNormGainBits;
    private int eofMarked;

    // Render-thread state only.
    private long windowStartFrame;
    private long bufferedEndFrame;
    /// <summary>Source position being heard. It always advances at the original tempo and jumps at each splice.</summary>
    private double phaseFrames;
    /// <summary>Source position the requested rate asks for: the song clock.</summary>
    private double clockFrames;
    /// <summary>Position left behind by the last splice, still fading out.</summary>
    private double fadingFrames;
    private int fadeLeft, fadeLength, splicePause;
    private double fadeSimilarity;
    private bool hasRendered;
    private bool eofConfirmedDry;
    private double normCurrent, normFrom, normTo;
    private int normRampPos;

    private bool bassActive;
    private double currentShelfGainDb;
    private Biquad currentShelf = Biquad.Identity;
    private double z1L, z2L, z1R, z2R;

    // Render -> control lock-free telemetry.
    private long consumedFramesBits;
    private long audibleFramesBits;
    private long bufferedEndSnapshot;
    private int sourceDry;

    // Render -> control levels for EndingWatch: one writer, one reader, dropped when nobody reads.
    private const int LevelQueueSize = 256;
    private readonly double[] levelPositions = new double[LevelQueueSize];
    private readonly double[] levelValues = new double[LevelQueueSize];
    private long levelsWritten, levelsRead;
    private double levelSum;
    /// <summary>Last level rendered (render thread only).</summary>
    internal double LastLevel { get; private set; }
    private int levelFrames;

    public DeckChannel(IWaveProvider source, double normalizationDb = 0, long generation = 0)
    {
        ArgumentNullException.ThrowIfNull(source);
        var format = source.WaveFormat;
        if (format.Encoding != WaveFormatEncoding.IeeeFloat || format.BitsPerSample != 32 || format.Channels < 1 || format.SampleRate < 8000)
            throw new ArgumentException("DeckChannel requires 32-bit IEEE float audio at >= 8000 Hz.", nameof(source));

        this.source = source;
        WaveFormat = format;
        SourceSampleRate = format.SampleRate;
        SourceChannels = format.Channels;
        sourceBlockAlign = 4 * SourceChannels;
        Generation = generation;
        pullBytes = new byte[PullBlockMax * sourceBlockAlign];
        splicer = new TempoSplicer(SourceSampleRate);
        ringCapacity = (int)System.Numerics.BitOperations.RoundUpToPowerOf2((uint)(splicer.HistoryFrames + splicer.LookAheadFrames + PullBlockMax));
        ringMask = ringCapacity - 1;
        ringL = new float[ringCapacity];
        ringR = new float[ringCapacity];

        double initialGain = Loudness.DbToGain(SanitizeNormDb(normalizationDb));
        targetNormGainBits = BitConverter.DoubleToInt64Bits(initialGain);
        normCurrent = normFrom = normTo = initialGain;
    }

    public WaveFormat WaveFormat { get; }
    public int SourceSampleRate { get; }
    public int SourceChannels { get; }
    public long Generation { get; }

    /// <summary>Exact source frames consumed so far (updated atomically on render thread).</summary>
    public double ConsumedSourceFrames => BitConverter.Int64BitsToDouble(Volatile.Read(ref consumedFramesBits));

    /// <summary>Exact source seconds consumed so far.</summary>
    public double ConsumedSourceSeconds => ConsumedSourceFrames / SourceSampleRate;

    /// <summary>Source seconds of the audio being heard. While the tempo is changed it stays within
    /// <see cref="TempoSplicer.MaxDriftSeconds"/> of the clock, and keeps that last distance afterwards.</summary>
    internal double AudibleSourceSeconds => BitConverter.Int64BitsToDouble(Volatile.Read(ref audibleFramesBits)) / SourceSampleRate;

    /// <summary>True while either source or staging ring may still produce samples.</summary>
    public bool HasBufferedSamples
    {
        get
        {
            if (Volatile.Read(ref sourceDry) == 0) return true;
            double consumed = BitConverter.Int64BitsToDouble(Volatile.Read(ref audibleFramesBits));
            long end = Volatile.Read(ref bufferedEndSnapshot);
            return consumed < end - 1e-6;
        }
    }

    /// <summary>Next RMS level (linear, before normalization and mix gains), one every <see cref="EndingWatch.SampleMs"/>
    /// of playback, with the source position where it ends. One reader at a time.</summary>
    internal bool TryReadLevel(out double positionSec, out double rms)
    {
        long read = levelsRead;
        if (read >= Volatile.Read(ref levelsWritten)) { positionSec = rms = 0; return false; }
        positionSec = levelPositions[read % LevelQueueSize];
        rms = levelValues[read % LevelQueueSize];
        Volatile.Write(ref levelsRead, read + 1);
        return true;
    }

    private void PushLevel()
    {
        LastLevel = Math.Sqrt(levelSum / (2.0 * levelFrames));
        long written = levelsWritten;
        if (written - Volatile.Read(ref levelsRead) < LevelQueueSize)
        {
            levelPositions[written % LevelQueueSize] = clockFrames / SourceSampleRate;
            levelValues[written % LevelQueueSize] = LastLevel;
            Volatile.Write(ref levelsWritten, written + 1);
        }
        levelSum = 0;
        levelFrames = 0;
    }

    /// <summary>Marks clean decoder EOF (called by producer after pushing all samples).</summary>
    public void MarkEof() => Volatile.Write(ref eofMarked, 1);

    /// <summary>True only once clean EOF has been marked and both source and staging ring are empty.</summary>
    public bool IsDrainedEof => Volatile.Read(ref eofMarked) != 0 && !HasBufferedSamples;

    internal bool PollDrainedEof()
    {
        if (Volatile.Read(ref eofMarked) == 0) return false;
        if (phaseFrames < bufferedEndFrame - 1e-6) return false;

        if (!eofConfirmedDry || Volatile.Read(ref sourceDry) == 0)
        {
            EnsureSourceFrames((long)Math.Floor(phaseFrames) + 3);
            Volatile.Write(ref bufferedEndSnapshot, bufferedEndFrame);
            if (phaseFrames < bufferedEndFrame - 1e-6 || Volatile.Read(ref sourceDry) == 0)
                return false;
            eofConfirmedDry = true;
        }

        return true;
    }

    /// <summary>Sets per-deck normalization gain in dB; ramps smoothly over <see cref="Loudness.GainRampMs"/>.</summary>
    public void SetNormalizationGain(double db)
    {
        double gain = Loudness.DbToGain(SanitizeNormDb(db));
        Volatile.Write(ref targetNormGainBits, BitConverter.DoubleToInt64Bits(gain));
    }

    internal static double SanitizeNormDb(double db)
    {
        if (!double.IsFinite(db)) return 0;
        double clamped = Math.Clamp(db, -60, 12);
        return Math.Abs(clamped) < 0.005 ? 0 : clamped;
    }

    internal void ResetBassFilter()
    {
        bassActive = false;
        currentShelfGainDb = 0;
        currentShelf = Biquad.Identity;
        z1L = z2L = z1R = z2R = 0;
    }

    internal void ConfigureBassFilter(double gainDb, int mixerSampleRate)
    {
        double cleanDb = double.IsFinite(gainDb) ? Math.Clamp(gainDb, -24.0, 12.0) : 0.0;
        if (Math.Abs(cleanDb) < 1e-6)
        {
            if (!bassActive) return;
            if (currentShelfGainDb != 0)
            {
                currentShelf = Equalizer.Coefficients(BiquadType.LowShelf, BassSwapFrequencyHz, 0.0, BassSwapQ, mixerSampleRate);
                currentShelfGainDb = 0.0;
            }
            return;
        }

        if (!bassActive || Math.Abs(cleanDb - currentShelfGainDb) > 1e-6)
        {
            currentShelf = Equalizer.Coefficients(BiquadType.LowShelf, BassSwapFrequencyHz, cleanDb, BassSwapQ, mixerSampleRate);
            currentShelfGainDb = cleanDb;
            bassActive = true;
        }
    }

    internal void RenderSubBlock(int count, int mixerSampleRate, double startRate, double endRate, Span<double> outL, Span<double> outR)
    {
        double sRate = SanitizeRate(startRate);
        double eRate = SanitizeRate(endRate);
        double rateStep = count > 0 ? (eRate - sRate) / count : 0.0;
        double step = SourceSampleRate / (double)mixerSampleRate;
        EnsureSourceFrames((long)Math.Floor(phaseFrames + count * step) + 3);
        if ((sRate != 1.0 || eRate != 1.0) && fadeLeft == 0) TrySplice(count, mixerSampleRate);

        long endFrame = bufferedEndFrame;
        int normRampLength = Math.Max(1, JsRound(Loudness.GainRampMs / 1000.0 * mixerSampleRate));
        double targetNorm = BitConverter.Int64BitsToDouble(Volatile.Read(ref targetNormGainBits));
        if (!hasRendered)
        {
            hasRendered = true;
            normCurrent = normFrom = normTo = targetNorm;
            normRampPos = normRampLength;
        }
        else if (targetNorm != normTo)
        {
            normFrom = normCurrent;
            normTo = targetNorm;
            normRampPos = 0;
        }

        int levelEvery = Math.Max(1, mixerSampleRate * EndingWatch.SampleMs / 1000);
        for (int i = 0; i < count; i++)
        {
            double norm = normCurrent;
            if (normRampPos < normRampLength)
            {
                double t = (double)normRampPos / normRampLength;
                norm = normFrom + (normTo - normFrom) * t;
                normCurrent = norm;
                if (++normRampPos >= normRampLength) normCurrent = normTo;
            }

            double l = 0.0, r = 0.0;
            long idx0 = (long)Math.Floor(phaseFrames);
            if (idx0 < endFrame)
            {
                ReadFrame(phaseFrames, endFrame, out l, out r);
                if (fadeLeft > 0)
                {
                    // Both sides carry nearly the same wave, so their amplitudes add up; the correction keeps the level when they differ.
                    double enter = 0.5 - 0.5 * Math.Cos(Math.PI * (fadeLength - fadeLeft + 0.5) / fadeLength), leave = 1.0 - enter;
                    double keep = 1.0 / Math.Sqrt(enter * enter + leave * leave + 2.0 * enter * leave * fadeSimilarity);
                    ReadFrame(fadingFrames, endFrame, out double oldL, out double oldR);
                    l = (l * enter + oldL * leave) * keep;
                    r = (r * enter + oldR * leave) * keep;
                    fadingFrames += step;
                    fadeLeft--;
                }

                phaseFrames += step;
                double rate = sRate + rateStep * i;
                clockFrames += step * rate;
            }
            else
            {
                phaseFrames = endFrame;
                fadeLeft = 0;
                // At the real end the clock catches up with the audio; during an underrun both wait.
                if (Volatile.Read(ref eofMarked) != 0) clockFrames = Math.Max(clockFrames, endFrame);
            }

            levelSum += l * l + r * r;
            if (++levelFrames >= levelEvery) PushLevel();
            l *= norm;
            r *= norm;

            if (bassActive)
            {
                double yl = currentShelf.B0 * l + z1L;
                z1L = currentShelf.B1 * l - currentShelf.A1 * yl + z2L;
                z2L = currentShelf.B2 * l - currentShelf.A2 * yl;
                l = yl;

                double yr = currentShelf.B0 * r + z1R;
                z1R = currentShelf.B1 * r - currentShelf.A1 * yr + z2R;
                z2R = currentShelf.B2 * r - currentShelf.A2 * yr;
                r = yr;
            }

            outL[i] = double.IsFinite(l) ? l : 0.0;
            outR[i] = double.IsFinite(r) ? r : 0.0;
        }

        if (bassActive)
        {
            if (!double.IsFinite(z1L) || Math.Abs(z1L) < 1e-30) z1L = 0.0;
            if (!double.IsFinite(z2L) || Math.Abs(z2L) < 1e-30) z2L = 0.0;
            if (!double.IsFinite(z1R) || Math.Abs(z1R) < 1e-30) z1R = 0.0;
            if (!double.IsFinite(z2R) || Math.Abs(z2R) < 1e-30) z2R = 0.0;
            if (currentShelfGainDb == 0.0
                && Math.Abs(z1L) < 1e-12 && Math.Abs(z2L) < 1e-12
                && Math.Abs(z1R) < 1e-12 && Math.Abs(z2R) < 1e-12)
            {
                ResetBassFilter();
            }
        }

        Volatile.Write(ref bufferedEndSnapshot, endFrame);
        // The clock may run a few milliseconds ahead of what is buffered; only the real end stops it.
        bool ended = Volatile.Read(ref eofMarked) != 0 && Volatile.Read(ref sourceDry) != 0;
        Volatile.Write(ref consumedFramesBits, BitConverter.DoubleToInt64Bits(ended ? Math.Min(clockFrames, endFrame) : clockFrames));
        Volatile.Write(ref audibleFramesBits, BitConverter.DoubleToInt64Bits(Math.Min(phaseFrames, endFrame)));
    }

    private void ReadFrame(double position, long endFrame, out double l, out double r)
    {
        long idx0 = (long)Math.Floor(position);
        double frac = position - idx0;
        int p0 = (int)(idx0 & ringMask);
        double l0 = ringL[p0], r0 = ringR[p0];
        if (frac <= 1e-9)
        {
            l = l0;
            r = r0;
            return;
        }

        double lm1 = l0, rm1 = r0;
        if (idx0 - 1 >= windowStartFrame)
        {
            int pm1 = (int)((idx0 - 1) & ringMask);
            lm1 = ringL[pm1];
            rm1 = ringR[pm1];
        }

        double l1 = 0.0, r1 = 0.0, l2 = 0.0, r2 = 0.0;
        if (idx0 + 1 < endFrame)
        {
            int p1 = (int)((idx0 + 1) & ringMask);
            l1 = ringL[p1];
            r1 = ringR[p1];
            if (idx0 + 2 < endFrame)
            {
                int p2 = (int)((idx0 + 2) & ringMask);
                l2 = ringL[p2];
                r2 = ringR[p2];
            }
        }

        l = Hermite(lm1, l0, l1, l2, frac);
        r = Hermite(rm1, r0, r1, r2, frac);
    }

    /// <summary>Starts a splice when the audio has drifted away from the clock and there is a good place for it.</summary>
    private void TrySplice(int count, int mixerSampleRate)
    {
        double drift = clockFrames - phaseFrames;
        if (Math.Abs(drift) < splicer.MinDriftFrames) return;
        if (splicePause > 0) { splicePause -= count; return; }
        long read = (long)Math.Floor(phaseFrames);
        EnsureSourceFrames(read + splicer.LookAheadFrames);
        int jump = splicer.Find(ringL, ringR, ringMask, read, windowStartFrame, bufferedEndFrame, drift, out double similarity);
        if (jump == 0)
        {
            splicePause = mixerSampleRate / 500;
            return;
        }
        // Whole frames, so the fractional position and the interpolation stay the same.
        fadingFrames = phaseFrames;
        phaseFrames += jump;
        fadeSimilarity = similarity;
        fadeLeft = fadeLength = Math.Max(1, JsRound(TempoSplicer.FadeSeconds * mixerSampleRate));
    }

    // Probe the real decoder boundary before rendering a block that may straddle EOF.
    internal int FramesBeforeEof(int count, int mixRate)
    {
        if (Volatile.Read(ref eofMarked) == 0) return count;
        double step = SourceSampleRate / (double)mixRate;
        EnsureSourceFrames((long)Math.Floor(phaseFrames + count * step) + 3);
        if (Volatile.Read(ref sourceDry) == 0) return count;
        if (phaseFrames >= bufferedEndFrame - 1e-6) return 0;
        return Math.Clamp((int)Math.Floor((bufferedEndFrame - phaseFrames) / step), 1, count);
    }

    // The decoder has already sought to the entry cue. Discard only the late
    // prefix, retaining interpolation history and never waiting for a producer.
    internal bool TryAdvanceTo(double seconds)
    {
        double target = seconds * SourceSampleRate;
        // On the production SPSC buffer a large skip is a single cursor update.
        // Keep one predecessor for Hermite interpolation at a fractional cue.
        long discard = (long)Math.Floor(target) - 1 - bufferedEndFrame;
        if (discard > 0 && source is IDeckFrameBuffer buffer)
        {
            long skipped = buffer.SkipFrames(discard);
            bufferedEndFrame += skipped;
            phaseFrames = windowStartFrame = bufferedEndFrame;
            if (skipped < discard && Volatile.Read(ref eofMarked) == 0) return false;
        }
        while (phaseFrames < target)
        {
            EnsureSourceFrames((long)Math.Floor(target) + 3);
            if (bufferedEndFrame <= phaseFrames) return Volatile.Read(ref eofMarked) != 0;
            phaseFrames = Math.Min(target, bufferedEndFrame);
        }
        clockFrames = phaseFrames;
        EnsureSourceFrames((long)Math.Floor(phaseFrames) + 3);
        return phaseFrames < bufferedEndFrame || Volatile.Read(ref eofMarked) != 0;
    }

    private void EnsureSourceFrames(long requiredEndFrame)
    {
        long keepFrom = Math.Max(0, (long)Math.Floor(phaseFrames) - splicer.HistoryFrames);
        if (keepFrom > windowStartFrame) windowStartFrame = keepFrom;

        int inRing = (int)(bufferedEndFrame - windowStartFrame);
        int free = ringCapacity - inRing;
        long needed = requiredEndFrame - bufferedEndFrame;

        while (needed > 0 && free > 0)
        {
            int toRead = (int)Math.Min(needed, Math.Min(free, PullBlockMax));
            int bytesRequested = toRead * sourceBlockAlign;
            int bytesRead = source.Read(pullBytes.AsSpan(0, bytesRequested));
            int framesGot = bytesRead / sourceBlockAlign;
            if (framesGot <= 0)
            {
                Volatile.Write(ref sourceDry, 1);
                break;
            }

            Volatile.Write(ref sourceDry, 0);
            var floats = MemoryMarshal.Cast<byte, float>(pullBytes.AsSpan(0, framesGot * sourceBlockAlign));
            if (SourceChannels == 1)
            {
                for (int i = 0; i < framesGot; i++)
                {
                    float s = SanitizeSample(floats[i]);
                    int slot = (int)((bufferedEndFrame + i) & ringMask);
                    ringL[slot] = s;
                    ringR[slot] = s;
                }
            }
            else if (SourceChannels == 2)
            {
                for (int i = 0; i < framesGot; i++)
                {
                    int idx = i * 2;
                    int slot = (int)((bufferedEndFrame + i) & ringMask);
                    ringL[slot] = SanitizeSample(floats[idx]);
                    ringR[slot] = SanitizeSample(floats[idx + 1]);
                }
            }
            else
            {
                for (int i = 0; i < framesGot; i++)
                {
                    int idx = i * SourceChannels;
                    int slot = (int)((bufferedEndFrame + i) & ringMask);
                    ringL[slot] = SanitizeSample(floats[idx]);
                    ringR[slot] = SanitizeSample(floats[idx + 1]);
                }
            }

            bufferedEndFrame += framesGot;
            Volatile.Write(ref bufferedEndSnapshot, bufferedEndFrame);
            needed -= framesGot;
            free -= framesGot;
        }
    }

    private static float SanitizeSample(float s) => float.IsFinite(s) && Math.Abs(s) <= 1e6f ? s : 0f;

    private static double SanitizeRate(double rate) => double.IsFinite(rate) && rate > 0 ? Math.Clamp(rate, 0.25, 4.0) : 1.0;

    private static double Hermite(double ym1, double y0, double y1, double y2, double t)
    {
        double c0 = y0;
        double c1 = 0.5 * (y1 - ym1);
        double c2 = ym1 - 2.5 * y0 + 2.0 * y1 - 0.5 * y2;
        double c3 = 0.5 * (y2 - ym1) + 1.5 * (y0 - y1);
        return ((c3 * t + c2) * t + c1) * t + c0;
    }

    internal static int JsRound(double value) => (int)Math.Floor(value + 0.5);
}

/// <summary>
/// Dual-deck real-time audio mixer outputting 32-bit IEEE float stereo at a fixed WASAPI mix
/// sample rate. Supports single-deck playback, DJ AutoMix equal-power crossfades, 220 Hz
/// bass-swap filtering, beatmatch at the original pitch, and click-free cancellation.
/// Render-thread <see cref="Read(Span{byte})"/> is completely lock-free and allocation-free.
/// </summary>
public sealed class DeckMixerProvider : IWaveProvider
{
    private const int SubBlockFrames = 32;
    private const int CompletedRingSize = 256;
    private const int CompletedRingMask = CompletedRingSize - 1;
    private const double AntiClickFadeMs = 10.0;
    private const double EarlyDrainRampMs = 180.0;
    private const double BassSwapCutDb = -18.0;

    private readonly int antiClickFrames;
    private readonly int earlyDrainFrames;
    private readonly double[] activeL = new double[SubBlockFrames];
    private readonly double[] activeR = new double[SubBlockFrames];
    private readonly double[] outgoingL = new double[SubBlockFrames];
    private readonly double[] outgoingR = new double[SubBlockFrames];

    // Control-side serialization (NEVER taken by Read).
    private readonly object controlLock = new();
    private long controlOpSeq;
    private long activeTransitionSeq;
    private ScheduledTransition? scheduled;
    private DeckChannel? startedDeck;
    private long startedLateBits, startedLevelBits;

    private sealed record ScheduledTransition(DeckChannel Incoming, TransitionPlan Plan, double Offset,
        long Seq, DeckChannel Outgoing, double SkippedSeconds);

    // Lock-free MPSC command queue: control allocates nodes under controlLock, Read consumes lock-free.
    private CommandNode cmdHead;
    private CommandNode cmdTail;

    // Lock-free SPSC completion ring: Read writes completions, control/MonitorAsync reads them.
    private readonly long[] completedGens = new long[CompletedRingSize];
    private long completedWriteSeq;
    private long completedReadSeq;

    // Render-thread state only.
    private DeckChannel? renderActive;
    private DeckChannel? renderOutgoing;
    private RenderMode renderMode;
    private long renderTransitionSeq;
    private long renderTransitionGeneration;
    private bool renderBassSwap;
    private double renderOutCurvePower = 1.0;
    private double renderInCurvePower = 1.0;
    private double renderOutHold;
    private double renderInitialRate = 1.0;
    private double renderTargetRate = 1.0;
    private long transitionElapsedFrames;
    private long transitionTotalFrames;
    private int antiClickElapsed;
    private int cancelTotalFrames;
    private double cancelFromOutGain;
    private double cancelFromInGain;
    private double cancelFromOutBassDb;
    private double cancelFromInBassDb;
    private long rateElapsedFrames;
    private long rateHoldFrames;
    private long rateRecoverFrames;

    // Render -> UI: the crossfade being heard, so Big Picture can pace its two-cover mix with the audio.
    // Generation 0 means none; written with Volatile, never locked or allocated.
    private long publishedTransitionGeneration;
    private long publishedProgressBits;

    public DeckMixerProvider(int sampleRate)
    {
        if (sampleRate < 8000) throw new ArgumentOutOfRangeException(nameof(sampleRate), "Sample rate must be >= 8000 Hz.");
        SampleRate = sampleRate;
        WaveFormat = WaveFormat.CreateIeeeFloatWaveFormat(sampleRate, 2);
        antiClickFrames = Math.Max(1, DeckChannel.JsRound(AntiClickFadeMs / 1000.0 * sampleRate));
        earlyDrainFrames = Math.Max(1, DeckChannel.JsRound(EarlyDrainRampMs / 1000.0 * sampleRate));
        cancelTotalFrames = antiClickFrames;
        var sentinel = new CommandNode(default);
        cmdHead = sentinel;
        cmdTail = sentinel;
    }

    public WaveFormat WaveFormat { get; }
    public int SampleRate { get; }
    public bool IsTransitionActive => Volatile.Read(ref activeTransitionSeq) != 0;

    /// <summary>Progress (0..1) of the crossfade into <paramref name="generation"/> as rendered so far. False once it
    /// was cancelled, aborted, cut short by an early EOF or replaced; a completed mix keeps reporting 1.</summary>
    public bool TryGetTransitionProgress(long generation, out double progress)
    {
        // Generation, progress, generation: a progress written for another mix in between is rejected.
        progress = 0;
        if (generation == 0 || Volatile.Read(ref publishedTransitionGeneration) != generation) return false;
        progress = BitConverter.Int64BitsToDouble(Volatile.Read(ref publishedProgressBits));
        if (Volatile.Read(ref publishedTransitionGeneration) != generation) return false;
        // A paused output stops calling Read, so an abort or a new deck may not have reached the render thread yet:
        // the control side already knows the mix is gone. A finished mix keeps reporting 1.
        return progress >= 1.0 || IsTransitionActive;
    }

    private void PublishProgress(double progress) =>
        Volatile.Write(ref publishedProgressBits, BitConverter.DoubleToInt64Bits(progress));

    private void UnpublishTransition() => Volatile.Write(ref publishedTransitionGeneration, 0);

    /// <summary>Immediately activates a single deck at unity gain (10 ms anti-click fade-in when replacing live audio).</summary>
    public void SetActiveDeck(DeckChannel? deck)
    {
        lock (controlLock)
        {
            long seq = ++controlOpSeq;
            Interlocked.Exchange(ref scheduled, null);
            Volatile.Write(ref startedDeck, null);
            Volatile.Write(ref activeTransitionSeq, 0);
            Enqueue(new Command(CommandKind.SetActive, deck, null, seq));
        }
    }

    // Arm only after prebuffering. The render thread claims the scheduled
    // deck atomically, so cancellation and the first rendered frame have one winner.
    internal void ScheduleTransition(DeckChannel outgoing, DeckChannel incoming, TransitionPlan plan,
        double outgoingOffset, double skippedSeconds = 0)
    {
        lock (controlLock)
        {
            Volatile.Write(ref scheduled, new ScheduledTransition(incoming, plan, outgoingOffset,
                ++controlOpSeq, outgoing, skippedSeconds));
        }
    }

    internal bool HasStarted(DeckChannel deck) => ReferenceEquals(Volatile.Read(ref startedDeck), deck);

    /// <summary>Seconds between the planned start of the last scheduled mix and the moment it was rendered.</summary>
    internal double StartedLateSeconds => BitConverter.Int64BitsToDouble(Volatile.Read(ref startedLateBits));

    /// <summary>Linear RMS of the outgoing song when the last scheduled mix started.</summary>
    internal double StartedOutgoingLevel => BitConverter.Int64BitsToDouble(Volatile.Read(ref startedLevelBits));

    /// <summary>Swaps the plan of the armed mix, usually for one that starts at once. False once it started or was cancelled.</summary>
    internal bool TryStartScheduledNow(TransitionPlan plan)
    {
        ArgumentNullException.ThrowIfNull(plan);
        lock (controlLock)
        {
            // The render thread may claim the armed mix at any moment; only one of the two exchanges wins.
            return Volatile.Read(ref scheduled) is { } armed
                && ReferenceEquals(Interlocked.CompareExchange(ref scheduled, armed with { Plan = plan }, armed), armed);
        }
    }

    internal bool TryCancelScheduledTransition()
    {
        lock (controlLock)
        {
            // Once claimed, the incoming deck belongs to the render thread, even
            // in the interval before it publishes startedDeck.
            return Interlocked.Exchange(ref scheduled, null) != null;
        }
    }

    /// <summary>Transitions from the current active deck (now fading out) to <paramref name="incomingDeck"/> over <paramref name="plan"/>.</summary>
    public void BeginTransition(DeckChannel incomingDeck, TransitionPlan plan)
    {
        ArgumentNullException.ThrowIfNull(incomingDeck);
        ArgumentNullException.ThrowIfNull(plan);

        lock (controlLock)
        {
            long seq = ++controlOpSeq;
            Volatile.Write(ref activeTransitionSeq, seq);
            Enqueue(new Command(CommandKind.BeginTransition, incomingDeck, plan, seq));
        }
    }

    /// <summary>Triggers a smooth 10 ms fade-out on the outgoing deck while ramping the active deck cleanly to unity gain and flat bass.</summary>
    public void CancelTransition()
    {
        lock (controlLock)
        {
            long seq = ++controlOpSeq;
            Enqueue(new Command(CommandKind.CancelTransition, null, null, seq));
        }
    }

    /// <summary>Immediately drops the outgoing deck when audio output is paused so resuming never plays a stale ghost deck.</summary>
    internal void AbortTransition()
    {
        lock (controlLock)
        {
            long seq = ++controlOpSeq;
            Volatile.Write(ref activeTransitionSeq, 0);
            Enqueue(new Command(CommandKind.AbortTransition, null, null, seq));
        }
    }

    /// <summary>Dequeues a completed transition generation if available (never invoked on the WASAPI thread).</summary>
    public bool ConsumeTransitionCompleted(out long completedGeneration)
    {
        lock (controlLock)
        {
            long r = Volatile.Read(ref completedReadSeq);
            long w = Volatile.Read(ref completedWriteSeq);
            if (r >= w)
            {
                completedGeneration = 0;
                return false;
            }

            completedGeneration = completedGens[(int)(r & CompletedRingMask)];
            Volatile.Write(ref completedReadSeq, r + 1);
            return true;
        }
    }

    public int Read(byte[] buffer, int offset, int count) => Read(buffer.AsSpan(offset, count));

    public int Read(Span<byte> data)
    {
        DrainCommands();

        int totalFrames = data.Length / 8;
        if (totalFrames <= 0) return 0;

        var outFloats = MemoryMarshal.Cast<byte, float>(data[..(totalFrames * 8)]);
        int frameOffset = 0;

        while (frameOffset < totalFrames)
        {
            int n = Math.Min(SubBlockFrames, totalFrames - frameOffset);
            if (Volatile.Read(ref scheduled) is { } pending && ReferenceEquals(renderActive, pending.Outgoing)
                && renderMode is RenderMode.None or RenderMode.ActiveFadeIn)
                n = ScheduleBlock(pending, pending.Outgoing, n);

            if (renderMode == RenderMode.Crossfading)
                n = (int)Math.Min(n, transitionTotalFrames - transitionElapsedFrames);
            long boundary = rateElapsedFrames < rateHoldFrames ? rateHoldFrames : rateHoldFrames + rateRecoverFrames;
            if (rateElapsedFrames < boundary) n = (int)Math.Min(n, boundary - rateElapsedFrames);
            RenderBlock(n, outFloats.Slice(frameOffset * 2, n * 2));
            frameOffset += n;
        }

        return totalFrames * 8;
    }

    private int ScheduleBlock(ScheduledTransition pending, DeckChannel current, int count)
    {
        var plan = pending.Plan;
        int available = current.FramesBeforeEof(count, SampleRate);
        bool gapless = plan.Kind == "none";
        double delta = current.AudibleSourceSeconds + pending.Offset - plan.OutgoingStartSec;
        if (available > 0)
        {
            if (gapless) return available;
            // Use what is really heard, including a seek or the distance a previous beatmatch left.
            double remaining = -delta * SampleRate;
            if (remaining > 1e-5)
                return Math.Clamp((int)Math.Floor(remaining), 1, available);
        }

        double late = gapless ? 0 : Math.Max(0, delta);
        if (!pending.Incoming.TryAdvanceTo(Math.Max(0, late * plan.InitialPlaybackRate - pending.SkippedSeconds)))
            return Math.Max(1, available);
        if (!ReferenceEquals(Interlocked.CompareExchange(ref scheduled, null, pending), pending)) return count;

        Volatile.Write(ref activeTransitionSeq, pending.Seq);
        Volatile.Write(ref startedLateBits, BitConverter.DoubleToInt64Bits(gapless ? 0 : delta));
        Volatile.Write(ref startedLevelBits, BitConverter.DoubleToInt64Bits(current.LastLevel));
        Volatile.Write(ref startedDeck, pending.Incoming);
        StartTransition(pending.Incoming, plan, pending.Seq, late, available == 0 || plan.DurationSec - late < 0.25);
        return count;
    }

    private double RateAt(long frame)
    {
        if (frame < rateHoldFrames) return renderInitialRate;
        long recovery = frame - rateHoldFrames;
        if (recovery >= rateRecoverFrames) return renderTargetRate;
        return renderInitialRate + (renderTargetRate - renderInitialRate) * ((double)recovery / rateRecoverFrames);
    }

    private void RenderIncoming(DeckChannel active, int count)
    {
        double endRate = rateElapsedFrames < rateHoldFrames ? renderInitialRate : RateAt(rateElapsedFrames + count);
        active.RenderSubBlock(count, SampleRate, RateAt(rateElapsedFrames), endRate, activeL, activeR);
        rateElapsedFrames += count;
    }

    private void ResetRate()
    {
        rateHoldFrames = rateRecoverFrames = rateElapsedFrames = 0;
        renderInitialRate = renderTargetRate = 1;
    }

    private void RenderBlock(int n, Span<float> outStereo)
    {
        var active = renderActive;
        var outgoing = renderOutgoing;

        if (active == null && outgoing == null)
        {
            outStereo.Clear();
            return;
        }

        switch (renderMode)
        {
            case RenderMode.None:
                if (active != null)
                {
                    active.ConfigureBassFilter(0.0, SampleRate);
                    RenderIncoming(active, n);
                    WriteSingle(n, activeL, activeR, outStereo);
                }
                else
                {
                    outStereo.Clear();
                }
                break;

            case RenderMode.ActiveFadeIn:
                if (active != null)
                {
                    active.ConfigureBassFilter(0.0, SampleRate);
                    RenderIncoming(active, n);
                    for (int i = 0; i < n; i++)
                    {
                        double gain = antiClickElapsed < antiClickFrames
                            ? (double)antiClickElapsed / antiClickFrames
                            : 1.0;
                        if (antiClickElapsed < antiClickFrames) antiClickElapsed++;
                        WriteFrame(outStereo, i, activeL[i] * gain, activeR[i] * gain);
                    }
                    if (antiClickElapsed >= antiClickFrames) renderMode = RenderMode.None;
                }
                else
                {
                    outStereo.Clear();
                    renderMode = RenderMode.None;
                }
                break;

            case RenderMode.Crossfading:
                RenderCrossfadingBlock(n, outStereo, active, outgoing);
                break;

            case RenderMode.Cancelling:
                RenderCancellingBlock(n, outStereo, active, outgoing);
                break;
        }
    }

    private void RenderCrossfadingBlock(int n, Span<float> outStereo, DeckChannel? active, DeckChannel? outgoing)
    {
        if (outgoing != null && outgoing.PollDrainedEof())
        {
            long remainingFrames = Math.Max(0, transitionTotalFrames - transitionElapsedFrames);
            int rampFrames = remainingFrames > 0
                ? (int)Math.Min(earlyDrainFrames, Math.Max(antiClickFrames, remainingFrames))
                : antiClickFrames;
            BeginCancelRamp(rampFrames, dropOutgoing: true);
            RenderCancellingBlock(n, outStereo, active, null);
            return;
        }

        double startProgress = transitionTotalFrames > 0
            ? Math.Clamp((double)transitionElapsedFrames / transitionTotalFrames, 0.0, 1.0)
            : 1.0;

        if (renderBassSwap)
        {
            outgoing?.ConfigureBassFilter(ComputeOutgoingBassDb(startProgress), SampleRate);
            active?.ConfigureBassFilter(ComputeIncomingBassDb(startProgress), SampleRate);
        }
        else
        {
            outgoing?.ConfigureBassFilter(0.0, SampleRate);
            active?.ConfigureBassFilter(0.0, SampleRate);
        }

        if (outgoing != null)
            outgoing.RenderSubBlock(n, SampleRate, 1.0, 1.0, outgoingL, outgoingR);
        else
        {
            outgoingL.AsSpan(0, n).Clear();
            outgoingR.AsSpan(0, n).Clear();
        }

        if (active != null)
            RenderIncoming(active, n);
        else
        {
            activeL.AsSpan(0, n).Clear();
            activeR.AsSpan(0, n).Clear();
        }

        for (int i = 0; i < n; i++)
        {
            double progress = transitionTotalFrames > 0
                ? Math.Clamp((double)transitionElapsedFrames / transitionTotalFrames, 0.0, 1.0)
                : 1.0;
            var gains = MixAnalysis.ComputeEqualPowerGains(progress, renderOutCurvePower, renderInCurvePower, renderOutHold);
            double l = outgoingL[i] * gains.OutGain + activeL[i] * gains.InGain;
            double r = outgoingR[i] * gains.OutGain + activeR[i] * gains.InGain;
            WriteFrame(outStereo, i, l, r);
            if (transitionElapsedFrames < transitionTotalFrames) transitionElapsedFrames++;
        }

        if (transitionElapsedFrames >= transitionTotalFrames)
        {
            PublishProgress(1.0);
            CompleteRenderTransition();
        }
        else
        {
            PublishProgress(transitionTotalFrames > 0 ? (double)transitionElapsedFrames / transitionTotalFrames : 1.0);
        }
    }

    private void RenderCancellingBlock(int n, Span<float> outStereo, DeckChannel? active, DeckChannel? outgoing)
    {
        int totalFrames = Math.Max(1, cancelTotalFrames);
        double startU = Math.Clamp((double)antiClickElapsed / totalFrames, 0.0, 1.0);

        outgoing?.ConfigureBassFilter(cancelFromOutBassDb, SampleRate);
        active?.ConfigureBassFilter(cancelFromInBassDb * (1.0 - startU), SampleRate);

        if (outgoing != null)
            outgoing.RenderSubBlock(n, SampleRate, 1.0, 1.0, outgoingL, outgoingR);
        else
        {
            outgoingL.AsSpan(0, n).Clear();
            outgoingR.AsSpan(0, n).Clear();
        }

        if (active != null)
            RenderIncoming(active, n);
        else
        {
            activeL.AsSpan(0, n).Clear();
            activeR.AsSpan(0, n).Clear();
        }

        for (int i = 0; i < n; i++)
        {
            double u = Math.Clamp((double)antiClickElapsed / totalFrames, 0.0, 1.0);
            double outGain = cancelFromOutGain * (1.0 - u);
            double inGain = cancelFromInGain + (1.0 - cancelFromInGain) * u;
            double l = outgoingL[i] * outGain + activeL[i] * inGain;
            double r = outgoingR[i] * outGain + activeR[i] * inGain;
            WriteFrame(outStereo, i, l, r);
            if (antiClickElapsed < totalFrames) antiClickElapsed++;
        }

        if (antiClickElapsed >= totalFrames)
            CompleteRenderTransition();
    }

    private void BeginCancelRamp(int rampFrames, bool dropOutgoing)
    {
        double p = transitionTotalFrames > 0
            ? Math.Clamp((double)transitionElapsedFrames / transitionTotalFrames, 0.0, 1.0)
            : 1.0;
        var gains = MixAnalysis.ComputeEqualPowerGains(p, renderOutCurvePower, renderInCurvePower, renderOutHold);
        cancelFromOutGain = !dropOutgoing && double.IsFinite(gains.OutGain) ? gains.OutGain : 0.0;
        cancelFromInGain = double.IsFinite(gains.InGain) ? gains.InGain : 1.0;
        cancelFromOutBassDb = !dropOutgoing && renderBassSwap ? ComputeOutgoingBassDb(p) : 0.0;
        cancelFromInBassDb = renderBassSwap ? ComputeIncomingBassDb(p) : 0.0;
        renderOutCurvePower = 1.0;
        renderInCurvePower = 1.0;
        renderOutHold = 0.0;
        antiClickElapsed = 0;
        cancelTotalFrames = Math.Max(1, rampFrames);
        UnpublishTransition();
        if (dropOutgoing) renderOutgoing = null;
        renderMode = RenderMode.Cancelling;
    }

    private void CompleteRenderTransition()
    {
        renderOutgoing = null;
        renderMode = RenderMode.None;
        renderBassSwap = false;
        renderOutCurvePower = 1.0;
        renderInCurvePower = 1.0;
        renderOutHold = 0.0;
        renderActive?.ConfigureBassFilter(0.0, SampleRate);
        Interlocked.CompareExchange(ref activeTransitionSeq, 0, renderTransitionSeq);
        PushCompleted(renderTransitionGeneration);
    }

    private void PushCompleted(long generation)
    {
        long w = Volatile.Read(ref completedWriteSeq);
        long r = Volatile.Read(ref completedReadSeq);
        if (w - r >= CompletedRingSize) return;
        completedGens[(int)(w & CompletedRingMask)] = generation;
        Volatile.Write(ref completedWriteSeq, w + 1);
    }

    private void Enqueue(Command cmd)
    {
        var node = new CommandNode(cmd);
        Volatile.Write(ref cmdTail.Next, node);
        cmdTail = node;
    }

    private void DrainCommands()
    {
        while (Volatile.Read(ref cmdHead.Next) is { } next)
        {
            cmdHead = next;
            var cmd = next.Cmd;
            next.Cmd = default;
            ApplyCommand(cmd);
        }
    }

    private void ApplyCommand(Command cmd)
    {
        switch (cmd.Kind)
        {
            case CommandKind.SetActive:
            {
                UnpublishTransition();
                // An armed cue may have won its claim concurrently with SetActiveDeck.
                long activeSeq = Volatile.Read(ref activeTransitionSeq);
                if (activeSeq < cmd.Seq) Interlocked.CompareExchange(ref activeTransitionSeq, 0, activeSeq);
                bool hadLiveAudio = cmd.Deck != null && (renderActive != null || renderOutgoing != null);
                renderOutgoing = null;
                renderActive = cmd.Deck;
                renderBassSwap = false;
                renderOutCurvePower = 1.0;
                renderInCurvePower = 1.0;
                renderOutHold = 0.0;
                ResetRate();
                renderTransitionSeq = 0;
                renderTransitionGeneration = 0;
                renderActive?.ResetBassFilter();
                if (hadLiveAudio)
                {
                    renderMode = RenderMode.ActiveFadeIn;
                    antiClickElapsed = 0;
                }
                else
                {
                    renderMode = RenderMode.None;
                }
                break;
            }

            case CommandKind.BeginTransition:
                StartTransition(cmd.Deck!, cmd.Plan!, cmd.Seq, 0, false);
                break;

            case CommandKind.CancelTransition:
                ResetRate();
                if (renderMode == RenderMode.Crossfading) BeginCancelRamp(antiClickFrames, dropOutgoing: false);
                break;

            case CommandKind.AbortTransition:
            {
                ResetRate();
                UnpublishTransition();
                if (renderMode is RenderMode.Crossfading or RenderMode.Cancelling)
                {
                    renderOutgoing = null;
                    renderBassSwap = false;
                    renderOutCurvePower = 1.0;
                    renderInCurvePower = 1.0;
                    renderOutHold = 0.0;
                    renderActive?.ResetBassFilter();
                    renderMode = RenderMode.ActiveFadeIn;
                    antiClickElapsed = 0;
                }
                break;
            }
        }
    }

    private void StartTransition(DeckChannel incoming, TransitionPlan plan, long seq, double late, bool cut)
    {
        if (renderMode is RenderMode.Crossfading or RenderMode.Cancelling)
            PushCompleted(renderTransitionGeneration);

        UnpublishTransition();
        renderOutgoing = renderActive;
        renderActive = incoming;
        incoming.ResetBassFilter();
        renderTransitionSeq = seq;
        renderTransitionGeneration = incoming.Generation;
        renderTargetRate = double.IsFinite(plan.TargetPlaybackRate) && plan.TargetPlaybackRate > 0
            ? Math.Clamp(plan.TargetPlaybackRate, 0.25, 4.0) : 1.0;
        renderInitialRate = double.IsFinite(plan.InitialPlaybackRate) && plan.InitialPlaybackRate > 0
            ? Math.Clamp(plan.InitialPlaybackRate, 0.25, 4.0) : 1.0;
        rateElapsedFrames = 0;
        rateHoldFrames = DeckChannel.JsRound(Math.Max(0, plan.RateHoldSec - late) * SampleRate);
        rateRecoverFrames = DeckChannel.JsRound(plan.RateRecoverSec * SampleRate);
        renderBassSwap = plan.BassSwap;
        renderOutCurvePower = double.IsFinite(plan.OutCurvePower) && plan.OutCurvePower > 0 ? plan.OutCurvePower : 1.0;
        renderInCurvePower = double.IsFinite(plan.InCurvePower) && plan.InCurvePower > 0 ? plan.InCurvePower : 1.0;
        renderOutHold = plan.OutHold;

        if (renderOutgoing == null || plan.Kind == "none" || cut || plan.DurationSec <= 0)
        {
            ResetRate();
            CompleteRenderTransition();
            return;
        }

        transitionElapsedFrames = 0;
        transitionTotalFrames = Math.Max(1, DeckChannel.JsRound((plan.DurationSec - late) * SampleRate));
        renderMode = RenderMode.Crossfading;
        PublishProgress(0.0);
        Volatile.Write(ref publishedTransitionGeneration, renderTransitionGeneration);
    }

    private static double ComputeOutgoingBassDb(double progress)
    {
        if (progress <= 0.15) return 0.0;
        if (progress >= 0.75) return BassSwapCutDb;
        return BassSwapCutDb * ((progress - 0.15) / (0.75 - 0.15));
    }

    private static double ComputeIncomingBassDb(double progress)
    {
        if (progress <= 0.25) return BassSwapCutDb;
        if (progress >= 0.85) return 0.0;
        return BassSwapCutDb * (1.0 - (progress - 0.25) / (0.85 - 0.25));
    }

    private static void WriteSingle(int n, double[] l, double[] r, Span<float> outStereo)
    {
        for (int i = 0; i < n; i++) WriteFrame(outStereo, i, l[i], r[i]);
    }

    private static void WriteFrame(Span<float> outStereo, int frame, double l, double r)
    {
        float fl = (float)l;
        float fr = (float)r;
        outStereo[frame * 2] = float.IsFinite(fl) ? fl : 0f;
        outStereo[frame * 2 + 1] = float.IsFinite(fr) ? fr : 0f;
    }

    private enum RenderMode
    {
        None,
        ActiveFadeIn,
        Crossfading,
        Cancelling
    }

    private enum CommandKind
    {
        None,
        SetActive,
        BeginTransition,
        CancelTransition,
        AbortTransition
    }

    private readonly struct Command(CommandKind kind, DeckChannel? deck, TransitionPlan? plan, long seq)
    {
        public readonly CommandKind Kind = kind;
        public readonly DeckChannel? Deck = deck;
        public readonly TransitionPlan? Plan = plan;
        public readonly long Seq = seq;
    }

    private sealed class CommandNode(Command cmd)
    {
        public Command Cmd = cmd;
        public CommandNode? Next;
    }
}
