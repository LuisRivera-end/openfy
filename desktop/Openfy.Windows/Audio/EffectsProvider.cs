using System.Runtime.InteropServices;
using NAudio.Wave;
using Openfy.Core;

namespace Openfy.Windows.Audio;

/// <summary>
/// Equalizer, loudness normalization and safety limiter between the decoder buffer and the visual
/// analyzer: preamp, ten biquads, normalization gain, lookahead limiter. Runs on the WASAPI render
/// thread: coefficients and gains arrive as an immutable snapshot (Volatile.Write), there are no
/// locks and no allocations in <see cref="Read(Span{byte})"/>. When the equalizer is flat or off and
/// the normalization gain is 0 dB the samples are returned untouched (bit-exact, no limiter, no delay).
/// Changes ramp over <see cref="Loudness.GainRampMs"/>; switching between passthrough and processing
/// crossfades over the same time. A failure in the effects path falls back to passthrough.
/// </summary>
public sealed class EffectsProvider : IWaveProvider
{
    private const int Bands = Equalizer.BandCount;
    /// <summary>Frames between coefficient updates while a ramp is running.</summary>
    private const int CoefficientBlock = 32;
    private readonly IWaveProvider source;
    private readonly int channels, sampleRate, rampLength;
    private readonly bool supported;
    private readonly object writer = new();
    private readonly Biquad[] flat = new Biquad[Bands];

    // Control side (guarded by writer) and the published snapshot.
    private AudioEffectsSettings settings = Equalizer.Default();
    private double normalizationDb;
    private Config config;

    // Render-thread state.
    private Config? applied;
    private bool started, faulted, filtersRunning, coefficientsSettled = true;
    private readonly Biquad[] current = new Biquad[Bands], from = new Biquad[Bands], to = new Biquad[Bands];
    private double preCurrent = 1, preFrom = 1, preTo = 1, normCurrent = 1, normFrom = 1, normTo = 1;
    private int rampPosition, settledFrames;
    private double mix;
    private readonly double[] z1, z2, frame;
    private readonly Limiter limiter;

    public EffectsProvider(IWaveProvider source)
    {
        this.source = source;
        var format = source.WaveFormat;
        channels = format.Channels; sampleRate = format.SampleRate;
        supported = format.Encoding == WaveFormatEncoding.IeeeFloat && format.BitsPerSample == 32 && channels is >= 1 and <= 8 && sampleRate >= 8000;
        rampLength = Math.Max(1, (int)(Loudness.GainRampMs / 1000 * Math.Max(1, sampleRate)));
        z1 = new double[Bands * Math.Max(1, channels)]; z2 = new double[z1.Length]; frame = new double[Math.Max(1, channels)];
        limiter = new(Math.Max(1, channels), Math.Max(8000, sampleRate));
        config = BuildConfig();
        for (int band = 0; band < Bands; band++) flat[band] = config.Coefficients[band];
        Array.Copy(flat, current, Bands); Array.Copy(flat, from, Bands); Array.Copy(flat, to, Bands);
    }

    public WaveFormat WaveFormat => source.WaveFormat;
    /// <summary>True while the samples pass through untouched.</summary>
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

    private Config BuildConfig()
    {
        bool active = !Equalizer.IsFlat(settings);
        var coefficients = new Biquad[Bands];
        for (int band = 0; band < Bands; band++)
            coefficients[band] = Equalizer.BandCoefficients(band, active ? settings.Equalizer.Bands[band] : 0, Math.Max(1, sampleRate));
        return new(active, coefficients, active ? Loudness.DbToGain(settings.Equalizer.Preamp) : 1, Loudness.DbToGain(normalizationDb), normalizationDb == 0);
    }

    public int Read(byte[] buffer, int offset, int count) => Read(buffer.AsSpan(offset, count));

    public int Read(Span<byte> data)
    {
        int count = source.Read(data);
        if (!supported || faulted) return count;
        var target = Volatile.Read(ref config);
        if (!ReferenceEquals(target, applied)) Apply(target);
        if (target.Passthrough && mix <= 0) return count;
        try { Process(MemoryMarshal.Cast<byte, float>(data[..(count / (4 * channels) * 4 * channels)]), target); }
        catch { faulted = true; }
        return count;
    }

    private void Apply(Config target)
    {
        if (!started)
        {
            started = true;
            Array.Copy(target.Coefficients, current, Bands); Array.Copy(target.Coefficients, from, Bands); Array.Copy(target.Coefficients, to, Bands);
            preCurrent = preFrom = preTo = target.Preamp; normCurrent = normFrom = normTo = target.Normalization;
            rampPosition = rampLength; coefficientsSettled = true;
            mix = target.Passthrough ? 0 : 1;
        }
        else
        {
            Array.Copy(current, from, Bands); Array.Copy(target.Coefficients, to, Bands);
            preFrom = preCurrent; preTo = target.Preamp; normFrom = normCurrent; normTo = target.Normalization;
            rampPosition = 0; coefficientsSettled = false;
        }
        filtersRunning |= target.EqActive;
        settledFrames = 0;
        applied = target;
    }

    private void Process(Span<float> samples, Config target)
    {
        int frames = samples.Length / channels;
        double mixTarget = target.Passthrough ? 0 : 1, mixStep = 1d / rampLength, ceiling = limiter.Ceiling;
        float ceilingFloat = (float)ceiling;
        if (ceilingFloat > ceiling) ceilingFloat = MathF.BitDecrement(ceilingFloat);
        for (int f = 0; f < frames; f++)
        {
            if (mixTarget == 0 && mix <= 0) break; // the rest of the block is already the untouched dry signal
            if (!coefficientsSettled && f % CoefficientBlock == 0) UpdateCoefficients();
            double pre = preCurrent, norm = normCurrent;
            if (rampPosition < rampLength)
            {
                double t = (double)rampPosition / rampLength;
                pre = preFrom + (preTo - preFrom) * t; norm = normFrom + (normTo - normFrom) * t;
                preCurrent = pre; normCurrent = norm;
                if (++rampPosition >= rampLength) { preCurrent = preTo; normCurrent = normTo; }
            }
            else if (!target.EqActive && filtersRunning && ++settledFrames >= sampleRate / 4) { ClearFilters(); filtersRunning = false; }
            int baseIndex = f * channels;
            for (int ch = 0; ch < channels; ch++)
            {
                double dry = samples[baseIndex + ch];
                if (!(Math.Abs(dry) <= 1e6)) dry = 0;
                double x = dry * pre;
                if (filtersRunning)
                {
                    for (int band = 0; band < Bands; band++)
                    {
                        var c = current[band]; int s = band * channels + ch;
                        double y = c.B0 * x + z1[s];
                        z1[s] = c.B1 * x - c.A1 * y + z2[s];
                        z2[s] = c.B2 * x - c.A2 * y;
                        x = y;
                    }
                }
                frame[ch] = x * norm;
            }
            limiter.Process(frame);
            if (mix < mixTarget) mix = Math.Min(mixTarget, mix + mixStep);
            else if (mix > mixTarget) mix = Math.Max(mixTarget, mix - mixStep);
            for (int ch = 0; ch < channels; ch++)
            {
                double wet = Math.Clamp(frame[ch], -ceiling, ceiling);
                // Hard safety net in the output's own precision: the rounded float never exceeds the ceiling.
                samples[baseIndex + ch] = mix >= 1 ? Math.Clamp((float)wet, -ceilingFloat, ceilingFloat) : (float)(samples[baseIndex + ch] * (1 - mix) + wet * mix);
            }
        }
        if (mixTarget == 0 && mix <= 0) ResetWet();
        for (int i = 0; i < z1.Length; i++) { if (Math.Abs(z1[i]) < 1e-30) z1[i] = 0; if (Math.Abs(z2[i]) < 1e-30) z2[i] = 0; }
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

    private void ClearFilters() { Array.Clear(z1); Array.Clear(z2); }

    /// <summary>Back to a clean, unity processing state once the crossfade to passthrough finished.</summary>
    private void ResetWet()
    {
        ClearFilters(); limiter.Reset();
        Array.Copy(flat, current, Bands); Array.Copy(flat, from, Bands); Array.Copy(flat, to, Bands);
        preCurrent = preFrom = preTo = 1; normCurrent = normFrom = normTo = 1;
        rampPosition = rampLength; coefficientsSettled = true; filtersRunning = false; mix = 0;
    }

    private sealed class Config(bool eqActive, Biquad[] coefficients, double preamp, double normalization, bool unityNormalization)
    {
        public readonly bool EqActive = eqActive;
        public readonly Biquad[] Coefficients = coefficients;
        public readonly double Preamp = preamp, Normalization = normalization;
        public bool Passthrough => !EqActive && unityNormalization;
    }

    /// <summary>
    /// Lookahead peak limiter, linked across channels. A frame's required gain is ceiling / peak. The
    /// gain applied to the delayed frame is a boxcar average (attack, one lookahead long) of the sliding
    /// minimum of the required gain over the lookahead window, so it never exceeds the requirement of
    /// the frame leaving the delay line; an exponential release (time constant 100 ms) can only lag
    /// upward, never above that average.
    /// </summary>
    private sealed class Limiter
    {
        public readonly double Ceiling = Loudness.DbToGain(Loudness.LimiterThresholdDb);
        private readonly int channels, lookahead;
        private readonly double[] delay, minValue, average;
        private readonly long[] minIndex;
        private readonly double releaseCoefficient;
        private int delayPosition, head, tail, minCount, averagePosition, unityRun;
        private long index;
        private double sum, envelope = 1;

        public Limiter(int channels, int sampleRate)
        {
            this.channels = channels;
            lookahead = Math.Max(1, (int)Math.Round(Loudness.LimiterAttackMs / 1000 * sampleRate));
            releaseCoefficient = 1 - Math.Exp(-1 / (Loudness.LimiterReleaseMs / 1000 * sampleRate));
            delay = new double[lookahead * channels];
            minValue = new double[lookahead + 2]; minIndex = new long[lookahead + 2];
            average = new double[lookahead + 1];
            Reset();
        }

        public void Reset()
        {
            Array.Clear(delay); Array.Fill(average, 1d);
            sum = lookahead + 1; averagePosition = 0; unityRun = 0; envelope = 1;
            head = tail = minCount = 0; delayPosition = 0; index = 0;
        }

        /// <summary>Replaces the frame with the frame that entered <c>lookahead</c> frames ago, limited.</summary>
        public void Process(double[] frame)
        {
            double peak = 0;
            for (int ch = 0; ch < channels; ch++) peak = Math.Max(peak, Math.Abs(frame[ch]));
            double required = peak > Ceiling ? Ceiling / peak : 1;
            long n = ++index; int capacity = minValue.Length;
            while (minCount > 0 && minValue[(tail - 1 + capacity) % capacity] >= required) { tail = (tail - 1 + capacity) % capacity; minCount--; }
            minValue[tail] = required; minIndex[tail] = n; tail = (tail + 1) % capacity; minCount++;
            while (minIndex[head] < n - lookahead) { head = (head + 1) % capacity; minCount--; }
            double window = minValue[head];
            if (window >= 1) { if (unityRun < lookahead + 1) unityRun++; } else unityRun = 0;
            if (unityRun >= lookahead + 1) sum = lookahead + 1; // resynchronize: every stored value is exactly 1
            else sum += window - average[averagePosition];
            average[averagePosition] = window; averagePosition = (averagePosition + 1) % average.Length;
            double smoothed = Math.Min(1, sum / (lookahead + 1));
            envelope = smoothed < envelope ? smoothed : envelope + (smoothed - envelope) * releaseCoefficient;
            int offset = delayPosition * channels;
            for (int ch = 0; ch < channels; ch++)
            {
                double old = delay[offset + ch];
                delay[offset + ch] = frame[ch];
                frame[ch] = old * envelope;
            }
            delayPosition = (delayPosition + 1) % lookahead;
        }
    }
}
