using System.Runtime.InteropServices;
using NAudio.Wave;
using Openfy.Core;

namespace Openfy.Windows.Audio;

/// <summary>
/// Equalizer, loudness normalization and safety limiter between the decoder buffer and the visual
/// analyzer, twin of the Android chain: input, preamp, ten biquads (mixed with the dry signal), normalization
/// gain, lookahead limiter. The lookahead delay line is always in the path, so switching an effect never
/// shifts the audio: with everything off the output is an exact copy of the input delayed by
/// <see cref="LookaheadFrames"/> (5 ms), with no frames added or dropped. Dry and equalized audio are mixed
/// before normalization and the limiter, so there is no time offset between them and the ceiling holds in
/// every state. Runs on the WASAPI render thread: coefficients and gains arrive as an immutable snapshot
/// (Volatile.Write), with no locks and no allocations in <see cref="Read(Span{byte})"/>. Changes ramp over
/// <see cref="Loudness.GainRampMs"/>. A failure in the effects path fades to the plain delayed copy.
/// </summary>
public sealed class EffectsProvider : IWaveProvider
{
    private const int Bands = Equalizer.BandCount;
    /// <summary>Frames between coefficient updates while a ramp is running.</summary>
    private const int CoefficientBlock = 32;
    private readonly IWaveProvider source;
    private readonly int channels, sampleRate, rampLength, lookahead;
    private readonly bool supported;
    private readonly object writer = new();

    // Control side (guarded by writer) and the published snapshot.
    private AudioEffectsSettings settings = Equalizer.Default();
    private double normalizationDb;
    private bool forceLimiter;
    private Config config;

    // Render-thread state.
    private Config? applied;
    private bool started, faulted, drained, filtersRunning, coefficientsSettled = true;
    private readonly Biquad[] current = new Biquad[Bands], from = new Biquad[Bands], to = new Biquad[Bands];
    private double preCurrent = 1, preFrom = 1, preTo = 1, normCurrent = 1, normFrom = 1, normTo = 1;
    private int rampPosition, faultFade;
    private double mix;
    private readonly double[] z1, z2, frame, delay, lastOutput;
    private int delayPosition, processedFrames;
    private readonly Limiter limiter;
    private readonly double ceiling = Loudness.DbToGain(Loudness.LimiterThresholdDb);
    private readonly float ceilingFloat;

    public EffectsProvider(IWaveProvider source)
    {
        this.source = source;
        var format = source.WaveFormat;
        channels = format.Channels; sampleRate = format.SampleRate;
        supported = format.Encoding == WaveFormatEncoding.IeeeFloat && format.BitsPerSample == 32 && channels is >= 1 and <= 8 && sampleRate >= 8000;
        int rate = Math.Max(8000, sampleRate), width = Math.Max(1, channels);
        rampLength = Math.Max(1, JsRound(Loudness.GainRampMs / 1000 * rate));
        lookahead = Math.Max(1, JsRound(Loudness.LimiterAttackMs / 1000 * rate));
        z1 = new double[Bands * width]; z2 = new double[z1.Length]; frame = new double[width]; lastOutput = new double[width];
        delay = new double[lookahead * width];
        limiter = new(lookahead, rate);
        float ceilingRounded = (float)ceiling;
        ceilingFloat = ceilingRounded > ceiling ? MathF.BitDecrement(ceilingRounded) : ceilingRounded;
        config = BuildConfig();
    }

    /// <summary>JavaScript Math.round: floor(x + 0.5), the rule every twin uses for frame counts.</summary>
    internal static int JsRound(double value) => (int)Math.Floor(value + 0.5);

    public WaveFormat WaveFormat => source.WaveFormat;
    /// <summary>Frames the output lags the input (the limiter lookahead, 5 ms); always in the path.</summary>
    public int LookaheadFrames => lookahead;
    /// <summary>True while the settings leave the signal an exact (delayed) copy.</summary>
    public bool Bypassed => Volatile.Read(ref config).Passthrough;

    public void SetEffects(AudioEffectsSettings value)
    {
        lock (writer) { settings = Equalizer.Sanitize(value); Volatile.Write(ref config, BuildConfig()); }
    }

    /// <summary>Per-track normalization gain in dB; takes effect with a short ramp.</summary>
    public void SetNormalizationGain(double db)
    {
        lock (writer)
        {
            normalizationDb = double.IsFinite(db) ? Math.Clamp(db, -60, 12) : 0;
            if (Math.Abs(normalizationDb) < 0.005) normalizationDb = 0;
            Volatile.Write(ref config, BuildConfig());
        }
    }

    /// <summary>Forces the 5 ms lookahead safety limiter active even when EQ is flat and normalization is 0 dB.</summary>
    public void SetForceLimiter(bool active)
    {
        lock (writer)
        {
            if (forceLimiter == active) return;
            forceLimiter = active;
            Volatile.Write(ref config, BuildConfig());
        }
    }

    private Config BuildConfig()
    {
        bool active = !Equalizer.IsFlat(settings);
        Biquad[] coefficients = [];
        if (active)
        {
            coefficients = new Biquad[Bands];
            for (int band = 0; band < Bands; band++) coefficients[band] = Equalizer.BandCoefficients(band, settings.Equalizer.Bands[band], Math.Max(1, sampleRate));
        }
        return new(active, coefficients, active ? Loudness.DbToGain(settings.Equalizer.Preamp) : 1, Loudness.DbToGain(normalizationDb), normalizationDb == 0, forceLimiter);
    }

    public int Read(byte[] buffer, int offset, int count) => Read(buffer.AsSpan(offset, count));

    public int Read(Span<byte> data)
    {
        int count = source.Read(data);
        if (!supported) return count;
        int blockAlign = 4 * channels;
        if (count == 0 && !drained && started)
        {
            // End of stream: release the frames still inside the delay line (silence pushes them out).
            drained = true;
            int tail = Math.Min(lookahead, data.Length / blockAlign);
            if (tail == 0) return 0;
            data[..(tail * blockAlign)].Clear();
            count = tail * blockAlign;
        }
        else if (count > 0) drained = false;
        var target = Volatile.Read(ref config);
        if (!ReferenceEquals(target, applied)) { try { Apply(target); } catch { Fault(); } }
        var samples = MemoryMarshal.Cast<byte, float>(data[..(count / blockAlign * blockAlign)]);
        processedFrames = 0;
        try { if (!faulted) Process(samples, target); }
        catch { Fault(); }
        if (faulted) CopyFrames(samples, processedFrames);
        return count;
    }

    private void Fault()
    {
        if (faulted) return;
        faulted = true; faultFade = rampLength;
    }

    private void Apply(Config target)
    {
        bool first = !started;
        started = true;
        if (first)
        {
            normCurrent = normFrom = normTo = target.Normalization;
            if (target.EqActive)
            {
                Array.Copy(target.Coefficients, current, Bands); preCurrent = preFrom = preTo = target.Preamp;
                filtersRunning = true; mix = 1;
            }
            Array.Copy(current, from, Bands); Array.Copy(current, to, Bands);
            rampPosition = rampLength; coefficientsSettled = true; applied = target;
            return;
        }
        if (target.EqActive && !filtersRunning)
        {
            // Filters start from clean memory; the dry/equalized mix fades them in.
            Array.Clear(z1); Array.Clear(z2);
            Array.Copy(target.Coefficients, current, Bands); preCurrent = target.Preamp;
            filtersRunning = true;
        }
        Array.Copy(current, from, Bands);
        if (target.EqActive) Array.Copy(target.Coefficients, to, Bands); else Array.Copy(current, to, Bands);
        preFrom = preCurrent; preTo = target.EqActive ? target.Preamp : preCurrent;
        normFrom = normCurrent; normTo = target.Normalization;
        rampPosition = 0; coefficientsSettled = false;
        applied = target;
    }

    private void Process(Span<float> samples, Config target)
    {
        int frames = samples.Length / channels;
        double mixTarget = target.EqActive ? 1 : 0, mixStep = 1d / rampLength;
        for (int f = 0; f < frames; f++)
        {
            processedFrames = f;
            if (!coefficientsSettled && f % CoefficientBlock == 0) UpdateCoefficients();
            double pre = preCurrent, norm = normCurrent;
            if (rampPosition < rampLength)
            {
                double t = (double)rampPosition / rampLength;
                pre = preFrom + (preTo - preFrom) * t; norm = normFrom + (normTo - normFrom) * t;
                preCurrent = pre; normCurrent = norm;
                if (++rampPosition >= rampLength) { preCurrent = preTo; normCurrent = normTo; }
            }
            if (mix < mixTarget) mix = Math.Min(mixTarget, mix + mixStep);
            else if (mix > mixTarget) mix = Math.Max(mixTarget, mix - mixStep);
            bool running = filtersRunning, limiterOn = running || norm != 1 || normTo != 1 || target.ForceLimiter;
            int baseIndex = f * channels;
            double peak = 0;
            for (int ch = 0; ch < channels; ch++)
            {
                double dry = samples[baseIndex + ch];
                if (!(Math.Abs(dry) <= 1e6)) dry = 0; // NaN, infinities and absurd values
                double value = dry;
                if (running)
                {
                    double x = dry * pre;
                    for (int band = 0; band < Bands; band++)
                    {
                        var c = current[band]; int s = band * channels + ch;
                        double y = c.B0 * x + z1[s];
                        z1[s] = c.B1 * x - c.A1 * y + z2[s];
                        z2[s] = c.B2 * x - c.A2 * y;
                        x = y;
                    }
                    value = mix >= 1 ? x : dry * (1 - mix) + x * mix;
                }
                if (norm != 1) value *= norm;
                frame[ch] = value;
                if (limiterOn) { double magnitude = Math.Abs(value); if (magnitude > peak) peak = magnitude; }
            }
            double reduction = limiter.Advance(peak > ceiling ? ceiling / peak : 1);
            int slot = delayPosition * channels;
            bool clamp = limiterOn || reduction != 1;
            for (int ch = 0; ch < channels; ch++)
            {
                double output = delay[slot + ch];
                if (reduction != 1) output = Math.Clamp(output * reduction, -ceiling, ceiling);
                float written = (float)output;
                samples[baseIndex + ch] = clamp ? Math.Clamp(written, -ceilingFloat, ceilingFloat) : written;
                lastOutput[ch] = samples[baseIndex + ch];
                delay[slot + ch] = frame[ch];
            }
            delayPosition = delayPosition + 1 == lookahead ? 0 : delayPosition + 1;
            if (filtersRunning && !target.EqActive && mix <= 0) { Array.Clear(z1); Array.Clear(z2); filtersRunning = false; }
        }
        processedFrames = frames;
        for (int i = 0; i < z1.Length; i++) { if (Math.Abs(z1[i]) < 1e-30) z1[i] = 0; if (Math.Abs(z2[i]) < 1e-30) z2[i] = 0; }
    }

    /// <summary>
    /// After a failure: the plain delayed copy, faded in over the ramp from the last processed output so
    /// the signal never steps.
    /// </summary>
    private void CopyFrames(Span<float> samples, int fromFrame)
    {
        int frames = samples.Length / channels;
        for (int f = fromFrame; f < frames; f++)
        {
            double t = faultFade > 0 ? 1 - (double)faultFade / rampLength : 1;
            if (faultFade > 0) faultFade--;
            int slot = delayPosition * channels, baseIndex = f * channels;
            for (int ch = 0; ch < channels; ch++)
            {
                double dry = samples[baseIndex + ch];
                if (!(Math.Abs(dry) <= 1e6)) dry = 0;
                double output = delay[slot + ch];
                if (t < 1) output = lastOutput[ch] * (1 - t) + output * t;
                samples[baseIndex + ch] = (float)output;
                delay[slot + ch] = dry;
            }
            delayPosition = delayPosition + 1 == lookahead ? 0 : delayPosition + 1;
        }
    }

    private void UpdateCoefficients()
    {
        if (rampPosition >= rampLength) { Array.Copy(to, current, Bands); coefficientsSettled = true; return; }
        double t = (double)rampPosition / rampLength;
        for (int band = 0; band < Bands; band++)
        {
            Biquad a = from[band], b = to[band];
            current[band] = new(a.B0 + (b.B0 - a.B0) * t, a.B1 + (b.B1 - a.B1) * t, a.B2 + (b.B2 - a.B2) * t, a.A1 + (b.A1 - a.A1) * t, a.A2 + (b.A2 - a.A2) * t);
        }
    }

    private sealed class Config(bool eqActive, Biquad[] coefficients, double preamp, double normalization, bool unityNormalization, bool forceLimiter)
    {
        public readonly bool EqActive = eqActive;
        public readonly Biquad[] Coefficients = coefficients;
        public readonly double Preamp = preamp, Normalization = normalization;
        public readonly bool ForceLimiter = forceLimiter;
        public bool Passthrough => !EqActive && unityNormalization && !ForceLimiter;
    }

    /// <summary>
    /// Lookahead limiter gain computer, linked across channels. Fed with the gain each frame requires
    /// (ceiling / peak, or 1), it returns the gain for the frame leaving the delay line: a boxcar average
    /// (attack, one lookahead long) of the sliding minimum of the requirement over the lookahead window,
    /// so it never exceeds the requirement of the frame leaving the delay line. An exponential release
    /// (time constant 100 ms) can only lag upward, never above that average. Exactly 1 when idle.
    /// </summary>
    private sealed class Limiter
    {
        private readonly int lookahead;
        private readonly double[] minValue, average;
        private readonly long[] minIndex;
        private readonly double releaseCoefficient;
        private int head, tail, minCount, averagePosition, unityRun;
        private long index;
        private double sum, envelope = 1;

        public Limiter(int lookahead, int sampleRate)
        {
            this.lookahead = lookahead;
            releaseCoefficient = 1 - Math.Exp(-1 / (Loudness.LimiterReleaseMs / 1000 * sampleRate));
            minValue = new double[lookahead + 2]; minIndex = new long[lookahead + 2];
            average = new double[lookahead + 1];
            Array.Fill(average, 1d);
            sum = lookahead + 1;
        }

        public double Advance(double required)
        {
            long n = ++index; int capacity = minValue.Length;
            while (minCount > 0 && minValue[(tail - 1 + capacity) % capacity] >= required) { tail = (tail - 1 + capacity) % capacity; minCount--; }
            minValue[tail] = required; minIndex[tail] = n; tail = (tail + 1) % capacity; minCount++;
            while (minIndex[head] < n - lookahead) { head = (head + 1) % capacity; minCount--; }
            double window = minValue[head];
            if (window >= 1) { if (unityRun < lookahead + 1) unityRun++; } else unityRun = 0;
            if (unityRun >= lookahead + 1) sum = lookahead + 1; // resynchronize: every stored value is exactly 1
            else sum += window - average[averagePosition];
            average[averagePosition] = window; averagePosition = (averagePosition + 1) % average.Length;
            double smoothed = unityRun >= lookahead + 1 ? 1 : Math.Min(1, sum / (lookahead + 1));
            envelope = smoothed < envelope ? smoothed : envelope + (smoothed - envelope) * releaseCoefficient;
            if (smoothed == 1 && envelope > 1 - 1e-9) envelope = 1;
            return envelope;
        }
    }
}
