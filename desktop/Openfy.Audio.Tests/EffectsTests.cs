using System.Runtime.InteropServices;
using NAudio.Wave;
using Openfy.Core;
using Openfy.Windows.Audio;
using Xunit;

namespace Openfy.Audio.Tests;

// EffectsProvider runs on in-memory samples: no audio device, no FFmpeg and no backend are needed.
public class EffectsTests
{
    private const int Rate = 48000;
    private static readonly double Ceiling = Math.Pow(10, -1d / 20);

    private sealed class SamplesProvider(float[] samples, int channels, int rate) : IWaveProvider
    {
        private int position;
        public WaveFormat WaveFormat { get; } = WaveFormat.CreateIeeeFloatWaveFormat(rate, channels);
        public int Read(byte[] buffer, int offset, int count) => Read(buffer.AsSpan(offset, count));
        public int Read(Span<byte> data)
        {
            var target = MemoryMarshal.Cast<byte, float>(data);
            int count = Math.Min(target.Length, samples.Length - position);
            samples.AsSpan(position, count).CopyTo(target);
            target[count..].Clear();
            position += count;
            return data.Length;
        }
    }

    private static float[] Sine(double frequency, double amplitude, double seconds, int channels = 2, int rate = Rate)
    {
        var data = new float[(int)(seconds * rate) * channels];
        for (int frame = 0; frame < data.Length / channels; frame++)
            for (int ch = 0; ch < channels; ch++) data[frame * channels + ch] = (float)(amplitude * Math.Sin(2 * Math.PI * frequency * frame / rate));
        return data;
    }

    /// <summary>Pushes the signal through the provider in odd-sized blocks; <paramref name="between"/> runs before each block.</summary>
    private static float[] Run(float[] input, EffectsProvider effects, int channels = 2, int blockFrames = 997, Action<int>? between = null)
    {
        var output = new float[input.Length];
        for (int frames = input.Length / channels, done = 0; done < frames; done += blockFrames)
        {
            between?.Invoke(done);
            int count = Math.Min(blockFrames, frames - done);
            int bytes = effects.Read(MemoryMarshal.AsBytes(output.AsSpan(done * channels, count * channels)));
            Assert.Equal(count * channels * 4, bytes);
        }
        return output;
    }

    private static EffectsProvider Create(float[] input, int channels = 2, int rate = Rate)
    {
        // Run() reads straight into the output array, so the source feeds the same samples.
        var provider = new EffectsProvider(new SamplesProvider(input, channels, rate));
        return provider;
    }

    private static double RmsDb(float[] samples, int fromFrame, int toFrame, int channels = 2)
    {
        double sum = 0; long count = 0;
        for (int i = fromFrame * channels; i < toFrame * channels; i++) { sum += (double)samples[i] * samples[i]; count++; }
        return 10 * Math.Log10(sum / count);
    }

    private static AudioEffectsSettings Equalized(Action<EqualizerSettings> configure, bool normalize = false)
    {
        var settings = Equalizer.Default();
        settings.Equalizer.Enabled = true; settings.Normalize = normalize;
        configure(settings.Equalizer);
        return settings;
    }

    [Fact]
    public void BoostingTheCenterBandRaisesALevelOfThatFrequencyBySixDecibels()
    {
        var input = Sine(1000, 0.1, 3);
        var effects = Create(input);
        effects.SetEffects(Equalized(eq => eq.Bands[5] = 6));
        var output = Run(input, effects);
        double gain = RmsDb(output, Rate, 3 * Rate) - RmsDb(input, Rate, 3 * Rate);
        Assert.InRange(gain, 5.7, 6.3);
    }

    [Fact]
    public void CutsAndPreampAreMeasuredToo()
    {
        var input = Sine(250, 0.2, 3);
        var effects = Create(input);
        effects.SetEffects(Equalized(eq => { eq.Bands[3] = -6; eq.Preamp = -3; }));
        var output = Run(input, effects);
        Assert.InRange(RmsDb(output, Rate, 3 * Rate) - RmsDb(input, Rate, 3 * Rate), -9.3, -8.7);
    }

    [Fact]
    public void WorksWithMonoAndOtherSampleRates()
    {
        var input = Sine(1000, 0.1, 3, channels: 1, rate: 44100);
        var effects = Create(input, 1, 44100);
        effects.SetEffects(Equalized(eq => eq.Bands[5] = 6));
        var output = Run(input, effects, channels: 1);
        Assert.InRange(RmsDb(output, 44100, 3 * 44100, 1) - RmsDb(input, 44100, 3 * 44100, 1), 5.7, 6.3);
    }

    [Theory]
    [InlineData("sine")]
    [InlineData("square")]
    public void TheLimiterKeepsEveryOutputSampleBelowMinusOneDecibelFullScale(string shape)
    {
        var input = Sine(220, 1.0, 3);
        if (shape == "square") for (int i = 0; i < input.Length; i++) input[i] = input[i] >= 0 ? 1f : -1f;
        var effects = Create(input);
        effects.SetEffects(Equalized(eq => eq.Preamp = 12));
        var output = Run(input, effects);
        float peak = output.Max(Math.Abs);
        Assert.True(peak <= Ceiling, $"peak {peak} exceeds {Ceiling}");
        Assert.True(peak > 0.85, "the limiter must not mute the signal");
        // With the equalizer off, normalization alone is limited too.
        var boosted = Create(input);
        boosted.SetNormalizationGain(6);
        Assert.True(Run(input, boosted).Max(Math.Abs) <= Ceiling);
    }

    [Fact]
    public void TheLimiterIsTransparentBelowTheCeilingAndRecoversAfterAPeak()
    {
        var input = Sine(1000, 0.3, 4);
        for (int i = (int)(1.0 * Rate) * 2; i < (int)(1.0 * Rate) * 2 + 480 * 2; i++) input[i] *= 3.2f; // one loud burst
        var effects = Create(input);
        effects.SetEffects(Equalized(eq => eq.Preamp = 1));
        var output = Run(input, effects);
        Assert.True(output.Max(Math.Abs) <= Ceiling);
        // Preamp +1 dB of a 0.3 sine, long after the burst and its 100 ms release: back to unity gain.
        double tail = RmsDb(output, (int)(3.5 * Rate), 4 * Rate) - RmsDb(input, (int)(3.5 * Rate), 4 * Rate);
        Assert.InRange(tail, 0.9, 1.1);
    }

    [Fact]
    public void PassthroughIsBitExact()
    {
        var random = new Random(7);
        var input = new float[Rate * 2 * 2];
        for (int i = 0; i < input.Length; i++) input[i] = (float)((random.NextDouble() - .5) * 8); // far beyond 0 dBFS on purpose
        foreach (var configure in new Action<EffectsProvider>[]
        {
            effects => { },
            effects => effects.SetEffects(Equalized(eq => { })),                       // enabled, but flat
            effects => { var off = Equalized(eq => eq.Bands[4] = 5); off.Equalizer.Enabled = false; effects.SetEffects(off); },
            effects => effects.SetNormalizationGain(0),
        })
        {
            var effects = Create(input);
            configure(effects);
            Assert.True(effects.Bypassed);
            // An exact copy delayed by the 5 ms lookahead: no frames added or dropped, only a shift.
            var output = Run(input, effects);
            int shift = effects.LookaheadFrames * 2;
            Assert.Equal(240, effects.LookaheadFrames);
            Assert.True(output.AsSpan(0, shift).ToArray().All(sample => sample == 0));
            Assert.True(input.AsSpan(0, input.Length - shift).SequenceEqual(output.AsSpan(shift)));
        }
    }

    [Fact]
    public void NormalizationAppliesFromTheFirstSamplesAndKeepsItsLevel()
    {
        var input = Sine(1000, 0.5, 3);
        var effects = Create(input);
        effects.SetNormalizationGain(-6);
        var output = Run(input, effects);
        // Skip the 5 ms lookahead of silence; the gain must already be -6 dB, with no ramp from 0 dB.
        Assert.InRange(RmsDb(output, 480, 960) - RmsDb(input, 480, 960), -6.2, -5.8);
        Assert.InRange(RmsDb(output, Rate, 3 * Rate) - RmsDb(input, Rate, 3 * Rate), -6.02, -5.98);
    }

    [Fact]
    public void ChangingTheGainMidTrackRampsInsteadOfJumping()
    {
        var input = Sine(1000, 0.5, 3);
        var effects = Create(input);
        var output = Run(input, effects, between: done => { if (done >= Rate && done < Rate + 997) effects.SetNormalizationGain(-6); });
        double step = 0;
        for (int i = 2; i < output.Length; i++) step = Math.Max(step, Math.Abs(output[i] - output[i - 2]));
        Assert.True(step < 0.2, $"largest sample step {step}"); // a 0.5 sine at 1 kHz moves at most 0.065 per frame
        Assert.InRange(RmsDb(output, 2 * Rate, 3 * Rate) - RmsDb(input, 2 * Rate, 3 * Rate), -6.05, -5.95);
    }

    [Fact]
    public void SwitchingTheEqualizerOnAndOffDoesNotClickAndReturnsToBitExactPassthrough()
    {
        var input = Sine(150, 0.4, 4);
        var effects = Create(input);
        var on = Equalized(eq => { eq.Bands[0] = 8; eq.Bands[2] = 5; });
        var output = Run(input, effects, between: done =>
        {
            if (done >= Rate && done < Rate + 997) effects.SetEffects(on);
            if (done >= 2 * Rate && done < 2 * Rate + 997) effects.SetEffects(Equalizer.Default());
        });
        double step = 0;
        for (int i = 2; i < output.Length; i++) step = Math.Max(step, Math.Abs(output[i] - output[i - 2]));
        Assert.True(step < 0.1, $"largest sample step {step}"); // a 0.4 sine at 150 Hz moves at most 0.02 per frame
        int tail = 3 * Rate * 2;
        int shift = effects.LookaheadFrames * 2;
        Assert.True(input.AsSpan(tail - shift, input.Length - tail).SequenceEqual(output.AsSpan(tail)), "after the crossfade the signal must be a bit-exact (delayed) copy again");
        int middle = (int)(1.5 * Rate) * 2;
        Assert.False(output.AsSpan(middle, 4800).SequenceEqual(input.AsSpan(middle, 4800)), "the equalizer was audible in between");
    }

    [Fact]
    public void NonFiniteInputNeverPoisonsTheFilters()
    {
        var input = Sine(1000, 0.1, 2);
        input[Rate] = float.NaN; input[Rate + 1] = float.PositiveInfinity;
        var effects = Create(input);
        effects.SetEffects(Equalized(eq => eq.Bands[5] = 6));
        var output = Run(input, effects);
        Assert.All(output, sample => Assert.True(float.IsFinite(sample)));
        Assert.InRange(RmsDb(output, (int)(1.5 * Rate), 2 * Rate) - RmsDb(Sine(1000, 0.1, 2), (int)(1.5 * Rate), 2 * Rate), 5.7, 6.3);
    }

    [Fact]
    public void TheLevelOfALowSineNeverDipsAcrossTheCrossfade()
    {
        var input = Sine(100, 0.3, 4);
        var effects = Create(input);
        var on = Equalized(eq => { eq.Bands[1] = 6; eq.Bands[2] = 3; });
        var output = Run(input, effects, between: done =>
        {
            if (done >= Rate && done < Rate + 997) effects.SetEffects(on);
            if (done >= 2 * Rate + 4000 && done < 2 * Rate + 4997) effects.SetEffects(Equalizer.Default());
        });
        // 10 ms windows are exactly one period of 100 Hz.
        int window = Rate / 100;
        double dry = RmsDb(input, Rate / 2, Rate / 2 + window), wet = RmsDb(output, (int)(1.8 * Rate), (int)(1.8 * Rate) + window);
        Assert.True(wet > dry + 3, $"the equalizer should lift 100 Hz ({dry:F2} to {wet:F2} dB)");
        double floor = Math.Min(dry, wet) - 1;
        for (int start = Rate / 2; start + window <= 3 * Rate; start += window / 2)
        {
            double level = RmsDb(output, start, start + window);
            Assert.True(level >= floor, $"level {level:F2} dB at {start / (double)Rate:F3} s dips below {floor:F2} dB");
        }
    }

    [Fact]
    public void LookaheadUsesJavaScriptRounding()
    {
        Assert.Equal(240, Create(Sine(1000, 0.1, 0.1)).LookaheadFrames);                  // 48000 Hz: 240.0
        Assert.Equal(221, Create(Sine(1000, 0.1, 0.1, rate: 44100), 2, 44100).LookaheadFrames); // 44100 Hz: 220.5 rounds up
    }
}
