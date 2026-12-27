using System.Collections.Concurrent;
using System.Runtime.InteropServices;
using NAudio.Wave;
using Openfy.Core;
using Openfy.Windows.Audio;
using Xunit;

namespace Openfy.Audio.Tests;

public class MixTransitionTests
{
    private const int MixRate = 48000;
    private static readonly double LimiterCeiling = Loudness.DbToGain(Loudness.LimiterThresholdDb);

    private sealed class FiniteSamplesProvider(float[] samples, int channels, int rate) : IWaveProvider
    {
        private int position;
        public WaveFormat WaveFormat { get; } = WaveFormat.CreateIeeeFloatWaveFormat(rate, channels);
        public int Read(byte[] buffer, int offset, int count) => Read(buffer.AsSpan(offset, count));
        public int Read(Span<byte> data)
        {
            int maxFloats = data.Length / 4;
            int count = Math.Min(maxFloats, samples.Length - position);
            if (count <= 0) return 0;
            var target = MemoryMarshal.Cast<byte, float>(data[..(count * 4)]);
            samples.AsSpan(position, count).CopyTo(target);
            position += count;
            return count * 4;
        }
    }

    private static float[] Sine(double frequency, double amplitude, double seconds, int channels = 2, int rate = MixRate)
    {
        int frames = (int)Math.Round(seconds * rate);
        var data = new float[frames * channels];
        for (int frame = 0; frame < frames; frame++)
        {
            float sample = (float)(amplitude * Math.Sin(2 * Math.PI * frequency * frame / rate));
            for (int ch = 0; ch < channels; ch++)
                data[frame * channels + ch] = sample;
        }
        return data;
    }

    private static float[] DualTone(double freqA, double freqB, double amplitudeEach, double seconds, int channels = 2, int rate = MixRate)
    {
        int frames = (int)Math.Round(seconds * rate);
        var data = new float[frames * channels];
        for (int frame = 0; frame < frames; frame++)
        {
            double t = (double)frame / rate;
            float sample = (float)(amplitudeEach * (Math.Sin(2 * Math.PI * freqA * t) + Math.Sin(2 * Math.PI * freqB * t)));
            for (int ch = 0; ch < channels; ch++)
                data[frame * channels + ch] = sample;
        }
        return data;
    }

    private static float[] RenderFrames(DeckMixerProvider mixer, int totalFrames, int blockFrames = 480)
    {
        var output = new float[totalFrames * 2];
        int done = 0;
        while (done < totalFrames)
        {
            int n = Math.Min(blockFrames, totalFrames - done);
            int bytes = mixer.Read(MemoryMarshal.AsBytes(output.AsSpan(done * 2, n * 2)));
            Assert.Equal(n * 8, bytes);
            done += n;
        }
        return output;
    }

    private static double Rms(float[] stereoSamples, int fromFrame, int toFrame, int channel = 0)
    {
        double sum = 0;
        int count = 0;
        for (int f = fromFrame; f < toFrame; f++)
        {
            double s = stereoSamples[f * 2 + channel];
            sum += s * s;
            count++;
        }
        return Math.Sqrt(sum / count);
    }

    private static double ToneAmplitude(float[] stereoSamples, int fromFrame, int toFrame, double frequencyHz, int rate = MixRate, int channel = 0)
    {
        int n = toFrame - fromFrame;
        double re = 0;
        double im = 0;
        double step = 2 * Math.PI * frequencyHz / rate;
        for (int i = 0; i < n; i++)
        {
            double s = stereoSamples[(fromFrame + i) * 2 + channel];
            double angle = step * i;
            re += s * Math.Cos(angle);
            im -= s * Math.Sin(angle);
        }
        return 2.0 * Math.Sqrt(re * re + im * im) / n;
    }

    private static TransitionPlan Plan(
        string kind = "crossfade",
        double durationSec = 2.0,
        double outgoingStartSec = 1.0,
        double incomingStartSec = 0.0,
        bool bassSwap = false,
        double initialRate = 1.0,
        double targetRate = 1.0,
        double outCurvePower = 1.0,
        double inCurvePower = 1.0,
        double outHold = 0.0)
        => new(kind, durationSec, outgoingStartSec, incomingStartSec, bassSwap, initialRate, targetRate, 5.0, 0.8,
            outCurvePower, inCurvePower, kind == "beatmatch" ? durationSec : 0,
            kind == "beatmatch" ? MixAnalysis.RateRecoverSeconds : 0, outHold);

    private static string CreateTempWav(double frequencyHz, double durationSec, int sampleRate = MixRate, int channels = 2, double amplitude = 0.35)
    {
        string path = Path.Combine(Path.GetTempPath(), $"openfy-mix-{Guid.NewGuid():N}.wav");
        var samples = Sine(frequencyHz, amplitude, durationSec, channels, sampleRate);
        using var writer = new WaveFileWriter(path, new WaveFormat(sampleRate, 16, channels));
        writer.WriteSamples(samples, 0, samples.Length);
        return path;
    }

    [Fact]
    public void RenderPathIsZeroAllocationAcrossSingleDeckCrossfadeAndCancel()
    {
        var mixer = new DeckMixerProvider(MixRate);
        var deckA = new DeckChannel(new FiniteSamplesProvider(Sine(440, 0.4, 8.0), 2, MixRate), 0, 1);
        var deckB = new DeckChannel(new FiniteSamplesProvider(Sine(880, 0.4, 8.0), 2, MixRate), 0, 2);

        var buf = new byte[480 * 8]; // 10 ms stereo float
        var smallBuf = new byte[32 * 8]; // sub-block for cancel ramp measurement

        // 1. Single deck active
        mixer.SetActiveDeck(deckA);
        for (int i = 0; i < 10; i++) mixer.Read(buf);

        long beforeSingle = GC.GetAllocatedBytesForCurrentThread();
        for (int i = 0; i < 60; i++) mixer.Read(buf);
        long allocSingle = GC.GetAllocatedBytesForCurrentThread() - beforeSingle;
        Assert.Equal(0, allocSingle);

        // 2. Bass-swap crossfade active
        mixer.BeginTransition(deckB, Plan(kind: "beatmatch", durationSec: 4.0, bassSwap: true, initialRate: 1.03, targetRate: 1.0));
        for (int i = 0; i < 5; i++) mixer.Read(buf); // drain command and settle render state

        long beforeCrossfade = GC.GetAllocatedBytesForCurrentThread();
        for (int i = 0; i < 60; i++) mixer.Read(buf);
        long allocCrossfade = GC.GetAllocatedBytesForCurrentThread() - beforeCrossfade;
        Assert.Equal(0, allocCrossfade);

        // 3. Cancel transition ramp + completion
        mixer.CancelTransition();
        mixer.Read(smallBuf); // drain cancel command and enter RenderMode.Cancelling (480 - 32 = 448 ramp frames left)

        long beforeCancel = GC.GetAllocatedBytesForCurrentThread();
        for (int i = 0; i < 20; i++) mixer.Read(smallBuf); // covers remaining cancel ramp and transition completion
        long allocCancel = GC.GetAllocatedBytesForCurrentThread() - beforeCancel;
        Assert.Equal(0, allocCancel);
        Assert.False(mixer.IsTransitionActive);
    }

    [Fact]
    public void TransitionProgressGrowsMonotonicallyAndEndsAtOne()
    {
        var mixer = new DeckMixerProvider(MixRate);
        var deckA = new DeckChannel(new FiniteSamplesProvider(Sine(440, 0.4, 6.0), 2, MixRate), 0, 1);
        var deckB = new DeckChannel(new FiniteSamplesProvider(Sine(880, 0.4, 6.0), 2, MixRate), 0, 2);
        mixer.SetActiveDeck(deckA);
        RenderFrames(mixer, MixRate / 2);
        Assert.False(mixer.TryGetTransitionProgress(2, out _));

        mixer.BeginTransition(deckB, Plan(durationSec: 2.0));
        double last = -1;
        for (int block = 0; block < 2 * MixRate / 480; block++)
        {
            RenderFrames(mixer, 480);
            Assert.True(mixer.TryGetTransitionProgress(2, out double progress));
            Assert.False(mixer.TryGetTransitionProgress(1, out _));
            Assert.True(progress > last, $"progress {progress} after {last}");
            Assert.InRange(progress, 0.0, 1.0);
            last = progress;
        }
        Assert.Equal(1.0, last, 6);
        RenderFrames(mixer, 4800);
        Assert.True(mixer.TryGetTransitionProgress(2, out double after));
        Assert.Equal(1.0, after, 6);
        Assert.False(mixer.TryGetTransitionProgress(0, out _));
    }

    [Fact]
    public void TransitionProgressIsWithdrawnOnCancelAbortEarlyEofAndNewDeck()
    {
        DeckMixerProvider Mixing(out DeckChannel incoming, out DeckChannel outgoing, double outgoingSeconds = 6.0)
        {
            var mixer = new DeckMixerProvider(MixRate);
            var deckA = outgoing = new DeckChannel(new FiniteSamplesProvider(Sine(440, 0.4, outgoingSeconds), 2, MixRate), 0, 1);
            incoming = new DeckChannel(new FiniteSamplesProvider(Sine(880, 0.4, 6.0), 2, MixRate), 0, 2);
            mixer.SetActiveDeck(deckA);
            RenderFrames(mixer, 4800);
            mixer.BeginTransition(incoming, Plan(durationSec: 3.0));
            RenderFrames(mixer, 4800);
            Assert.True(mixer.TryGetTransitionProgress(2, out _));
            return mixer;
        }

        var cancelled = Mixing(out _, out _);
        cancelled.CancelTransition();
        RenderFrames(cancelled, 4800);
        Assert.False(cancelled.TryGetTransitionProgress(2, out _));

        // A paused output stops reading: the abort is visible before the render thread drains it.
        var aborted = Mixing(out _, out _);
        aborted.AbortTransition();
        Assert.False(aborted.TryGetTransitionProgress(2, out _));
        RenderFrames(aborted, 480);
        Assert.False(aborted.TryGetTransitionProgress(2, out _));

        var skipped = Mixing(out var next, out _);
        skipped.SetActiveDeck(next);
        Assert.False(skipped.TryGetTransitionProgress(2, out _));

        var replaced = Mixing(out var incoming, out _);
        replaced.SetActiveDeck(incoming);
        RenderFrames(replaced, 480);
        Assert.False(replaced.TryGetTransitionProgress(2, out _));

        // Outgoing ends 0.3 s into a 3 s mix: the early-EOF ramp withdraws the mix.
        var drained = Mixing(out _, out var ending, outgoingSeconds: 0.4);
        ending.MarkEof();
        RenderFrames(drained, MixRate);
        Assert.False(drained.TryGetTransitionProgress(2, out _));
    }

    [Fact]
    public void EqualPowerCrossfadeConservesRmsEnergyWithoutDipsOrSpikes()
    {
        var mixer = new DeckMixerProvider(MixRate);
        // 400 Hz and 1100 Hz are orthogonal over every 100 ms (4800-frame) window at 48 kHz.
        const double amplitude = 0.5;
        double expectedRms = amplitude / Math.Sqrt(2.0);
        var deckA = new DeckChannel(new FiniteSamplesProvider(Sine(400, amplitude, 5.0), 2, MixRate), 0, 1);
        var deckB = new DeckChannel(new FiniteSamplesProvider(Sine(1100, amplitude, 5.0), 2, MixRate), 0, 2);

        mixer.SetActiveDeck(deckA);
        RenderFrames(mixer, MixRate); // 1.0 s single deck

        mixer.BeginTransition(deckB, Plan(kind: "crossfade", durationSec: 2.0, bassSwap: false));
        var mixed = RenderFrames(mixer, 3 * MixRate); // 2.0 s crossfade + 1.0 s incoming steady

        Assert.False(mixer.IsTransitionActive);
        Assert.True(mixer.ConsumeTransitionCompleted(out long gen));
        Assert.Equal(2, gen);

        int window = MixRate / 10; // 100 ms = 4800 frames
        for (int start = 0; start + window <= mixed.Length / 2; start += window / 2)
        {
            double rms = Rms(mixed, start, start + window);
            double ratio = rms / expectedRms;
            Assert.InRange(ratio, 0.96, 1.04);
        }
    }

    [Fact]
    public void BassSwapAttenuates80HzWhilePreserving2kHzAndRecoversCleanlyToUnity()
    {
        const double amp = 0.4;
        const double durationSec = 6.0;
        int totalCrossfadeFrames = (int)(durationSec * MixRate);

        // Pass 1: Outgoing 80 Hz + 2 kHz, Incoming silent -> check outgoing bass cut at progress ~0.76
        var mixerOut = new DeckMixerProvider(MixRate);
        var outDeck1 = new DeckChannel(new FiniteSamplesProvider(DualTone(80, 2000, amp, 8.0), 2, MixRate), 0, 1);
        var inSilent = new DeckChannel(new FiniteSamplesProvider(new float[8 * MixRate * 2], 2, MixRate), 0, 2);
        mixerOut.SetActiveDeck(outDeck1);
        RenderFrames(mixerOut, MixRate / 4);
        mixerOut.BeginTransition(inSilent, Plan(kind: "beatmatch", durationSec: durationSec, bassSwap: true));
        var renderedOut = RenderFrames(mixerOut, totalCrossfadeFrames);
        Assert.All(renderedOut, s => Assert.True(float.IsFinite(s)));

        int outFrom = (int)(0.76 * totalCrossfadeFrames);
        int outTo = outFrom + 2400; // 50 ms = 4 cycles of 80 Hz, 100 cycles of 2000 Hz
        double out80 = ToneAmplitude(renderedOut, outFrom, outTo, 80);
        double out2000 = ToneAmplitude(renderedOut, outFrom, outTo, 2000);
        double outBassDiffDb = 20 * Math.Log10(out80 / out2000);
        double midProgressOut = (outFrom + outTo) / 2.0 / totalCrossfadeFrames;
        double expectedOutGain = MixAnalysis.ComputeEqualPowerGains(midProgressOut).OutGain;
        double out2000RelDb = 20 * Math.Log10(out2000 / (amp * expectedOutGain));

        Assert.InRange(outBassDiffDb, -18.5, -13.5);
        Assert.InRange(out2000RelDb, -0.5, 0.5);

        // Pass 2: Outgoing silent, Incoming 80 Hz + 2 kHz -> check incoming bass cut at progress ~0.20 and flat post-transition unity
        var mixerIn = new DeckMixerProvider(MixRate);
        var outSilent = new DeckChannel(new FiniteSamplesProvider(new float[8 * MixRate * 2], 2, MixRate), 0, 1);
        var inDeck2 = new DeckChannel(new FiniteSamplesProvider(DualTone(80, 2000, amp, 9.0), 2, MixRate), 0, 2);
        mixerIn.SetActiveDeck(outSilent);
        RenderFrames(mixerIn, MixRate / 4);
        mixerIn.BeginTransition(inDeck2, Plan(kind: "beatmatch", durationSec: durationSec, bassSwap: true));
        var renderedIn = RenderFrames(mixerIn, totalCrossfadeFrames + MixRate);
        Assert.All(renderedIn, s => Assert.True(float.IsFinite(s)));
        Assert.False(mixerIn.IsTransitionActive);

        int inFrom = (int)(0.20 * totalCrossfadeFrames);
        int inTo = inFrom + 2400;
        double in80 = ToneAmplitude(renderedIn, inFrom, inTo, 80);
        double in2000 = ToneAmplitude(renderedIn, inFrom, inTo, 2000);
        double inBassDiffDb = 20 * Math.Log10(in80 / in2000);
        double midProgressIn = (inFrom + inTo) / 2.0 / totalCrossfadeFrames;
        double expectedInGain = MixAnalysis.ComputeEqualPowerGains(midProgressIn).InGain;
        double in2000RelDb = 20 * Math.Log10(in2000 / (amp * expectedInGain));

        Assert.InRange(inBassDiffDb, -18.5, -13.5);
        Assert.InRange(in2000RelDb, -0.5, 0.5);

        // Post-transition steady state: 80 Hz and 2 kHz both return cleanly to 0 dB unity
        int postFrom = totalCrossfadeFrames + MixRate / 4;
        int postTo = postFrom + 2400;
        double post80Db = 20 * Math.Log10(ToneAmplitude(renderedIn, postFrom, postTo, 80) / amp);
        double post2000Db = 20 * Math.Log10(ToneAmplitude(renderedIn, postFrom, postTo, 2000) / amp);
        Assert.InRange(post80Db, -0.25, 0.25);
        Assert.InRange(post2000Db, -0.25, 0.25);
    }

    [Theory]
    [InlineData(22050, 1)]
    [InlineData(44100, 2)]
    [InlineData(96000, 2)]
    public void ResamplesCrossRateAndAdaptsChannelsCleanly(int sourceRate, int sourceChannels)
    {
        var mixer = new DeckMixerProvider(MixRate);
        const double amp = 0.5;
        var sourceSamples = Sine(1000, amp, 3.0, sourceChannels, sourceRate);
        var deck = new DeckChannel(new FiniteSamplesProvider(sourceSamples, sourceChannels, sourceRate), 0, 1);

        mixer.SetActiveDeck(deck);
        var rendered = RenderFrames(mixer, 2 * MixRate);

        Assert.All(rendered, s => Assert.True(float.IsFinite(s)));
        double ampL = ToneAmplitude(rendered, MixRate / 2, MixRate, 1000, MixRate, channel: 0);
        double ampR = ToneAmplitude(rendered, MixRate / 2, MixRate, 1000, MixRate, channel: 1);
        Assert.InRange(ampL / amp, 0.95, 1.05);
        Assert.InRange(ampR / amp, 0.95, 1.05);
        if (sourceChannels == 1)
        {
            for (int f = 0; f < rendered.Length / 2; f++)
                Assert.Equal(rendered[f * 2], rendered[f * 2 + 1]);
        }
        Assert.InRange(deck.ConsumedSourceSeconds, 1.98, 2.02);
    }

    /// <summary>Renders a beatmatched entry over a silent outgoing deck, so only the incoming song is heard.</summary>
    private static (float[] Audio, DeckChannel Deck) RenderEntry(float[] incoming, double rate, double seconds, int sourceRate = MixRate,
        Action<DeckChannel>? each = null)
    {
        var mixer = new DeckMixerProvider(MixRate);
        var silent = new DeckChannel(new FiniteSamplesProvider(new float[(int)(MixRate * 2 * (seconds + 1))], 2, MixRate));
        var deck = new DeckChannel(new FiniteSamplesProvider(incoming, 2, sourceRate));
        deck.MarkEof();
        mixer.SetActiveDeck(silent);
        mixer.BeginTransition(deck, Plan("beatmatch", durationSec: 4, initialRate: rate));
        if (each == null) return (RenderFrames(mixer, (int)(seconds * MixRate)), deck);
        var output = new float[(int)(seconds * 100) * 480 * 2];
        for (int block = 0; block < output.Length / 960; block++)
        {
            RenderFrames(mixer, 480).CopyTo(output, block * 960);
            each(deck);
        }
        return (output, deck);
    }

    [Theory]
    [InlineData(0.92, 110, 48000)]
    [InlineData(0.92, 440, 48000)]
    [InlineData(1.08, 55, 48000)]
    [InlineData(1.08, 110, 48000)]
    [InlineData(1.08, 440, 48000)]
    [InlineData(1.05, 440, 44100)]
    [InlineData(1.05, 440, 96000)]
    public void BeatmatchKeepsThePitchDuringTheMixAndTheReturnToTempo(double rate, double frequency, int sourceRate)
    {
        var (audio, _) = RenderEntry(Sine(frequency, 0.4, 26, 2, sourceRate), rate, 21, sourceRate);
        // Phase of the tone every 250 ms: its slope is the pitch error.
        const int window = MixRate / 4;
        double last = double.NaN, worst = 0, largestStep = 0;
        for (int from = MixRate / 2; from + window <= audio.Length / 2; from += window)
        {
            double re = 0, im = 0;
            for (int i = 0; i < window; i++)
            {
                double angle = 2 * Math.PI * frequency * (from + i) / MixRate, weight = 0.5 - 0.5 * Math.Cos(2 * Math.PI * i / window);
                re += weight * audio[(from + i) * 2] * Math.Cos(angle);
                im -= weight * audio[(from + i) * 2] * Math.Sin(angle);
            }
            double phase = Math.Atan2(im, re);
            if (!double.IsNaN(last))
            {
                double turned = Math.IEEERemainder(phase - last, 2 * Math.PI) / (2 * Math.PI);
                worst = Math.Max(worst, Math.Abs(1200 * Math.Log2(1 + turned / (0.25 * frequency))));
            }
            last = phase;
            Assert.True(2 * Math.Sqrt(re * re + im * im) / (window * 0.5) > 0.01, $"The tone is gone at {from / (double)MixRate:F2} s");
        }
        // A splice out of phase would be heard as a click: a jump larger than the tone itself can make.
        for (int i = MixRate / 2 + 1; i < audio.Length / 2; i++) largestStep = Math.Max(largestStep, Math.Abs(audio[i * 2] - audio[i * 2 - 2]));
        Assert.True(worst < 5, $"{worst:F2} cents");
        Assert.True(largestStep < 1.25 * 0.4 * 2 * Math.PI * frequency / MixRate, $"Step of {largestStep:F4}");
    }

    [Fact]
    public void UnityRateIsBitExact()
    {
        var random = new Random(3);
        var source = new float[MixRate * 4];
        for (int i = 0; i < source.Length; i++) source[i] = (float)(random.NextDouble() - 0.5);
        var mixer = new DeckMixerProvider(MixRate);
        mixer.SetActiveDeck(new DeckChannel(new FiniteSamplesProvider(source, 2, MixRate)));
        var rendered = RenderFrames(mixer, MixRate, 509);
        Assert.True(rendered.AsSpan().SequenceEqual(source.AsSpan(0, rendered.Length)));
    }

    [Theory]
    [InlineData(0.92)]
    [InlineData(1.08)]
    public void ChangingTheTempoForAMinuteAllocatesNothing(double rate)
    {
        var mixer = new DeckMixerProvider(MixRate);
        mixer.SetActiveDeck(new DeckChannel(new FiniteSamplesProvider(DualTone(110, 330, 0.2, 66), 2, MixRate)));
        mixer.BeginTransition(new DeckChannel(new FiniteSamplesProvider(DualTone(131, 247, 0.2, 72), 2, MixRate)), Plan("beatmatch", durationSec: 64, initialRate: rate));
        var buf = new byte[480 * 8];
        for (int i = 0; i < 200; i++) mixer.Read(buf);
        long before = GC.GetAllocatedBytesForCurrentThread();
        for (int i = 0; i < 6000; i++) mixer.Read(buf);
        Assert.Equal(0, GC.GetAllocatedBytesForCurrentThread() - before);
        Assert.True(mixer.IsTransitionActive);
    }

    [Theory]
    [InlineData(0.93)]
    [InlineData(1.06)]
    public void BeatmatchKeepsEveryHitOnceAndInItsPlace(double rate)
    {
        // A dry hit every half second over a quiet chord.
        const double period = 0.5;
        int frames = 14 * MixRate;
        var source = new float[frames * 2];
        var random = new Random(5);
        for (int i = 0; i < frames; i++)
        {
            double t = (double)i / MixRate, since = t % period;
            double value = 0.03 * (Math.Sin(2 * Math.PI * 130.81 * t) + Math.Sin(2 * Math.PI * 196 * t) + Math.Sin(2 * Math.PI * 261.63 * t))
                + 0.6 * Math.Exp(-since * 60) * (random.NextDouble() - 0.5) * 2;
            source[i * 2] = source[i * 2 + 1] = (float)value;
        }
        var (audio, _) = RenderEntry(source, rate, 4);
        // Onsets: 2 ms blocks much louder than the 20 ms before them.
        const int block = 96;
        var level = new double[audio.Length / 2 / block];
        for (int b = 0; b < level.Length; b++) level[b] = Rms(audio, b * block, (b + 1) * block);
        var hits = new List<double>();
        for (int b = 260; b < level.Length; b++)
        {
            double gain = MixAnalysis.ComputeEqualPowerGains(b * block / (4.0 * MixRate)).InGain;
            double before = level.AsSpan(b - 10, 10).ToArray().Average();
            if (level[b] > 0.15 * gain && level[b] > 3 * before) { hits.Add(b * block / (double)MixRate); b += 20; }
        }
        var expected = Enumerable.Range(1, 40).Select(k => k * period / rate).Where(t => t > 260.0 * block / MixRate && t < 3.99).ToArray();
        Assert.True(expected.Length == hits.Count, $"{expected.Length} hits expected, {hits.Count} heard: {string.Join(" ", hits.Select(h => h.ToString("F3")))}");
        for (int i = 0; i < expected.Length; i++) Assert.InRange((hits[i] - expected[i]) * 1000, -14, 14);
    }

    [Theory]
    [InlineData(0.92)]
    [InlineData(1.08)]
    public void TheClockStaysNearTheAudioAndNeverGoesBack(double rate)
    {
        double last = 0, worst = 0;
        RenderEntry(DualTone(131, 247, 0.2, 26), rate, 21, each: deck =>
        {
            Assert.True(deck.ConsumedSourceSeconds >= last);
            last = deck.ConsumedSourceSeconds;
            worst = Math.Max(worst, Math.Abs(deck.ConsumedSourceSeconds - deck.AudibleSourceSeconds));
        });
        Assert.InRange(worst * 1000, 1, 13);
    }

    [Theory]
    [InlineData(0.92)]
    [InlineData(1.08)]
    public void EndOfFileWhileTheTempoIsChangedStaysCleanAndDrains(double rate)
    {
        for (int extra = 0; extra < 12; extra++)
        {
            double length = 2 + extra * 0.013;
            var (audio, deck) = RenderEntry(Sine(220, 0.4, length), rate, 3.5);
            Assert.All(audio, value => Assert.True(float.IsFinite(value) && Math.Abs(value) <= 0.41));
            Assert.True(deck.IsDrainedEof);
            Assert.InRange(deck.ConsumedSourceSeconds, length - 0.013, length);
        }
    }

    [Fact]
    public void AFadingRecordingKeepsItsLevelThroughTheFirstHalf()
    {
        var mixer = new DeckMixerProvider(MixRate);
        mixer.SetActiveDeck(new DeckChannel(new FiniteSamplesProvider(Sine(500, 0.4, 6), 2, MixRate)));
        mixer.BeginTransition(new DeckChannel(new FiniteSamplesProvider(Sine(1500, 0.4, 6), 2, MixRate)), Plan(durationSec: 4, outHold: 0.5));
        var audio = RenderFrames(mixer, 4 * MixRate);
        foreach (double t in new[] { 0.1, 0.45, 0.6, 0.75, 0.9 })
        {
            int center = (int)(t * 4 * MixRate);
            double expected = 0.4 * MixAnalysis.ComputeEqualPowerGains(t, outHold: 0.5).OutGain;
            Assert.InRange(ToneAmplitude(audio, center - 240, center + 240, 500), expected - 0.01, expected + 0.01);
        }
    }

    [Fact]
    public void BeatmatchHoldsTempoThroughoutOverlapThenRecoversLinearlyOnOutputClock()
    {
        var mixer = new DeckMixerProvider(MixRate);
        var a = new DeckChannel(new FiniteSamplesProvider(Sine(440, 0.3, 6), 2, MixRate));
        var b = new DeckChannel(new FiniteSamplesProvider(Sine(880, 0.3, 14), 2, MixRate));
        mixer.SetActiveDeck(a);
        mixer.BeginTransition(b, Plan("beatmatch", durationSec: 4, bassSwap: true, initialRate: 1.05));
        for (int second = 1; second <= 4; second++)
        {
            RenderFrames(mixer, MixRate, 509);
            Assert.Equal(second * 1.05, b.ConsumedSourceSeconds, 7);
        }
        Assert.False(mixer.IsTransitionActive);
        for (int second = 1; second <= 8; second++)
        {
            RenderFrames(mixer, MixRate, 509);
            // Sum the linearly decreasing rate at the left edge of each output frame.
            double expected = 4.2 + second * (1.05 - 0.05 * (second - 1.0 / MixRate) / 16);
            Assert.Equal(expected, b.ConsumedSourceSeconds, 7);
        }
        double before = b.ConsumedSourceFrames;
        RenderFrames(mixer, MixRate);
        Assert.Equal((double)MixRate, b.ConsumedSourceFrames - before, 5);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void CancellationAlsoStopsRecoveryAfterOutgoingHasGone(bool paused)
    {
        var mixer = new DeckMixerProvider(MixRate);
        var a = new DeckChannel(new FiniteSamplesProvider(Sine(440, 0.3, 1), 2, MixRate));
        var b = new DeckChannel(new FiniteSamplesProvider(Sine(660, 0.3, 3), 2, MixRate));
        mixer.SetActiveDeck(a);
        mixer.BeginTransition(b, Plan("beatmatch", durationSec: 0.5, initialRate: 0.95));
        RenderFrames(mixer, MixRate);
        Assert.False(mixer.IsTransitionActive);
        double before = b.ConsumedSourceFrames;
        if (paused) mixer.AbortTransition();
        else mixer.CancelTransition();
        RenderFrames(mixer, MixRate);
        Assert.Equal((double)MixRate, b.ConsumedSourceFrames - before, 5);
    }

    [Fact]
    public void ScheduledCueSplitsTheCallbackAtTheExactSourceFrameAfterSeek()
    {
        const int cue = 137;
        var mixer = new DeckMixerProvider(MixRate);
        var a = new DeckChannel(new FiniteSamplesProvider(new float[1024], 1, MixRate));
        var b = new DeckChannel(new FiniteSamplesProvider(Enumerable.Repeat(0.5f, 1024).ToArray(), 1, MixRate), generation: 2);
        mixer.SetActiveDeck(a);
        mixer.ScheduleTransition(a, b, Plan(outgoingStartSec: 12 + (double)cue / MixRate), 12);
        var samples = RenderFrames(mixer, 480);
        Assert.Equal(480.0 - cue, b.ConsumedSourceFrames);
        Assert.All(samples.Take((cue + 1) * 2), sample => Assert.Equal(0f, sample));
        Assert.True(samples[(cue + 1) * 2] > 0);
        Assert.True(mixer.TryGetTransitionProgress(2, out double progress));
        Assert.Equal((480.0 - cue) / (2 * MixRate), progress, 10);
    }

    [Theory]
    [InlineData(0.5, false)]
    [InlineData(0.75, false)]
    [InlineData(0.875, true)]
    public void LateCueSkipsAtInitialRateAndShortensOrCutsTheOverlap(double late, bool cut)
    {
        var mixer = new DeckMixerProvider(MixRate);
        var a = new DeckChannel(new FiniteSamplesProvider(Sine(440, 0.3, 2), 2, MixRate));
        var b = new DeckChannel(new FiniteSamplesProvider(Sine(880, 0.3, 2), 2, MixRate), generation: 2);
        mixer.SetActiveDeck(a);
        RenderFrames(mixer, (int)(late * MixRate));
        mixer.ScheduleTransition(a, b, Plan("beatmatch", durationSec: 1, outgoingStartSec: 0, initialRate: 1.05), 0);
        RenderFrames(mixer, 480);
        Assert.Equal(late * 1.05 + 0.01 * (cut ? 1 : 1.05), b.ConsumedSourceSeconds, 8);
        Assert.Equal(!cut, mixer.IsTransitionActive);
        if (cut)
        {
            // Past the original hold boundary there must be no recovery ramp either.
            RenderFrames(mixer, MixRate / 2);
            Assert.Equal(late * 1.05 + 0.51, b.ConsumedSourceSeconds, 8);
        }
        else
        {
            Assert.True(mixer.TryGetTransitionProgress(2, out double progress));
            Assert.Equal(0.01 / (1 - late), progress, 10);
            RenderFrames(mixer, (int)((1 - late) * MixRate) - 480);
            Assert.False(mixer.IsTransitionActive);
        }
        Assert.True(mixer.ConsumeTransitionCompleted(out long generation));
        Assert.Equal(2, generation);
    }

    [Fact]
    public void CancellingAnArmedCueDoesNotConsumeOrPromoteTheStandbyDeck()
    {
        var mixer = new DeckMixerProvider(MixRate);
        var a = new DeckChannel(new FiniteSamplesProvider(Sine(440, 0.3, 1), 2, MixRate));
        var b = new DeckChannel(new FiniteSamplesProvider(Sine(660, 0.3, 1), 2, MixRate), generation: 2);
        mixer.SetActiveDeck(a);
        mixer.ScheduleTransition(a, b, Plan(outgoingStartSec: 0.1), 0);
        RenderFrames(mixer, 480);
        Assert.True(mixer.TryCancelScheduledTransition());
        RenderFrames(mixer, MixRate / 2);
        Assert.False(mixer.HasStarted(b));
        Assert.Equal(0.0, b.ConsumedSourceFrames);
        Assert.False(mixer.ConsumeTransitionCompleted(out _));
    }

    [Fact]
    public void EarlyEofCutsBeatmatchAtUnityFromTheFirstIncomingFrame()
    {
        var mixer = new DeckMixerProvider(MixRate);
        var a = new DeckChannel(new FiniteSamplesProvider(new float[17], 1, MixRate));
        var b = new DeckChannel(new FiniteSamplesProvider(new float[1024], 1, MixRate), generation: 2);
        a.MarkEof();
        mixer.SetActiveDeck(a);
        mixer.ScheduleTransition(a, b, Plan("beatmatch", initialRate: 0.96), 0);

        RenderFrames(mixer, 18);
        Assert.Equal(1.0, b.ConsumedSourceFrames);
        Assert.False(mixer.IsTransitionActive);
    }

    [Theory]
    [InlineData(0.5)]
    [InlineData(0.125)]
    public void CancellationAfterRenderClaimBeforeMonitorCannotRestoreOutgoing(double duration)
    {
        var mixer = new DeckMixerProvider(MixRate);
        var a = new DeckChannel(new FiniteSamplesProvider(new float[MixRate], 1, MixRate));
        var b = new DeckChannel(new FiniteSamplesProvider(Enumerable.Repeat(0.5f, MixRate).ToArray(), 1, MixRate), generation: 2);
        mixer.SetActiveDeck(a);
        mixer.ScheduleTransition(a, b, Plan(durationSec: duration, outgoingStartSec: 0), 0);
        RenderFrames(mixer, 480);

        // No monitor has consumed the start or completion yet.
        Assert.False(mixer.TryCancelScheduledTransition());
        var tail = RenderFrames(mixer, MixRate / 2);
        Assert.True(mixer.HasStarted(b));
        Assert.Equal(480.0 + MixRate / 2, b.ConsumedSourceFrames);
        Assert.Equal(0.5f, tail[^1]);
        Assert.True(mixer.ConsumeTransitionCompleted(out long generation));
        Assert.Equal(2, generation);
        Assert.False(mixer.ConsumeTransitionCompleted(out _));
    }

    [Fact]
    public void GaplessUsesRealEofInsideOneCallbackWithoutSilenceOrAllocation()
    {
        const int end = 173;
        var mixer = new DeckMixerProvider(MixRate);
        var a = new DeckChannel(new FiniteSamplesProvider(Enumerable.Repeat(0.25f, end).ToArray(), 1, MixRate));
        var b = new DeckChannel(new FiniteSamplesProvider(Enumerable.Repeat(-0.5f, 480).ToArray(), 1, MixRate), generation: 2);
        a.MarkEof();
        mixer.SetActiveDeck(a);
        var plan = MixAnalysis.ComputeTransitionPlan(new(2), new(3), new("off", 6));
        mixer.ScheduleTransition(a, b, plan, 0);
        var samples = new float[480 * 2];
        var bytes = MemoryMarshal.AsBytes(samples.AsSpan());
        long before = GC.GetAllocatedBytesForCurrentThread();
        int read = mixer.Read(bytes);
        long allocated = GC.GetAllocatedBytesForCurrentThread() - before;
        Assert.Equal(0, allocated);
        Assert.Equal(bytes.Length, read);
        for (int i = 0; i < samples.Length; i++)
            Assert.Equal(i < end * 2 ? 0.25f : -0.5f, samples[i]);
        Assert.True(mixer.HasStarted(b));
        Assert.True(mixer.ConsumeTransitionCompleted(out long generation));
        Assert.Equal(2, generation);
        Assert.False(mixer.ConsumeTransitionCompleted(out _));
    }

    [Fact]
    public void EarlyOutgoingEofRecoversIncomingToUnityGainAndFlatBassWithin250Ms()
    {
        var mixer = new DeckMixerProvider(MixRate);
        const double amp = 0.4;
        // Outgoing runs out after 0.5 s; transition is configured for 6.0 s with bass swap.
        var outDeck = new DeckChannel(new FiniteSamplesProvider(Sine(440, 0.3, 0.5), 2, MixRate), 0, 1);
        var inDeck = new DeckChannel(new FiniteSamplesProvider(DualTone(80, 2000, amp, 5.0), 2, MixRate), 0, 2);

        outDeck.MarkEof();
        mixer.SetActiveDeck(outDeck);
        mixer.BeginTransition(inDeck, Plan(kind: "beatmatch", durationSec: 6.0, bassSwap: true));

        // Render 0.5 s (drains outgoing) + 0.25 s (early drain recovery ramp is 180 ms) + 0.1 s steady check.
        var rendered = RenderFrames(mixer, (int)(0.85 * MixRate));
        Assert.All(rendered, s => Assert.True(float.IsFinite(s)));
        Assert.False(mixer.IsTransitionActive);
        Assert.True(mixer.ConsumeTransitionCompleted(out long gen));
        Assert.Equal(2, gen);

        // At 0.75 s .. 0.80 s (250 ms after outgoing EOF), incoming must already be back at 0 dB unity and flat bass.
        int checkFrom = (int)(0.75 * MixRate);
        int checkTo = checkFrom + 2400; // 50 ms
        double db80 = 20 * Math.Log10(ToneAmplitude(rendered, checkFrom, checkTo, 80) / amp);
        double db2000 = 20 * Math.Log10(ToneAmplitude(rendered, checkFrom, checkTo, 2000) / amp);
        Assert.InRange(db80, -0.3, 0.3);
        Assert.InRange(db2000, -0.3, 0.3);
    }

    [Fact]
    public void CancelAndAbortTransitionsRampCleanlyWithoutStaleGenerationCollisions()
    {
        // 1. CancelTransition ramps smoothly over 10 ms and emits completion for the active generation
        var mixer = new DeckMixerProvider(MixRate);
        var deck1 = new DeckChannel(new FiniteSamplesProvider(Sine(220, 0.4, 5.0), 2, MixRate), 0, 10);
        var deck2 = new DeckChannel(new FiniteSamplesProvider(Sine(330, 0.4, 5.0), 2, MixRate), 0, 11);

        mixer.SetActiveDeck(deck1);
        RenderFrames(mixer, MixRate / 4);
        mixer.BeginTransition(deck2, Plan(kind: "beatmatch", durationSec: 4.0, bassSwap: true));
        var preCancel = RenderFrames(mixer, MixRate / 2);
        Assert.True(mixer.IsTransitionActive);

        mixer.CancelTransition();
        var cancelTail = RenderFrames(mixer, MixRate / 10); // 100 ms >> 10 ms anti-click ramp

        Assert.False(mixer.IsTransitionActive);
        Assert.True(mixer.ConsumeTransitionCompleted(out long gen11));
        Assert.Equal(11, gen11);
        Assert.False(mixer.ConsumeTransitionCompleted(out _));

        // Verify no large step discontinuity at the cancel boundary
        float prevL = preCancel[^2];
        double maxStep = Math.Abs(cancelTail[0] - prevL);
        for (int i = 2; i < cancelTail.Length; i += 2)
            maxStep = Math.Max(maxStep, Math.Abs(cancelTail[i] - cancelTail[i - 2]));
        Assert.True(maxStep < 0.08, $"Cancel transition produced excessive sample jump {maxStep}");

        // 2. Superseded transition emits old generation then new generation cleanly
        var deck3 = new DeckChannel(new FiniteSamplesProvider(Sine(440, 0.4, 5.0), 2, MixRate), 0, 12);
        var deck4 = new DeckChannel(new FiniteSamplesProvider(Sine(550, 0.4, 5.0), 2, MixRate), 0, 13);
        mixer.BeginTransition(deck3, Plan(durationSec: 4.0));
        RenderFrames(mixer, MixRate / 10);
        mixer.BeginTransition(deck4, Plan(durationSec: 0.2));
        RenderFrames(mixer, MixRate / 2);

        Assert.False(mixer.IsTransitionActive);
        Assert.True(mixer.ConsumeTransitionCompleted(out long firstGen));
        Assert.True(mixer.ConsumeTransitionCompleted(out long secondGen));
        Assert.Equal(12, firstGen);
        Assert.Equal(13, secondGen);
        Assert.False(mixer.ConsumeTransitionCompleted(out _));

        // 3. AbortTransition immediately drops outgoing and fades in active without emitting completion
        var deck5 = new DeckChannel(new FiniteSamplesProvider(Sine(660, 0.4, 5.0), 2, MixRate), 0, 14);
        mixer.BeginTransition(deck5, Plan(durationSec: 4.0, bassSwap: true));
        RenderFrames(mixer, MixRate / 10);
        Assert.True(mixer.IsTransitionActive);

        mixer.AbortTransition();
        Assert.False(mixer.IsTransitionActive);
        var afterAbort = RenderFrames(mixer, MixRate / 10);
        Assert.All(afterAbort, s => Assert.True(float.IsFinite(s)));
        Assert.False(mixer.ConsumeTransitionCompleted(out _));
        Assert.InRange(Rms(afterAbort, MixRate / 20, afterAbort.Length / 2), 0.25, 0.32);
    }

    [Fact]
    public void ForceLimiterEngagesSafetyLimiterEvenWithFlatEqAndZeroNormalization()
    {
        // Sum two 0.9 amplitude sines in DeckMixerProvider at crossfade midpoint -> peak ~1.27 > 0 dBFS
        var mixer = new DeckMixerProvider(MixRate);
        var deckA = new DeckChannel(new FiniteSamplesProvider(Sine(400, 0.9, 3.0), 2, MixRate), 0, 1);
        var deckB = new DeckChannel(new FiniteSamplesProvider(Sine(1100, 0.9, 3.0), 2, MixRate), 0, 2);

        mixer.SetActiveDeck(deckA);
        mixer.BeginTransition(deckB, Plan(durationSec: 2.0, bassSwap: false));

        var effects = new EffectsProvider(mixer);
        effects.SetEffects(Equalizer.Default());
        effects.SetNormalizationGain(0);

        Assert.True(effects.Bypassed);
        effects.SetForceLimiter(true);
        Assert.False(effects.Bypassed);

        var output = new float[2 * MixRate * 2];
        int frames = 2 * MixRate;
        int done = 0;
        while (done < frames)
        {
            int n = Math.Min(480, frames - done);
            int bytes = effects.Read(MemoryMarshal.AsBytes(output.AsSpan(done * 2, n * 2)));
            Assert.Equal(n * 8, bytes);
            done += n;
        }

        float peak = output.Max(Math.Abs);
        Assert.True(peak <= LimiterCeiling + 1e-6, $"Peak {peak} exceeds -1 dBFS ceiling {LimiterCeiling}");
        Assert.True(peak > 0.80, $"Peak {peak} was unexpectedly muted");

        effects.SetForceLimiter(false);
        Assert.True(effects.Bypassed);
    }

    [Theory]
    [InlineData(0.85, 1.25)]
    [InlineData(1.25, 0.85)]
    public void AsymmetricCurveShapingMatchesEqualPowerGainFormula(double outCurvePower, double inCurvePower)
    {
        const double amplitude = 0.5;
        const double durationSec = 4.0;
        int totalFrames = (int)(durationSec * MixRate);

        var mixer = new DeckMixerProvider(MixRate);
        // 500 Hz and 1500 Hz are orthogonal over every 10 ms (480-frame) window at 48 kHz.
        var deckA = new DeckChannel(new FiniteSamplesProvider(Sine(500, amplitude, 6.0), 2, MixRate), 0, 1);
        var deckB = new DeckChannel(new FiniteSamplesProvider(Sine(1500, amplitude, 6.0), 2, MixRate), 0, 2);

        mixer.SetActiveDeck(deckA);
        RenderFrames(mixer, MixRate / 4);

        mixer.BeginTransition(deckB, Plan(
            kind: "crossfade",
            durationSec: durationSec,
            bassSwap: false,
            outCurvePower: outCurvePower,
            inCurvePower: inCurvePower));
        var rendered = RenderFrames(mixer, totalFrames);

        Assert.All(rendered, s => Assert.True(float.IsFinite(s)));
        Assert.False(mixer.IsTransitionActive);

        foreach (double t in new[] { 0.25, 0.50, 0.75 })
        {
            int center = (int)(t * totalFrames);
            int from = center - 240;
            int to = center + 240; // 10 ms window = 5 cycles @ 500 Hz, 15 cycles @ 1500 Hz
            double outAmp = ToneAmplitude(rendered, from, to, 500);
            double inAmp = ToneAmplitude(rendered, from, to, 1500);
            var expected = MixAnalysis.ComputeEqualPowerGains(t, outCurvePower, inCurvePower);

            double outErrDb = 20 * Math.Log10(outAmp / (amplitude * expected.OutGain));
            double inErrDb = 20 * Math.Log10(inAmp / (amplitude * expected.InGain));
            Assert.InRange(outErrDb, -0.4, 0.4);
            Assert.InRange(inErrDb, -0.4, 0.4);
        }
    }

    [Fact]
    public void RenderPathIsZeroAllocationDuringAsymmetricCurveCrossfadeAndCancel()
    {
        var mixer = new DeckMixerProvider(MixRate);
        var deckA = new DeckChannel(new FiniteSamplesProvider(Sine(440, 0.4, 8.0), 2, MixRate), 0, 1);
        var deckB = new DeckChannel(new FiniteSamplesProvider(Sine(880, 0.4, 8.0), 2, MixRate), 0, 2);

        var buf = new byte[480 * 8];
        var smallBuf = new byte[32 * 8];

        mixer.SetActiveDeck(deckA);
        for (int i = 0; i < 10; i++) mixer.Read(buf);

        mixer.BeginTransition(deckB, Plan(
            kind: "beatmatch",
            durationSec: 4.0,
            bassSwap: true,
            initialRate: 1.03,
            targetRate: 1.0,
            outCurvePower: 0.85,
            inCurvePower: 1.25));
        for (int i = 0; i < 5; i++) mixer.Read(buf);

        long beforeCrossfade = GC.GetAllocatedBytesForCurrentThread();
        for (int i = 0; i < 60; i++) mixer.Read(buf);
        long allocCrossfade = GC.GetAllocatedBytesForCurrentThread() - beforeCrossfade;
        Assert.Equal(0, allocCrossfade);

        mixer.CancelTransition();
        mixer.Read(smallBuf);

        long beforeCancel = GC.GetAllocatedBytesForCurrentThread();
        for (int i = 0; i < 20; i++) mixer.Read(smallBuf);
        long allocCancel = GC.GetAllocatedBytesForCurrentThread() - beforeCancel;
        Assert.Equal(0, allocCancel);
        Assert.False(mixer.IsTransitionActive);
    }

    [Fact]
    public void CancelAndEarlyEofFromAsymmetricCurvesAreClickFreeAndRecoverToUnity()
    {
        const double amp = 0.4;

        // 1. CancelTransition at t = 0.35 on outCurvePower = 1.25, inCurvePower = 0.85
        var mixerCancel = new DeckMixerProvider(MixRate);
        var out1 = new DeckChannel(new FiniteSamplesProvider(Sine(220, amp, 5.0), 2, MixRate), 0, 1);
        var in1 = new DeckChannel(new FiniteSamplesProvider(DualTone(80, 2000, amp, 5.0), 2, MixRate), 0, 2);
        mixerCancel.SetActiveDeck(out1);
        RenderFrames(mixerCancel, MixRate / 4);
        mixerCancel.BeginTransition(in1, Plan(
            kind: "beatmatch",
            durationSec: 4.0,
            bassSwap: true,
            outCurvePower: 1.25,
            inCurvePower: 0.85));
        var preCancel = RenderFrames(mixerCancel, (int)(0.35 * 4.0 * MixRate));
        Assert.True(mixerCancel.IsTransitionActive);

        mixerCancel.CancelTransition();
        var cancelTail = RenderFrames(mixerCancel, MixRate / 5); // 200 ms

        Assert.All(preCancel, s => Assert.True(float.IsFinite(s)));
        Assert.All(cancelTail, s => Assert.True(float.IsFinite(s)));
        Assert.False(mixerCancel.IsTransitionActive);
        Assert.True(mixerCancel.ConsumeTransitionCompleted(out long gen2));
        Assert.Equal(2, gen2);

        // Theoretical max continuous step for amp * (sin(80) + sin(2000)) at 48 kHz is ~0.109.
        double maxNaturalStep = amp * 2.0 * Math.PI * (80.0 + 2000.0) / MixRate;
        double maxCancelStep = Math.Abs(cancelTail[0] - preCancel[^2]);
        for (int i = 2; i < cancelTail.Length; i += 2)
            maxCancelStep = Math.Max(maxCancelStep, Math.Abs(cancelTail[i] - cancelTail[i - 2]));
        Assert.True(maxCancelStep <= maxNaturalStep + 0.02, $"Cancel from asymmetric curve produced jump {maxCancelStep} (natural max {maxNaturalStep})");

        int tailTo = cancelTail.Length / 2;
        int tailFrom = tailTo - 2400; // 50 ms
        Assert.InRange(20 * Math.Log10(ToneAmplitude(cancelTail, tailFrom, tailTo, 80) / amp), -0.3, 0.3);
        Assert.InRange(20 * Math.Log10(ToneAmplitude(cancelTail, tailFrom, tailTo, 2000) / amp), -0.3, 0.3);

        // 2. Early outgoing EOF via MarkEof() at 0.5 s on outCurvePower = 1.25, inCurvePower = 0.85
        var mixerEof = new DeckMixerProvider(MixRate);
        var out2 = new DeckChannel(new FiniteSamplesProvider(Sine(440, 0.3, 0.5), 2, MixRate), 0, 3);
        var in2 = new DeckChannel(new FiniteSamplesProvider(DualTone(80, 2000, amp, 5.0), 2, MixRate), 0, 4);
        out2.MarkEof();
        mixerEof.SetActiveDeck(out2);
        mixerEof.BeginTransition(in2, Plan(
            kind: "beatmatch",
            durationSec: 6.0,
            bassSwap: true,
            outCurvePower: 1.25,
            inCurvePower: 0.85));

        var eofRendered = RenderFrames(mixerEof, (int)(0.85 * MixRate));
        Assert.All(eofRendered, s => Assert.True(float.IsFinite(s)));
        Assert.False(mixerEof.IsTransitionActive);
        Assert.True(mixerEof.ConsumeTransitionCompleted(out long gen4));
        Assert.Equal(4, gen4);

        double maxEofNaturalStep = maxNaturalStep + 0.3 * 2.0 * Math.PI * 440.0 / MixRate;
        double maxEofStep = 0;
        for (int i = 2; i < eofRendered.Length; i += 2)
            maxEofStep = Math.Max(maxEofStep, Math.Abs(eofRendered[i] - eofRendered[i - 2]));
        Assert.True(maxEofStep <= maxEofNaturalStep + 0.02, $"Early EOF recovery from asymmetric curve produced jump {maxEofStep} (natural max {maxEofNaturalStep})");

        int checkFrom = (int)(0.75 * MixRate);
        int checkTo = checkFrom + 2400;
        Assert.InRange(20 * Math.Log10(ToneAmplitude(eofRendered, checkFrom, checkTo, 80) / amp), -0.3, 0.3);
        Assert.InRange(20 * Math.Log10(ToneAmplitude(eofRendered, checkFrom, checkTo, 2000) / amp), -0.3, 0.3);
    }

    [Fact]
    public void LongSmartDurationBeatmatchPlanRendersCleanlyWithVarispeedAndBassSwap()
    {
        var outgoing = new TransitionTrackInput(
            180.0,
            new TrackMixAnalysis(120.0, 0.0, "8A", OutroStartMs: 175_000, AnalyzedAt: 1000, OutroFadeStartMs: 155_000,
                OutroBpm: 120.0, OutroDownbeatMs: 150_000, OutroGridConfidence: 0.9));
        var incoming = new TransitionTrackInput(
            180.0,
            new TrackMixAnalysis(124.0, 0.0, "8A", IntroEndMs: 2_000, AnalyzedAt: 1000, IntroPeakMs: 18_000,
                IntroBpm: 124.0, IntroDownbeatMs: 2_000, IntroGridConfidence: 0.9));

        var plan = MixAnalysis.ComputeTransitionPlan(outgoing, incoming, new TransitionOptions("automix", 6.0, SmartDuration: true));
        Assert.Equal("beatmatch", plan.Kind);
        Assert.True(plan.DurationSec > 12.0, $"Expected > 12 s smart duration, got {plan.DurationSec}");
        Assert.True(plan.BassSwap);

        var mixer = new DeckMixerProvider(MixRate);
        double deckSeconds = plan.DurationSec + 4.0;
        var deckA = new DeckChannel(new FiniteSamplesProvider(Sine(440, 0.35, deckSeconds), 2, MixRate), 0, 10);
        var deckB = new DeckChannel(new FiniteSamplesProvider(Sine(880, 0.35, deckSeconds), 2, MixRate), 0, 11);

        mixer.SetActiveDeck(deckA);
        RenderFrames(mixer, MixRate / 4);
        mixer.BeginTransition(deckB, plan);

        const double postRenderSec = 0.5;
        int renderTotalFrames = (int)Math.Round((plan.DurationSec + postRenderSec) * MixRate);
        var rendered = RenderFrames(mixer, renderTotalFrames);

        Assert.All(rendered, s => Assert.True(float.IsFinite(s)));
        Assert.False(mixer.IsTransitionActive);
        Assert.True(mixer.ConsumeTransitionCompleted(out long gen));
        Assert.Equal(11, gen);

        double expectedConsumed =
            (plan.DurationSec + postRenderSec) * plan.InitialPlaybackRate
            + (plan.TargetPlaybackRate - plan.InitialPlaybackRate) * postRenderSec * postRenderSec / (2 * plan.RateRecoverSec);
        Assert.InRange(deckB.ConsumedSourceSeconds, expectedConsumed - 0.02, expectedConsumed + 0.02);
    }

    [Theory]
    [InlineData(-12, 1.0)]
    [InlineData(0, 1.06)]
    public void LevelsArriveEveryTenthOfASecondWithoutTheNormalization(double normalizationDb, double rate)
    {
        var mixer = new DeckMixerProvider(MixRate);
        var deck = new DeckChannel(new FiniteSamplesProvider(Sine(500, 0.4, 8), 2, MixRate), normalizationDb);
        mixer.SetActiveDeck(new DeckChannel(new FiniteSamplesProvider(new float[MixRate * 2 * 8], 2, MixRate)));
        mixer.BeginTransition(deck, Plan("beatmatch", durationSec: 6, initialRate: rate));
        RenderFrames(mixer, MixRate * 4);
        var levels = new List<(double At, double Rms)>();
        while (deck.TryReadLevel(out double at, out double rms)) levels.Add((at, rms));
        Assert.Equal(40, levels.Count);
        Assert.All(levels, item => Assert.InRange(item.Rms, 0.27, 0.295));
        for (int i = 0; i < levels.Count; i++) Assert.InRange(levels[i].At, (i + 1) * 0.1 * rate - 0.015, (i + 1) * 0.1 * rate + 0.015);
        // Nobody reading must neither block nor allocate: the oldest levels stay and the rest are dropped.
        RenderFrames(mixer, MixRate);
        Assert.True(deck.TryReadLevel(out double next, out _));
        Assert.InRange(next, 4.1 * rate - 0.015, 4.1 * rate + 0.015);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void AFadingSongWithoutCuesIsMixedBeforeItGoesSilent(bool watched)
    {
        const double duration = 90, fadeFrom = 68;
        var ending = Sine(500, 0.4, duration);
        for (int i = 0; i < ending.Length; i++) ending[i] *= (float)Math.Pow(Math.Clamp(1 - (i / 2 / (double)MixRate - fadeFrom) / 16, 0, 1), 2);
        var plan = MixAnalysis.ComputeTransitionPlan(new(duration), new(200), new("automix", 6));
        Assert.True(plan.WatchEnding);
        var mixer = new DeckMixerProvider(MixRate);
        var outgoing = new DeckChannel(new FiniteSamplesProvider(ending, 2, MixRate));
        var incoming = new DeckChannel(new FiniteSamplesProvider(Sine(900, 0.4, 40), 2, MixRate), 0, 2);
        outgoing.MarkEof();
        mixer.SetActiveDeck(outgoing);
        mixer.ScheduleTransition(outgoing, incoming, plan, 0);
        var watch = new EndingWatch(duration);
        int blocks = 0, quiet = 0, longest = 0;
        for (; blocks < 960; blocks++)
        {
            var audio = RenderFrames(mixer, MixRate / 10);
            while (outgoing.TryReadLevel(out double at, out double rms))
                if (watched && watch.Sample(at, rms) && !mixer.HasStarted(incoming))
                    Assert.True(mixer.TryStartScheduledNow(MixAnalysis.WatchedEndingPlan(plan, outgoing.ConsumedSourceSeconds, duration)));
            quiet = Rms(audio, 0, audio.Length / 2) < 0.4 / Math.Sqrt(2) * 0.1 ? quiet + 1 : 0;
            longest = Math.Max(longest, quiet);
        }
        if (watched) Assert.True(longest < 20, $"{longest / 10.0} s below -20 dB");
        else Assert.True(longest >= 20, "The case must be silent without the watcher.");
    }

    [Fact]
    public async Task StartPreparedNowOnlyMovesTheSongThatIsStillWaiting()
    {
        string pathA = CreateTempWav(440, 8.0), pathB = CreateTempWav(660, 6.0);
        try
        {
            using var client = new BackendClient();
            await using var engine = new AudioEngine(client);
            engine.SetVolume(0);
            var started = new TaskCompletionSource<long>(TaskCreationOptions.RunContinuationsAsynchronously);
            engine.TransitionStarted += g => started.TrySetResult(g);
            await engine.OpenAsync(pathA, false, 0, true, 1);
            var plan = Plan(durationSec: 1, outgoingStartSec: 7);
            Assert.False(engine.StartPreparedNow(2, plan));
            await engine.PrepareNextAsync(pathB, false, 0, 0, 2, plan);
            Assert.False(engine.StartPreparedNow(3, plan));
            double now = engine.Position;
            Assert.True(engine.StartPreparedNow(2, MixAnalysis.WatchedEndingPlan(plan, now, engine.Duration)));
            Assert.Equal(2, await started.Task.WaitAsync(TimeSpan.FromSeconds(3)));
            Assert.False(engine.StartPreparedNow(2, plan));
            Assert.InRange(engine.Position, 0, 2.5);
            Assert.InRange(engine.TransitionLateSeconds, 0, 0.25);
        }
        finally { File.Delete(pathA); File.Delete(pathB); }
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task AudioEngineAutoMixTransitionCompletesWithoutFiringEndedOnOutgoingDeck(bool gapless)
    {
        string pathA = CreateTempWav(440, 3.0);
        string pathB = CreateTempWav(660, 3.5);
        try
        {
            using var client = new BackendClient();
            await using var engine = new AudioEngine(client);
            engine.SetVolume(0);

            var started = new TaskCompletionSource<long>(TaskCreationOptions.RunContinuationsAsynchronously);
            var completed = new TaskCompletionSource<long>(TaskCreationOptions.RunContinuationsAsynchronously);
            int endedCount = 0;
            string? failure = null;

            engine.TransitionStarted += g => started.TrySetResult(g);
            engine.TransitionCompleted += g => completed.TrySetResult(g);
            engine.Ended += () => Interlocked.Increment(ref endedCount);
            engine.Failed += msg => failure = msg;

            await engine.OpenAsync(pathA, false, 0, true, 1);
            var plan = gapless
                ? MixAnalysis.ComputeTransitionPlan(new(3), new(3.5), new("off", 6))
                : Plan(kind: "beatmatch", durationSec: 0.9, outgoingStartSec: 0.7, bassSwap: true, initialRate: 1.02);
            await engine.PrepareNextAsync(pathB, false, 0.0, 0.0, 2, plan);

            long startedGen = await started.Task.WaitAsync(TimeSpan.FromSeconds(10));
            Assert.Equal(2, startedGen);
            Assert.Equal(0, Volatile.Read(ref endedCount));

            long completedGen = await completed.Task.WaitAsync(TimeSpan.FromSeconds(10));
            Assert.Equal(2, completedGen);
            Assert.Equal(0, Volatile.Read(ref endedCount));
            Assert.Null(failure);
            Assert.True(engine.Playing);
            Assert.InRange(engine.Duration, 3.3, 3.7);

            double posAfter = engine.Position;
            await Task.Delay(250);
            Assert.True(engine.Position > posAfter + 0.05, $"Deck B position did not advance ({posAfter:F3} -> {engine.Position:F3})");
            Assert.Null(failure);
        }
        finally
        {
            File.Delete(pathA);
            File.Delete(pathB);
        }
    }

    [Fact]
    public async Task RapidPrepareAndCancelPreparedNextStressTestHasNoObjectDisposedException()
    {
        string pathA = CreateTempWav(440, 4.0);
        string pathB = CreateTempWav(550, 4.0);
        try
        {
            using var client = new BackendClient();
            await using var engine = new AudioEngine(client);
            engine.SetVolume(0);

            string? failure = null;
            engine.Failed += msg => failure = msg;

            await engine.OpenAsync(pathA, false, 0, true, 1);
            var plan = Plan(durationSec: 1.0, outgoingStartSec: 3.0);
            var tasks = new List<Task>(35);

            for (int i = 0; i < 35; i++)
            {
                long gen = i + 2;
                var prep = engine.PrepareNextAsync(pathB, false, 0, 0, gen, plan);
                tasks.Add(prep);

                if (i % 3 == 0)
                    await prep;

                engine.CancelPreparedNext();
            }

            await Task.WhenAll(tasks).WaitAsync(TimeSpan.FromSeconds(15));
            Assert.Null(failure);
            Assert.True(engine.Playing);
        }
        finally
        {
            File.Delete(pathA);
            File.Delete(pathB);
        }
    }

    [Fact]
    public async Task PauseMidTransitionAbortsOutgoingAndToggleResumesDeckBAtExpectedPosition()
    {
        string pathA = CreateTempWav(440, 4.0);
        string pathB = CreateTempWav(660, 4.0);
        try
        {
            using var client = new BackendClient();
            await using var engine = new AudioEngine(client);
            engine.SetVolume(0);

            var started = new TaskCompletionSource<long>(TaskCreationOptions.RunContinuationsAsynchronously);
            string? failure = null;
            engine.TransitionStarted += g => started.TrySetResult(g);
            engine.Failed += msg => failure = msg;

            await engine.OpenAsync(pathA, false, 0, true, 1);
            var plan = Plan(kind: "crossfade", durationSec: 2.0, outgoingStartSec: 0.4, incomingStartSec: 0.0, bassSwap: true);
            await engine.PrepareNextAsync(pathB, false, 0.0, 0.0, 2, plan);

            long startedGen = await started.Task.WaitAsync(TimeSpan.FromSeconds(10));
            Assert.Equal(2, startedGen);
            await Task.Delay(120);
            Assert.True(engine.IsTransitionActive);

            engine.Pause();
            double pausedPos = engine.Position;

            Assert.False(engine.Playing);
            Assert.False(engine.IsTransitionActive);
            Assert.Equal(PlaybackPresenceState.Paused, engine.CapturePresence().State);
            Assert.Equal(2, engine.CapturePresence().Generation);

            await Task.Delay(250);
            Assert.InRange(engine.Position - pausedPos, -0.02, 0.02);

            engine.Toggle();
            Assert.True(engine.Playing);
            await Task.Delay(300);

            Assert.Null(failure);
            Assert.Equal(2, engine.CapturePresence().Generation);
            Assert.True(engine.Position > pausedPos + 0.1, $"Deck B did not resume from paused position ({pausedPos:F3} -> {engine.Position:F3})");
        }
        finally
        {
            File.Delete(pathA);
            File.Delete(pathB);
        }
    }

    [Fact]
    public async Task PrepareNextAsyncThrowsOnMissingFileInsteadOfSwallowing()
    {
        string pathA = CreateTempWav(440, 3.0);
        string missingPath = Path.Combine(Path.GetTempPath(), $"openfy-missing-{Guid.NewGuid():N}.wav");
        try
        {
            using var client = new BackendClient();
            await using var engine = new AudioEngine(client);
            engine.SetVolume(0);

            string? failure = null;
            engine.Failed += msg => failure = msg;

            await engine.OpenAsync(pathA, false, 0, true, 1);
            var plan = Plan(durationSec: 1.0, outgoingStartSec: 2.0);

            await Assert.ThrowsAnyAsync<Exception>(() => engine.PrepareNextAsync(missingPath, false, 0, 0, 2, plan));
            Assert.Null(failure);
            Assert.True(engine.Playing);
        }
        finally
        {
            File.Delete(pathA);
        }
    }
}
