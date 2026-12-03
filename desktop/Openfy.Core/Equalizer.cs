using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace Openfy.Core;

public enum BiquadType { LowShelf, Peaking, HighShelf }

/// <summary>Normalized biquad coefficients (a0 divided out).</summary>
public readonly record struct Biquad(double B0, double B1, double B2, double A1, double A2)
{
    public static readonly Biquad Identity = new(1, 0, 0, 0, 0);
}

public sealed record EqPreset(string Id, string Name, IReadOnlyList<double> Bands);

public sealed class CustomPreset
{
    public string Id { get; set; } = "";
    public string Name { get; set; } = "";
    public double[] Bands { get; set; } = new double[Equalizer.BandCount];
    public double Preamp { get; set; }
    public CustomPreset Clone() => new() { Id = Id, Name = Name, Bands = (double[])Bands.Clone(), Preamp = Preamp };
}

public sealed class EqualizerSettings
{
    public bool Enabled { get; set; }
    public string PresetId { get; set; } = Equalizer.FlatPresetId;
    public double[] Bands { get; set; } = new double[Equalizer.BandCount];
    public double Preamp { get; set; }
}

/// <summary>
/// Stored per device in settings.json. Reading is tolerant: any malformed value becomes a valid
/// object, because a wrong-typed value would otherwise make the whole settings file unreadable.
/// </summary>
[JsonConverter(typeof(AudioEffectsSettingsConverter))]
public sealed class AudioEffectsSettings
{
    public EqualizerSettings Equalizer { get; set; } = new();
    public List<CustomPreset> CustomPresets { get; set; } = [];
    public bool Normalize { get; set; }
    public string TransitionMode { get; set; } = MixAnalysis.DefaultTransitionMode;
    public double CrossfadeSeconds { get; set; } = MixAnalysis.DefaultCrossfadeSeconds;
    public bool SmartDuration { get; set; } = MixAnalysis.DefaultSmartDuration;
    public AudioEffectsSettings Clone() => new()
    {
        Equalizer = new() { Enabled = Equalizer.Enabled, PresetId = Equalizer.PresetId, Bands = (double[])Equalizer.Bands.Clone(), Preamp = Equalizer.Preamp },
        CustomPresets = CustomPresets.Select(preset => preset.Clone()).ToList(),
        Normalize = Normalize,
        TransitionMode = TransitionMode,
        CrossfadeSeconds = CrossfadeSeconds,
        SmartDuration = SmartDuration
    };
}

internal sealed class AudioEffectsSettingsConverter : JsonConverter<AudioEffectsSettings>
{
    public override AudioEffectsSettings Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        try
        {
            using var document = JsonDocument.ParseValue(ref reader);
            return Equalizer.Sanitize(document.RootElement);
        }
        catch (JsonException) { return Equalizer.Default(); }
    }

    public override void Write(Utf8JsonWriter writer, AudioEffectsSettings value, JsonSerializerOptions options)
    {
        var settings = Equalizer.Sanitize(value);
        writer.WriteStartObject();
        writer.WriteStartObject("equalizer");
        writer.WriteBoolean("enabled", settings.Equalizer.Enabled);
        writer.WriteString("presetId", settings.Equalizer.PresetId);
        WriteBands(writer, "bands", settings.Equalizer.Bands);
        writer.WriteNumber("preamp", settings.Equalizer.Preamp);
        writer.WriteEndObject();
        writer.WriteStartArray("customPresets");
        foreach (var preset in settings.CustomPresets)
        {
            writer.WriteStartObject();
            writer.WriteString("id", preset.Id);
            writer.WriteString("name", preset.Name);
            WriteBands(writer, "bands", preset.Bands);
            writer.WriteNumber("preamp", preset.Preamp);
            writer.WriteEndObject();
        }
        writer.WriteEndArray();
        writer.WriteBoolean("normalize", settings.Normalize);
        writer.WriteString("transitionMode", settings.TransitionMode);
        writer.WriteNumber("crossfadeSeconds", settings.CrossfadeSeconds);
        writer.WriteBoolean("smartDuration", settings.SmartDuration);
        writer.WriteEndObject();
    }

    private static void WriteBands(Utf8JsonWriter writer, string name, double[] bands)
    {
        writer.WriteStartArray(name);
        foreach (var band in bands) writer.WriteNumberValue(band);
        writer.WriteEndArray();
    }
}

/// <summary>
/// Equalizer rules shared with the PWA (shared/utils/equalizer.ts) and Android. The coefficients follow
/// the RBJ Audio EQ Cookbook exactly as the Web Audio specification defines BiquadFilterNode, in double
/// precision. Values are pinned by tests/fixtures/audio-effects-contract.json; change every twin and
/// the fixture together.
/// </summary>
public static partial class Equalizer
{
    public static readonly IReadOnlyList<double> Bands = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];
    public const int BandCount = 10;
    /// <summary>Quality factor of the eight peaking bands (band 0 is a low shelf, band 9 a high shelf).</summary>
    public const double Q = 1.41;
    public const double MaxGainDb = 12;
    public const double MaxPreampDb = 12;
    public const int MaxCustomPresets = 12;
    public const int MaxPresetName = 40;
    /// <summary>Reserved preset id: bands edited by hand and not saved as a preset.</summary>
    public const string ManualPresetId = "manual";
    public const string FlatPresetId = "flat";

    public static BiquadType BandType(int index) => index == 0 ? BiquadType.LowShelf : index == BandCount - 1 ? BiquadType.HighShelf : BiquadType.Peaking;

    private static double Clamp(double value, double low, double high) => Math.Min(high, Math.Max(low, value));

    /// <summary>Normalized biquad coefficients. Shelves use slope S = 1 (alpha = sin(w0) / 2 * sqrt(2)).</summary>
    public static Biquad Coefficients(BiquadType type, double frequency, double gainDb, double q, double sampleRate)
    {
        double nyquist = sampleRate / 2;
        double f = Clamp(double.IsFinite(frequency) ? frequency : 1000, 1e-3, nyquist * 0.999);
        double gain = double.IsFinite(gainDb) ? gainDb : 0;
        double A = Math.Pow(10, gain / 40);
        double w0 = 2 * Math.PI * f / sampleRate;
        double cos = Math.Cos(w0), sin = Math.Sin(w0);
        double b0, b1, b2, a0, a1, a2;
        if (type == BiquadType.Peaking)
        {
            double alpha = sin / (2 * (q > 0 ? q : Q));
            b0 = 1 + alpha * A; b1 = -2 * cos; b2 = 1 - alpha * A;
            a0 = 1 + alpha / A; a1 = -2 * cos; a2 = 1 - alpha / A;
        }
        else
        {
            double alpha = sin / 2 * Math.Sqrt(2), k = 2 * Math.Sqrt(A) * alpha;
            if (type == BiquadType.LowShelf)
            {
                b0 = A * ((A + 1) - (A - 1) * cos + k); b1 = 2 * A * ((A - 1) - (A + 1) * cos); b2 = A * ((A + 1) - (A - 1) * cos - k);
                a0 = (A + 1) + (A - 1) * cos + k; a1 = -2 * ((A - 1) + (A + 1) * cos); a2 = (A + 1) + (A - 1) * cos - k;
            }
            else
            {
                b0 = A * ((A + 1) + (A - 1) * cos + k); b1 = -2 * A * ((A - 1) + (A + 1) * cos); b2 = A * ((A + 1) + (A - 1) * cos - k);
                a0 = (A + 1) - (A - 1) * cos + k; a1 = 2 * ((A - 1) - (A + 1) * cos); a2 = (A + 1) - (A - 1) * cos - k;
            }
        }
        return new(b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0);
    }

    /// <summary>Coefficients of band <paramref name="index"/> for a given gain.</summary>
    public static Biquad BandCoefficients(int index, double gainDb, double sampleRate)
        => Coefficients(BandType(index), Bands[index], gainDb, Q, sampleRate);

    /// <summary>Magnitude response in dB of one biquad at <paramref name="frequency"/>.</summary>
    public static double MagnitudeDb(Biquad c, double frequency, double sampleRate)
    {
        double w = 2 * Math.PI * frequency / sampleRate;
        double Re(double x0, double x1, double x2) => x0 + x1 * Math.Cos(w) + x2 * Math.Cos(2 * w);
        double Im(double x1, double x2) => -(x1 * Math.Sin(w) + x2 * Math.Sin(2 * w));
        double nr = Re(c.B0, c.B1, c.B2), ni = Im(c.B1, c.B2);
        double dr = Re(1, c.A1, c.A2), di = Im(c.A1, c.A2);
        return 10 * Math.Log10((nr * nr + ni * ni) / (dr * dr + di * di));
    }

    /// <summary>Built-in presets (names in Spanish). The preamp of every preset is 0.</summary>
    public static readonly IReadOnlyList<EqPreset> Presets =
    [
        new("flat", "Plano", [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        new("acoustic", "Acústico", [4, 4, 3, 1, 2, 2, 3, 3, 3, 2]),
        new("bass-booster", "Aumentar graves", [6, 5, 4, 2, 1, 0, 0, 0, 0, 0]),
        new("bass-reducer", "Reducir graves", [-6, -5, -4, -2, -1, 0, 0, 0, 0, 0]),
        new("classical", "Clásica", [2, 1, 0, 0, 0, 0, -1, -2, -2, -3]),
        new("dance", "Dance", [6, 5, 3, 0, 0, -2, -1, 2, 3, 3]),
        new("deep", "Profundo", [4, 3, 2, 1, 0, -1, -2, -3, -4, -5]),
        new("electronic", "Electrónica", [5, 4, 1, 0, -2, 2, 1, 1, 4, 5]),
        new("hip-hop", "Hip-Hop", [5, 4, 1, 3, -1, -1, 1, -1, 2, 3]),
        new("jazz", "Jazz", [3, 2, 1, 2, -2, -2, 0, 1, 2, 3]),
        new("late-night", "Noche", [4, 4, 3, 3, 2, 1, 0, -1, -1, 0]),
        new("latin", "Latina", [3, 2, 0, 0, -1, -1, -1, 0, 3, 4]),
        new("loudness", "Sonoridad", [6, 4, 1, 0, -1, 0, -1, 0, 3, 5]),
        new("lounge", "Lounge", [-3, -1, 1, 2, 4, 3, 1, -1, 2, 1]),
        new("piano", "Piano", [2, 1, 0, 2, 3, 1, 2, 3, 3, 2]),
        new("pop", "Pop", [-1, 1, 3, 4, 3, 0, -1, -1, -1, -1]),
        new("rnb", "R&B", [3, 6, 5, 1, -2, -1, 2, 2, 3, 3]),
        new("rock", "Rock", [5, 4, 3, 1, -1, -1, 1, 3, 4, 5]),
        new("small-speakers", "Altavoces pequeños", [6, 6, 5, 3, 1, 0, -1, -1, -1, -2]),
        new("spoken-word", "Voz hablada", [-3, -2, 0, 2, 4, 5, 5, 4, 2, 0]),
        new("treble-booster", "Aumentar agudos", [0, 0, 0, 0, 0, 1, 3, 4, 5, 6]),
        new("treble-reducer", "Reducir agudos", [0, 0, 0, 0, 0, -1, -3, -4, -5, -6]),
        new("vocal-booster", "Aumentar voces", [-2, -3, -3, 1, 4, 5, 5, 3, 1, 0]),
    ];

    private static bool IsBuiltIn(string id) => Presets.Any(preset => preset.Id == id);

    public static AudioEffectsSettings Default() => new();

    /// <summary>JavaScript Math.round: halves round toward positive infinity.</summary>
    private static double RoundHalfUp(double value)
    {
        double floor = Math.Floor(value);
        return value - floor >= 0.5 ? floor + 1 : floor;
    }

    /// <summary>Gain clamped to the limit and rounded to 0.1 dB; non-finite values become 0.</summary>
    public static double SanitizeGain(double value, double limit = MaxGainDb)
    {
        if (!double.IsFinite(value)) return 0;
        return RoundHalfUp(Clamp(value, -limit, limit) * 10) / 10 + 0.0;
    }

    private static double SanitizeGain(JsonElement value, double limit = MaxGainDb)
        => value.ValueKind == JsonValueKind.Number && value.TryGetDouble(out var number) ? SanitizeGain(number, limit) : 0;

    /// <summary>Ten sanitized band gains; a wrong length falls back to flat.</summary>
    public static double[] SanitizeBands(IReadOnlyList<double>? value)
        => value is { Count: BandCount } ? value.Select(gain => SanitizeGain(gain)).ToArray() : new double[BandCount];

    private static double[] SanitizeBands(JsonElement value)
        => value.ValueKind == JsonValueKind.Array && value.GetArrayLength() == BandCount
            ? value.EnumerateArray().Select(item => SanitizeGain(item)).ToArray()
            : new double[BandCount];

    private static string? StringProperty(JsonElement source, string name)
        => source.ValueKind == JsonValueKind.Object && source.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.String ? value.GetString() : null;

    private static double? NullableNumberProperty(JsonElement source, string name)
        => source.ValueKind == JsonValueKind.Object && source.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.Number && value.TryGetDouble(out var number)
            ? number
            : null;

    private static bool? NullableBooleanProperty(JsonElement source, string name)
        => source.ValueKind == JsonValueKind.Object && source.TryGetProperty(name, out var value)
            ? value.ValueKind switch
            {
                JsonValueKind.True => true,
                JsonValueKind.False => false,
                _ => null
            }
            : null;

    private static bool TrueProperty(JsonElement source, string name)
        => source.ValueKind == JsonValueKind.Object && source.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.True;

    private static JsonElement Property(JsonElement source, string name)
        => source.ValueKind == JsonValueKind.Object && source.TryGetProperty(name, out var value) ? value : default;

    /// <summary>JavaScript's WhiteSpace and LineTerminator set (String.prototype.trim), which differs from char.IsWhiteSpace (U+0085, U+001C..U+001F, U+FEFF).</summary>
    private static bool IsJsWhiteSpace(char c) => c switch
    {
        '\t' or '\n' or '\v' or '\f' or '\r' or ' ' or '\u00A0' or '\u1680' or '\u2028' or '\u2029' or '\u202F' or '\u205F' or '\u3000' or '\uFEFF' => true,
        _ => c >= '\u2000' && c <= '\u200A',
    };

    /// <summary>Same result as JavaScript's trim().</summary>
    public static string JsTrim(string value)
    {
        int start = 0, end = value.Length;
        while (start < end && IsJsWhiteSpace(value[start])) start++;
        while (end > start && IsJsWhiteSpace(value[end - 1])) end--;
        return value[start..end];
    }

    /// <summary>Trimmed, at most MaxPresetName UTF-16 units without cutting a surrogate pair, trimmed again (twin of sanitizePresetName).</summary>
    public static string SanitizePresetName(string raw)
    {
        string name = JsTrim(raw);
        if (name.Length > MaxPresetName) name = name[..MaxPresetName];
        if (name.Length > 0 && char.IsHighSurrogate(name[^1])) name = name[..^1];
        return JsTrim(name);
    }

    /// <summary>Comparison key of a preset name: NFD, combining marks removed, lowercased without culture rules (twin of presetNameKey).</summary>
    public static string PresetNameKey(string name)
        => CombiningMarks().Replace(name.Normalize(NormalizationForm.FormD), "").ToLowerInvariant();

    [GeneratedRegex(@"\p{M}")]
    private static partial Regex CombiningMarks();

    /// <summary>Names a custom preset may not take: built-in presets and the "manual" label, in every supported language.</summary>
    public static IReadOnlyList<string> ReservedPresetNames()
    {
        var names = new List<string>(Presets.Select(preset => preset.Name));
        foreach (var locale in Locales.SupportedLocales)
        {
            var dictionary = Locales.GetDictionary(locale);
            if (dictionary.TryGetValue("settings.equalizer.manual", out var manual)) names.Add(manual);
            foreach (var preset in Presets)
                if (dictionary.TryGetValue("settings.equalizer.presets." + preset.Id, out var label)) names.Add(label);
        }
        return names;
    }

    /// <summary>True when <paramref name="name"/> (already sanitized) equals, by comparison key, a reserved name or another custom preset (twin of presetNameTaken).</summary>
    public static bool PresetNameTaken(string name, IEnumerable<CustomPreset> customPresets, IEnumerable<string>? reservedNames = null, string? exceptId = null)
    {
        string key = PresetNameKey(name);
        return (reservedNames ?? ReservedPresetNames()).Any(reserved => PresetNameKey(reserved) == key)
            || customPresets.Any(preset => preset.Id != exceptId && PresetNameKey(preset.Name) == key);
    }

    private static bool ValidPresetIdentity(string? rawId, string? rawName, out string id, out string name)
    {
        id = JsTrim(rawId ?? ""); name = SanitizePresetName(rawName ?? "");
        return id.Length > 0 && id.Length <= 64 && name.Length > 0 && id != ManualPresetId && !IsBuiltIn(id);
    }

    private static List<CustomPreset> SanitizeCustomPresets(JsonElement value)
    {
        var result = new List<CustomPreset>();
        if (value.ValueKind != JsonValueKind.Array) return result;
        var seen = new HashSet<string>();
        foreach (var item in value.EnumerateArray())
        {
            if (result.Count >= MaxCustomPresets) break;
            if (StringProperty(item, "id") is not { } rawId || StringProperty(item, "name") is not { } rawName) continue;
            if (!ValidPresetIdentity(rawId, rawName, out var id, out var name) || !seen.Add(id)) continue;
            result.Add(new() { Id = id, Name = name, Bands = SanitizeBands(Property(item, "bands")), Preamp = SanitizeGain(Property(item, "preamp"), MaxPreampDb) });
        }
        return result;
    }

    private static List<CustomPreset> SanitizeCustomPresets(IEnumerable<CustomPreset?>? value)
    {
        var result = new List<CustomPreset>();
        var seen = new HashSet<string>();
        foreach (var item in value ?? [])
        {
            if (result.Count >= MaxCustomPresets) break;
            if (item == null || !ValidPresetIdentity(item.Id, item.Name, out var id, out var name) || !seen.Add(id)) continue;
            result.Add(new() { Id = id, Name = name, Bands = SanitizeBands(item.Bands), Preamp = SanitizeGain(item.Preamp, MaxPreampDb) });
        }
        return result;
    }

    /// <summary>Bands and preamp of a built-in or custom preset; null for "manual" and unknown ids.</summary>
    public static (double[] Bands, double Preamp)? PresetSettings(string id, IEnumerable<CustomPreset>? customPresets = null)
    {
        var builtIn = Presets.FirstOrDefault(preset => preset.Id == id);
        if (builtIn != null) return (builtIn.Bands.ToArray(), 0);
        var custom = customPresets?.FirstOrDefault(preset => preset.Id == id);
        return custom == null ? null : ((double[])custom.Bands.Clone(), custom.Preamp);
    }

    /// <summary>Never throws: any input becomes a valid settings object shared by every client.</summary>
    public static AudioEffectsSettings Sanitize(JsonElement raw)
    {
        try { return SanitizeUnsafe(raw); }
        catch { return Default(); }
    }

    /// <summary>Re-validates an in-memory settings object by the same rules as the JSON entry point.</summary>
    public static AudioEffectsSettings Sanitize(AudioEffectsSettings? settings)
    {
        if (settings == null) return Default();
        try
        {
            var eq = settings.Equalizer ?? new();
            var customPresets = SanitizeCustomPresets(settings.CustomPresets);
            string requested = eq.PresetId ?? FlatPresetId;
            string presetId = requested == ManualPresetId || IsBuiltIn(requested) || customPresets.Any(preset => preset.Id == requested) ? requested : FlatPresetId;
            return new()
            {
                Equalizer = new() { Enabled = eq.Enabled, PresetId = presetId, Bands = SanitizeBands(eq.Bands), Preamp = SanitizeGain(eq.Preamp, MaxPreampDb) },
                CustomPresets = customPresets,
                Normalize = settings.Normalize,
                TransitionMode = MixAnalysis.SanitizeTransitionMode(settings.TransitionMode),
                CrossfadeSeconds = MixAnalysis.SanitizeCrossfadeSeconds(settings.CrossfadeSeconds),
                SmartDuration = MixAnalysis.SanitizeSmartDuration(settings.SmartDuration)
            };
        }
        catch { return Default(); }
    }

    private static AudioEffectsSettings SanitizeUnsafe(JsonElement source)
    {
        var eq = Property(source, "equalizer");
        var customPresets = SanitizeCustomPresets(Property(source, "customPresets"));
        string requested = StringProperty(eq, "presetId") ?? FlatPresetId;
        string presetId = requested == ManualPresetId || IsBuiltIn(requested) || customPresets.Any(preset => preset.Id == requested) ? requested : FlatPresetId;
        return new()
        {
            Equalizer = new()
            {
                Enabled = TrueProperty(eq, "enabled"), PresetId = presetId,
                Bands = SanitizeBands(Property(eq, "bands")), Preamp = SanitizeGain(Property(eq, "preamp"), MaxPreampDb)
            },
            CustomPresets = customPresets,
            Normalize = TrueProperty(source, "normalize"),
            TransitionMode = MixAnalysis.SanitizeTransitionMode(StringProperty(source, "transitionMode")),
            CrossfadeSeconds = MixAnalysis.SanitizeCrossfadeSeconds(NullableNumberProperty(source, "crossfadeSeconds")),
            SmartDuration = MixAnalysis.SanitizeSmartDuration(NullableBooleanProperty(source, "smartDuration"))
        };
    }

    /// <summary>True when the filters can be skipped: disabled, or every band and the preamp are 0.</summary>
    public static bool IsFlat(AudioEffectsSettings settings)
        => !settings.Equalizer.Enabled || settings.Equalizer.Preamp == 0 && settings.Equalizer.Bands.All(gain => gain == 0);
}
