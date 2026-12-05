using System.Text.Json;
using Openfy.Core;
using Xunit;

public sealed class AudioEffectsTests
{
    private static JsonElement Fixture() => JsonSerializer.Deserialize<JsonElement>(
        File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "audio-effects-contract.json")));

    private static BiquadType TypeOf(string name) => name switch { "lowshelf" => BiquadType.LowShelf, "highshelf" => BiquadType.HighShelf, _ => BiquadType.Peaking };

    public static IEnumerable<object[]> SanitizeNames() => Fixture().GetProperty("sanitize").EnumerateArray().Select(example => new object[] { example.GetProperty("name").GetString()! });
    public static IEnumerable<object[]> NormalizationNames() => Fixture().GetProperty("normalization").EnumerateArray().Select(example => new object[] { example.GetProperty("name").GetString()! });

    [Fact]
    public void PinsBandsQAndLimits()
    {
        var fixture = Fixture();
        Assert.Equal(fixture.GetProperty("bands").EnumerateArray().Select(value => value.GetDouble()), Equalizer.Bands);
        Assert.Equal(fixture.GetProperty("q").GetDouble(), Equalizer.Q);
        Assert.Equal(fixture.GetProperty("maxGainDb").GetDouble(), Equalizer.MaxGainDb);
        Assert.Equal(fixture.GetProperty("maxPreampDb").GetDouble(), Equalizer.MaxPreampDb);
        Assert.Equal(fixture.GetProperty("maxCustomPresets").GetInt32(), Equalizer.MaxCustomPresets);
    }

    [Fact]
    public void PresetsEqualTheFixture()
    {
        var expected = Fixture().GetProperty("presets").EnumerateArray().ToArray();
        Assert.Equal(expected.Length, Equalizer.Presets.Count);
        for (int i = 0; i < expected.Length; i++)
        {
            Assert.Equal(expected[i].GetProperty("id").GetString(), Equalizer.Presets[i].Id);
            Assert.Equal(expected[i].GetProperty("name").GetString(), Equalizer.Presets[i].Name);
            Assert.Equal(expected[i].GetProperty("bands").EnumerateArray().Select(value => value.GetDouble()), Equalizer.Presets[i].Bands);
        }
    }

    [Fact]
    public void PresetNamesMatchTheFixture()
    {
        foreach (var example in Fixture().GetProperty("presetNames").GetProperty("cases").EnumerateArray())
        {
            var customs = example.GetProperty("customs").EnumerateArray()
                .Select(item => new CustomPreset { Id = item.GetProperty("id").GetString()!, Name = item.GetProperty("name").GetString()! });
            string? exceptId = example.TryGetProperty("exceptId", out var except) ? except.GetString() : null;
            string name = example.GetProperty("name").GetString()!;
            Assert.True(example.GetProperty("taken").GetBoolean() == Equalizer.PresetNameTaken(name, customs, null, exceptId), example.ToString());
        }
    }

    [Fact]
    public void ReservedNamesCoverBothLanguages()
    {
        var reserved = Equalizer.ReservedPresetNames();
        foreach (var name in new[] { "Plano", "Flat", "Clásica", "Classical", "Manual" }) Assert.Contains(name, reserved);
        Assert.Equal("clasica", Equalizer.PresetNameKey("Cla\u0301sica"));
    }

    [Fact]
    public void CoefficientsMatchTheFixture()
    {
        var fixture = Fixture();
        double tolerance = fixture.GetProperty("coefficientTolerance").GetDouble();
        foreach (var example in fixture.GetProperty("coefficients").EnumerateArray())
        {
            var actual = Equalizer.Coefficients(TypeOf(example.GetProperty("type").GetString()!), example.GetProperty("frequency").GetDouble(),
                example.GetProperty("gain").GetDouble(), example.GetProperty("q").GetDouble(), example.GetProperty("sampleRate").GetDouble());
            var expected = example.GetProperty("expected");
            string label = example.ToString();
            Assert.True(Math.Abs(actual.B0 - expected.GetProperty("b0").GetDouble()) < tolerance, label);
            Assert.True(Math.Abs(actual.B1 - expected.GetProperty("b1").GetDouble()) < tolerance, label);
            Assert.True(Math.Abs(actual.B2 - expected.GetProperty("b2").GetDouble()) < tolerance, label);
            Assert.True(Math.Abs(actual.A1 - expected.GetProperty("a1").GetDouble()) < tolerance, label);
            Assert.True(Math.Abs(actual.A2 - expected.GetProperty("a2").GetDouble()) < tolerance, label);
        }
    }

    [Fact]
    public void MagnitudesMatchTheFixture()
    {
        var fixture = Fixture();
        double tolerance = fixture.GetProperty("magnitudeToleranceDb").GetDouble();
        foreach (var example in fixture.GetProperty("magnitudes").EnumerateArray())
        {
            double sampleRate = example.GetProperty("sampleRate").GetDouble(), preamp = example.GetProperty("preamp").GetDouble();
            var bands = example.GetProperty("bands").EnumerateArray().Select(value => value.GetDouble()).ToArray();
            foreach (var point in example.GetProperty("points").EnumerateArray())
            {
                double frequency = point.GetProperty("frequency").GetDouble();
                double actual = preamp + bands.Select((gain, index) => Equalizer.MagnitudeDb(Equalizer.BandCoefficients(index, gain, sampleRate), frequency, sampleRate)).Sum();
                Assert.True(Math.Abs(actual - point.GetProperty("expected").GetDouble()) < tolerance, $"{example.GetProperty("name")} at {frequency} Hz: {actual}");
            }
        }
    }

    [Theory]
    [MemberData(nameof(SanitizeNames), DisableDiscoveryEnumeration = true)]
    public void SanitizesLikeEveryOtherClient(string name)
    {
        var example = Fixture().GetProperty("sanitize").EnumerateArray().First(item => item.GetProperty("name").GetString() == name);
        var actual = Equalizer.Sanitize(example.GetProperty("input"));
        AssertSame(example.GetProperty("expected"), actual, name);
        // Settings.json round trip: the tolerant converter reads the raw input the same way and writes the sanitized shape.
        var read = JsonSerializer.Deserialize<DesktopSettings>("{\"audioEffects\":" + example.GetProperty("input").GetRawText() + "}", Contracts.Json)!.AudioEffects;
        AssertSame(example.GetProperty("expected"), read, name + " (converter)");
        var written = JsonSerializer.Deserialize<JsonElement>(JsonSerializer.Serialize(read, Contracts.Json));
        AssertSame(example.GetProperty("expected"), Equalizer.Sanitize(written), name + " (round trip)");
    }

    private static void AssertSame(JsonElement expected, AudioEffectsSettings actual, string label)
    {
        var eq = expected.GetProperty("equalizer");
        Assert.True(eq.GetProperty("enabled").GetBoolean() == actual.Equalizer.Enabled, label + " enabled");
        Assert.True(eq.GetProperty("presetId").GetString() == actual.Equalizer.PresetId, label + " presetId");
        Assert.True(eq.GetProperty("bands").EnumerateArray().Select(value => value.GetDouble()).SequenceEqual(actual.Equalizer.Bands), label + " bands");
        Assert.True(eq.GetProperty("preamp").GetDouble() == actual.Equalizer.Preamp, label + " preamp");
        Assert.True(expected.GetProperty("normalize").GetBoolean() == actual.Normalize, label + " normalize");
        Assert.True(expected.GetProperty("transitionMode").GetString() == actual.TransitionMode, label + " transitionMode");
        Assert.True(expected.GetProperty("crossfadeSeconds").GetDouble() == actual.CrossfadeSeconds, label + " crossfadeSeconds");
        Assert.True(expected.GetProperty("smartDuration").GetBoolean() == actual.SmartDuration, label + " smartDuration");
        var presets = expected.GetProperty("customPresets").EnumerateArray().ToArray();
        Assert.True(presets.Length == actual.CustomPresets.Count, label + " custom preset count");
        for (int i = 0; i < presets.Length; i++)
        {
            Assert.True(presets[i].GetProperty("id").GetString() == actual.CustomPresets[i].Id, label + " custom id");
            Assert.True(presets[i].GetProperty("name").GetString() == actual.CustomPresets[i].Name, label + " custom name");
            Assert.True(presets[i].GetProperty("bands").EnumerateArray().Select(value => value.GetDouble()).SequenceEqual(actual.CustomPresets[i].Bands), label + " custom bands");
            Assert.True(presets[i].GetProperty("preamp").GetDouble() == actual.CustomPresets[i].Preamp, label + " custom preamp");
        }
    }

    [Fact]
    public void WrongTypedStoredValuesNeverBreakTheSettingsFile()
    {
        foreach (var json in new[] { """{"audioEffects":5}""", """{"audioEffects":null}""", """{"audioEffects":"x"}""", """{"audioEffects":{"equalizer":{"enabled":"yes","bands":"no","preamp":{}},"normalize":7,"customPresets":3,"smartDuration":"false"}}""", """{"theme":"classic"}""" })
        {
            var settings = JsonSerializer.Deserialize<DesktopSettings>(json, Contracts.Json)!;
            Assert.False(settings.AudioEffects.Equalizer.Enabled);
            Assert.False(settings.AudioEffects.Normalize);
            Assert.Equal(Equalizer.BandCount, settings.AudioEffects.Equalizer.Bands.Length);
            Assert.True(settings.AudioEffects.SmartDuration);
        }
        var stored = JsonSerializer.Deserialize<DesktopSettings>("""{"audioEffects":{"equalizer":{"enabled":true,"presetId":"rock","bands":[5,4,3,1,-1,-1,1,3,4,5],"preamp":-3},"customPresets":[],"normalize":true}}""", Contracts.Json)!;
        Assert.True(stored.AudioEffects.Equalizer.Enabled);
        Assert.True(stored.AudioEffects.Normalize);
        Assert.Equal("off", stored.AudioEffects.TransitionMode);
        Assert.Equal(6.0, stored.AudioEffects.CrossfadeSeconds);
        Assert.True(stored.AudioEffects.SmartDuration);
        var again = JsonSerializer.Deserialize<DesktopSettings>(JsonSerializer.Serialize(stored, Contracts.Json), Contracts.Json)!;
        Assert.Equal("rock", again.AudioEffects.Equalizer.PresetId);
        Assert.Equal(-3, again.AudioEffects.Equalizer.Preamp);
        Assert.Equal("off", again.AudioEffects.TransitionMode);
        Assert.Equal(6.0, again.AudioEffects.CrossfadeSeconds);
        Assert.True(again.AudioEffects.SmartDuration);
    }

    [Fact]
    public void FlatDetectionAndPresetLookup()
    {
        var settings = Equalizer.Default();
        Assert.True(Equalizer.IsFlat(settings));
        settings.Equalizer.Enabled = true;
        Assert.True(Equalizer.IsFlat(settings));
        settings.Equalizer.Preamp = 1;
        Assert.False(Equalizer.IsFlat(settings));
        settings.Equalizer.Preamp = 0; settings.Equalizer.Bands[3] = -2;
        Assert.False(Equalizer.IsFlat(settings));
        settings.Equalizer.Enabled = false;
        Assert.True(Equalizer.IsFlat(settings));
        Assert.Null(Equalizer.PresetSettings(Equalizer.ManualPresetId));
        Assert.Null(Equalizer.PresetSettings("nope"));
        Assert.Equal(Equalizer.Presets.First(preset => preset.Id == "rock").Bands, Equalizer.PresetSettings("rock")!.Value.Bands);
        var custom = new CustomPreset { Id = "mine", Name = "Mio", Bands = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10], Preamp = 2 };
        Assert.Equal(2, Equalizer.PresetSettings("mine", [custom])!.Value.Preamp);
    }

    [Theory]
    [MemberData(nameof(NormalizationNames), DisableDiscoveryEnumeration = true)]
    public void NormalizesLikeEveryOtherClient(string name)
    {
        var example = Fixture().GetProperty("normalization").EnumerateArray().First(item => item.GetProperty("name").GetString() == name);
        double? Number(JsonElement parent, string property) => parent.ValueKind == JsonValueKind.Object && parent.TryGetProperty(property, out var value) && value.ValueKind == JsonValueKind.Number ? value.GetDouble() : null;
        var input = example.GetProperty("input");
        double? integrated = Number(input, "integrated"), truePeak = Number(input, "truePeak");
        Assert.Equal(example.GetProperty("expected").GetDouble(), Loudness.NormalizationGain(integrated, truePeak));
        if (integrated is { } loudness) Assert.Equal(example.GetProperty("expected").GetDouble(), Loudness.NormalizationGain(new TrackLoudness(loudness, truePeak)));
    }

    [Fact]
    public void PinsLoudnessConstantsAndConversions()
    {
        var fixture = Fixture();
        var loudness = fixture.GetProperty("loudness");
        Assert.Equal(loudness.GetProperty("targetLufs").GetDouble(), Loudness.TargetLufs);
        Assert.Equal(loudness.GetProperty("maxBoostDb").GetDouble(), Loudness.MaxBoostDb);
        Assert.Equal(loudness.GetProperty("peakCeilingDbtp").GetDouble(), Loudness.PeakCeilingDbtp);
        Assert.Equal(loudness.GetProperty("gainRampMs").GetDouble(), Loudness.GainRampMs);
        Assert.Equal(loudness.GetProperty("limiter").GetProperty("thresholdDb").GetDouble(), Loudness.LimiterThresholdDb);
        Assert.Equal(loudness.GetProperty("limiter").GetProperty("attackMs").GetDouble(), Loudness.LimiterAttackMs);
        Assert.Equal(loudness.GetProperty("limiter").GetProperty("releaseMs").GetDouble(), Loudness.LimiterReleaseMs);
        Assert.Equal(loudness.GetProperty("youtubeReferenceLufs").GetDouble(), Loudness.YouTubeReferenceLufs);
        Assert.Equal(loudness.GetProperty("replayGainReferenceLufs").GetDouble(), Loudness.ReplayGainReferenceLufs);
        foreach (var c in fixture.GetProperty("replayGain").EnumerateArray())
        {
            double gain = c.GetProperty("trackGainDb").GetDouble(), peak = c.GetProperty("linearPeak").GetDouble();
            Assert.Equal(c.GetProperty("expectedLufs").GetDouble(), Loudness.ReplayGainToLufs(gain), 9);
            Assert.Equal(c.GetProperty("expectedPeakDb").GetDouble(), Loudness.ReplayGainPeakToDb(peak), 9);
            Assert.Equal(c.GetProperty("expectedGain").GetDouble(), Loudness.NormalizationGain(Loudness.ReplayGainToLufs(gain), Loudness.ReplayGainPeakToDb(peak)));
        }
        foreach (var c in fixture.GetProperty("youtube").EnumerateArray())
        {
            double db = c.GetProperty("loudnessDb").GetDouble();
            Assert.Equal(c.GetProperty("expectedLufs").GetDouble(), Loudness.YouTubeLoudnessToLufs(db), 9);
            Assert.Equal(c.GetProperty("expectedGain").GetDouble(), Loudness.YouTubeNormalizationGain(db));
        }
        Assert.Equal(0, Loudness.YouTubeNormalizationGain(null));
    }
}
