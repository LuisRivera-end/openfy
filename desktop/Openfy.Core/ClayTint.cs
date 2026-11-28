using System.Globalization;

namespace Openfy.Core;

/// <summary>The native twin of shared/utils/clay-tint.ts.</summary>
public sealed record ClayTint(
    string Slab,
    string Surface,
    string Raised,
    string Well,
    string Boundary,
    string Text,
    string TextMuted,
    string Accent,
    string OnAccent,
    string DropContact,
    string DropAmbient,
    string Highlight,
    string Shade)
{
    private readonly record struct Rgb(int R, int G, int B)
    {
        public string Hex => $"#{R:X2}{G:X2}{B:X2}";
    }

    private static readonly Rgb Base = new(9, 9, 11);
    private static readonly Rgb White = new(255, 255, 255);
    private static readonly Rgb Black = new(0, 0, 0);
    private static readonly Rgb NeutralAccent = new(216, 216, 216);
    private static readonly Rgb PastelAnchor = new(232, 232, 232);

    private const double MaxSlabLuminance = 0.08;
    private const int SurfaceWeight = 10;
    private const int RaisedWeight = 16;
    private const int WellWeight = 34;
    private const int OnAccentWeight = 70;
    private const int TextTintMaxWeight = 6;
    private const int MutedStartWeight = 62;
    private const int AchromaticSpread = 8;
    private const int MaxAccentSat = 40;
    private const int MinAccentSat = 18;
    private const int AccentSpreadScale = 48;

    private const string DefaultDropContact = "#0000008C";
    private const string DefaultDropAmbient = "#00000061";
    private const string DefaultHighlight = "#FFFFFF1F";
    private const string DefaultShade = "#0000008C";

    private static int Round(double value) => (int)Math.Floor(value + 0.5);
    private static int ClampByte(double value) => Math.Min(255, Math.Max(0, Round(value)));

    private static Rgb Mix(Rgb a, Rgb b, int weight)
    {
        int Channel(int from, int to) => ClampByte(((100 - weight) * from + weight * to) / 100.0);
        return new(Channel(a.R, b.R), Channel(a.G, b.G), Channel(a.B, b.B));
    }

    private static double Linear(int channel)
    {
        double s = channel / 255.0;
        return s <= 0.04045 ? s / 12.92 : Math.Pow((s + 0.055) / 1.055, 2.4);
    }

    private static double Luminance(Rgb color) =>
        0.2126 * Linear(color.R) + 0.7152 * Linear(color.G) + 0.0722 * Linear(color.B);

    private static double Contrast(Rgb a, Rgb b)
    {
        double first = Luminance(a), second = Luminance(b);
        return (Math.Max(first, second) + 0.05) / (Math.Min(first, second) + 0.05);
    }

    private static Rgb ParseHex(string? hex)
    {
        // Match ECMAScript trim, including a BOM and excluding NEL.
        static bool WhiteSpace(char c) => c is >= '\u0009' and <= '\u000D' or ' ' or '\u00A0' or '\u1680'
            or >= '\u2000' and <= '\u200A' or '\u2028' or '\u2029' or '\u202F' or '\u205F' or '\u3000' or '\uFEFF';
        var digits = hex.AsSpan();
        while (!digits.IsEmpty && WhiteSpace(digits[0])) digits = digits[1..];
        while (!digits.IsEmpty && WhiteSpace(digits[^1])) digits = digits[..^1];
        if (digits.StartsWith("#", StringComparison.Ordinal)) digits = digits[1..];
        return digits.Length == 6 && int.TryParse(digits, NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture, out int value)
            && digits.IndexOf('\0') < 0
            ? new Rgb(value >> 16, (value >> 8) & 255, value & 255)
            : Base;
    }

    /// <summary>Derives a tinted clay palette from a hex color string.</summary>
    public static ClayTint From(string? hex = null)
    {
        var src = ParseHex(hex);

        var slab = src;
        if (Luminance(slab) > MaxSlabLuminance)
        {
            slab = Black;
            for (int weight = 1; weight <= 100; weight++)
            {
                var candidate = Mix(src, Black, weight);
                if (Luminance(candidate) <= MaxSlabLuminance)
                {
                    slab = candidate;
                    break;
                }
            }
        }

        var surface = Mix(slab, White, SurfaceWeight);
        var raised = Mix(slab, White, RaisedWeight);
        var well = Mix(slab, Black, WellWeight);
        var onAccent = Mix(slab, Black, OnAccentWeight);

        var boundary = White;
        for (int weight = 0; weight <= 100; weight++)
        {
            var candidate = Mix(slab, White, weight);
            if (Contrast(candidate, well) >= 3 &&
                Contrast(candidate, surface) >= 3 &&
                Contrast(candidate, raised) >= 3)
            {
                boundary = candidate;
                break;
            }
        }

        var text = White;
        for (int weight = TextTintMaxWeight; weight >= 0; weight--)
        {
            var candidate = Mix(White, slab, weight);
            if (Contrast(candidate, well) >= 4.5 &&
                Contrast(candidate, slab) >= 4.5 &&
                Contrast(candidate, surface) >= 4.5 &&
                Contrast(candidate, raised) >= 4.5)
            {
                text = candidate;
                break;
            }
        }

        var textMuted = White;
        for (int weight = MutedStartWeight; weight <= 100; weight++)
        {
            var candidate = Mix(slab, White, weight);
            if (Contrast(candidate, well) >= 4.5 &&
                Contrast(candidate, slab) >= 4.5 &&
                Contrast(candidate, surface) >= 4.5 &&
                Contrast(candidate, raised) >= 4.5)
            {
                textMuted = candidate;
                break;
            }
        }

        int maxC = Math.Max(src.R, Math.Max(src.G, src.B));
        int minC = Math.Min(src.R, Math.Min(src.G, src.B));
        int spread = maxC - minC;

        Rgb baseAccent;
        if (spread <= AchromaticSpread)
        {
            baseAccent = NeutralAccent;
        }
        else
        {
            var vivid = new Rgb(
                ClampByte(((src.R - minC) * 255) / (double)spread),
                ClampByte(((src.G - minC) * 255) / (double)spread),
                ClampByte(((src.B - minC) * 255) / (double)spread));
            int sat = Math.Min(MaxAccentSat, Math.Max(MinAccentSat, Round((spread * MaxAccentSat) / (double)AccentSpreadScale)));
            baseAccent = Mix(PastelAnchor, vivid, sat);
        }

        var accent = White;
        for (int weight = 0; weight <= 100; weight++)
        {
            var candidate = Mix(baseAccent, White, weight);
            if (Contrast(candidate, slab) >= 4.5 &&
                Contrast(candidate, well) >= 4.5 &&
                Contrast(candidate, raised) >= 3 &&
                Contrast(onAccent, candidate) >= 4.5)
            {
                accent = candidate;
                break;
            }
        }

        return new(
            slab.Hex,
            surface.Hex,
            raised.Hex,
            well.Hex,
            boundary.Hex,
            text.Hex,
            textMuted.Hex,
            accent.Hex,
            onAccent.Hex,
            DefaultDropContact,
            DefaultDropAmbient,
            DefaultHighlight,
            DefaultShade);
    }
}
