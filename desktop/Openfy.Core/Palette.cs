using System.Globalization;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Openfy.Core;

/// <summary>One preset colour of the Colorful palette (shared/palette/presets.json).</summary>
public sealed record PalettePreset(string Id, string Seed, Dictionary<string, string> Name);

/// <summary>Result of recolouring one reference palette: tokens, optional clay tokens and whether contrast or seed lightness forced a visible change.</summary>
public sealed record PaletteResult(IReadOnlyDictionary<string, string> Tokens, ClayTokens? Clay, bool Adjusted);

/// <summary>
/// Native twin of shared/utils/palette.ts. Rules are numbered in the TypeScript header and pinned by
/// tests/fixtures/palette-contract.json (±1 per channel).
/// </summary>
public static partial class Palette
{
    public const string LilacSeed = "#B5A6D6";
    public static readonly IReadOnlyList<string> FixedTokens = ["danger", "statusOffline"];

    public static readonly IReadOnlyList<(string Foreground, string[] Backgrounds, double Target)> ContrastRules =
    [
        ("accent", ["bg", "surface"], 3),
        ("accentHover", ["bg", "surface"], 3),
        ("accentPressed", ["bg", "surface"], 3),
        ("focus", ["bg", "surface"], 3),
        ("glassBorder", ["bg", "surface"], 3),
        ("text", ["bg", "surface", "raised"], 4.5),
        ("textStrong", ["bg", "surface", "raised"], 4.5),
        ("textSoft", ["bg", "surface", "raised"], 4.5),
        ("textBody", ["bg", "surface", "raised"], 4.5),
        ("textSecondary", ["bg", "surface", "raised"], 4.5),
        ("textMuted", ["bg", "surface", "raised"], 4.5),
        ("textSubtle", ["bg", "surface", "raised"], 4.5),
        ("textMeta", ["bg", "surface", "raised"], 4.5),
        ("textFaint", ["bg", "surface"], 4.5),
        ("onAccent", ["accent", "accentHover", "accentPressed"], 4.5),
        ("onAccentAlt", ["accent"], 4.5),
        ("onText", ["text"], 4.5),
        ("onChipSelected", ["chipSelected"], 4.5),
        ("frameMuted", ["frameBackground", "frameSurface"], 4.5),
        ("panelMuted", ["bg"], 4.5),
        ("avatarInk", ["avatarFill"], 4.5),
        ("clay.boundary", ["raised", "clay.well"], 3),
    ];

    private sealed record PresetFile(string Default, PalettePreset[] Presets);

    private static readonly Lazy<PresetFile> presetFile = new(() =>
    {
        using var stream = typeof(Palette).Assembly.GetManifestResourceStream("Openfy.Palette.presets.json")!;
        return JsonSerializer.Deserialize<PresetFile>(stream, Contracts.Json)!;
    });

    public static IReadOnlyList<PalettePreset> Presets => presetFile.Value.Presets;
    public static string DefaultPreset => presetFile.Value.Default;

    // --- colour math ------------------------------------------------------------------------------

    private static double Clamp01(double v) => v < 0 ? 0 : v > 1 ? 1 : v;
    private static double ToLinear(double c) => c <= 0.04045 ? c / 12.92 : Math.Pow((c + 0.055) / 1.055, 2.4);
    private static double FromLinear(double c) => c <= 0.0031308 ? 12.92 * c : 1.055 * Math.Pow(c, 1 / 2.4) - 0.055;
    private static int Byte(double v) => (int)Math.Floor(Clamp01(v) * 255 + 0.5);

    [GeneratedRegex("^#?([0-9a-fA-F]{6})([0-9a-fA-F]{2})?$")]
    private static partial Regex HexPattern();

    [GeneratedRegex("#[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?\\b")]
    private static partial Regex EmbeddedHex();

    private static bool TryParse(string? hex, out int r, out int g, out int b, out string alpha)
    {
        r = g = b = 0; alpha = "";
        if (hex is null) return false;
        var m = HexPattern().Match(hex.Trim());
        if (!m.Success) return false;
        int n = int.Parse(m.Groups[1].Value, NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture);
        r = (n >> 16) & 255; g = (n >> 8) & 255; b = n & 255;
        alpha = m.Groups[2].Success ? m.Groups[2].Value.ToUpperInvariant() : "";
        return true;
    }

    private static (double L, double C, double H) RgbToLch(int r8, int g8, int b8)
    {
        double r = ToLinear(r8 / 255.0), g = ToLinear(g8 / 255.0), b = ToLinear(b8 / 255.0);
        double l = Math.Cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
        double m = Math.Cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
        double s = Math.Cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
        double L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s;
        double A = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
        double B = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;
        double h = Math.Atan2(B, A) * 180 / Math.PI;
        if (h < 0) h += 360;
        return (L, Math.Sqrt(A * A + B * B), h);
    }

    private static (double R, double G, double B) LchToLinear(double L, double C, double h)
    {
        double rad = h * Math.PI / 180;
        double A = C * Math.Cos(rad), B = C * Math.Sin(rad);
        double l = L + 0.3963377774 * A + 0.2158037573 * B;
        double m = L - 0.1055613458 * A - 0.0638541728 * B;
        double s = L - 0.0894841775 * A - 1.2914855480 * B;
        double l3 = l * l * l, m3 = m * m * m, s3 = s * s * s;
        return (
            4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3,
            -1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3,
            -0.0041960863 * l3 - 0.7034186147 * m3 + 1.7076147010 * s3);
    }

    private static bool InGamut(double L, double C, double h)
    {
        var (r, g, b) = LchToLinear(L, C, h);
        static bool Ok(double v) => v >= -1e-6 && v <= 1 + 1e-6;
        return Ok(r) && Ok(g) && Ok(b);
    }

    private static (double L, double C, double H) Gamut(double L, double C, double h)
    {
        L = Clamp01(L);
        if (InGamut(L, C, h)) return (L, C, h);
        double lo = 0, hi = C;
        for (int i = 0; i < 24; i++)
        {
            double mid = (lo + hi) / 2;
            if (InGamut(L, mid, h)) lo = mid; else hi = mid;
        }
        return (L, lo, h);
    }

    private static string Format(double L, double C, double h, string alpha)
    {
        var (r, g, b) = LchToLinear(L, C, h);
        return string.Create(CultureInfo.InvariantCulture,
            $"#{Byte(FromLinear(Clamp01(r))):X2}{Byte(FromLinear(Clamp01(g))):X2}{Byte(FromLinear(Clamp01(b))):X2}{alpha}");
    }

    private static double Luminance(int r, int g, int b) => 0.2126 * ToLinear(r / 255.0) + 0.7152 * ToLinear(g / 255.0) + 0.0722 * ToLinear(b / 255.0);

    public static double ContrastRatio(string a, string b)
    {
        if (!TryParse(a, out int ar, out int ag, out int ab, out _) || !TryParse(b, out int br, out int bg, out int bb, out _)) return 1;
        double la = Luminance(ar, ag, ab), lb = Luminance(br, bg, bb);
        return (Math.Max(la, lb) + 0.05) / (Math.Min(la, lb) + 0.05);
    }

    /// <summary>Normalised #RRGGBB, or null when the value is not a 6-digit hex colour.</summary>
    public static string? NormalizeSeed(string? seed) =>
        TryParse(seed, out int r, out int g, out int b, out string alpha) && alpha.Length == 0
            ? string.Create(CultureInfo.InvariantCulture, $"#{r:X2}{g:X2}{b:X2}") : null;

    /// <summary>OKLCH of a #RRGGBB colour (L 0–1, C, hue in degrees); used by the custom colour picker.</summary>
    public static (double L, double C, double H) ToOklch(string hex)
    {
        TryParse(hex, out int r, out int g, out int b, out _);
        return RgbToLch(r, g, b);
    }

    /// <summary>The in-gamut #RRGGBB for an OKLCH colour (chroma reduced until it fits sRGB); used by the custom colour picker.</summary>
    public static string FromOklch(double l, double c, double h)
    {
        var (gl, gc, gh) = Gamut(l, c, ((h % 360) + 360) % 360);
        return Format(gl, gc, gh, "");
    }

    // --- transfer ---------------------------------------------------------------------------------

    private readonly record struct Shift(double K, double H0, double H1);

    private static string TransferColor(string hex, Shift t)
    {
        if (!TryParse(hex, out int r, out int g, out int b, out string alpha)) return hex;
        var (L, C, h) = RgbToLch(r, g, b);
        if (C < 0.004) return hex.ToUpperInvariant();
        double c = C * t.K;
        if (C < 0.03) c = Math.Min(c, C * 1.5);
        if (L < 0.3 || L > 0.9) c = Math.Min(c, C);
        double d = h - t.H0;
        while (d > 180) d -= 360;
        while (d <= -180) d += 360;
        double nh = t.H1 + d;
        nh = ((nh % 360) + 360) % 360;
        var (gl, gc, gh) = Gamut(L, c, nh);
        return Format(gl, gc, gh, alpha);
    }

    private static string Step(string hex, bool up)
    {
        TryParse(hex, out int r, out int g, out int b, out string alpha);
        var (L, C, h) = RgbToLch(r, g, b);
        var (gl, gc, gh) = Gamut(L + (up ? 0.005 : -0.005), C, h);
        return Format(gl, gc, gh, alpha);
    }

    private static bool Opaque(string? hex) => TryParse(hex, out _, out _, out _, out string alpha) && (alpha.Length == 0 || alpha == "FF");

    /// <summary>Recolours one reference palette (one style, one mode) to <paramref name="seed"/>.</summary>
    public static PaletteResult Transfer(IReadOnlyDictionary<string, string> reference, ClayTokens? referenceClay, string? seed)
    {
        string target = NormalizeSeed(seed) ?? LilacSeed;
        if (target == LilacSeed) return new(new Dictionary<string, string>(reference), referenceClay, false);

        TryParse(LilacSeed, out int r0, out int g0, out int b0, out _);
        TryParse(target, out int r1, out int g1, out int b1, out _);
        var (L0, C0, h0) = RgbToLch(r0, g0, b0);
        var (L1, C1, h1raw) = RgbToLch(r1, g1, b1);
        double h1 = C1 < 0.004 ? h0 : h1raw;
        var t = new Shift(Math.Min(C1 / C0, 1.25), h0, h1);

        var tokens = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var (name, value) in reference)
            tokens[name] = FixedTokens.Contains(name) ? value
                : name == "glassShadow" ? EmbeddedHex().Replace(value, m => TransferColor(m.Value, t))
                : TransferColor(value, t);

        string? well = null, boundary = null;
        ClayTokens? clay = null;
        if (referenceClay is { } c)
        {
            well = TransferColor(c.Well, t);
            boundary = TransferColor(c.Boundary, t);
        }

        string? Get(bool output, string name)
        {
            if (name.StartsWith("clay.", StringComparison.Ordinal))
            {
                if (referenceClay is null) return null;
                return name == "clay.well" ? (output ? well : referenceClay.Well) : (output ? boundary : referenceClay.Boundary);
            }
            return (output ? tokens : reference).GetValueOrDefault(name);
        }

        bool adjusted = Math.Abs(L1 - L0) > 0.25;
        foreach (var (fg, bgs, goal) in ContrastRules)
        {
            string? color = Get(true, fg);
            if (!Opaque(color)) continue;
            var pairs = new List<(string Bg, double Floor)>();
            foreach (var bg in bgs)
            {
                string? output = Get(true, bg), refBg = Get(false, bg), refFg = Get(false, fg);
                if (!Opaque(output) || !Opaque(refBg) || refFg is null) continue;
                pairs.Add((output!, Math.Min(goal, ContrastRatio(refFg, refBg!))));
            }
            if (pairs.Count == 0) continue;
            TryParse(pairs[0].Bg, out int br, out int bgc, out int bb, out _);
            bool up = Luminance(br, bgc, bb) < 0.2;
            for (int i = 0; i < 200 && pairs.Any(p => ContrastRatio(color!, p.Bg) < p.Floor - 1e-9); i++)
            {
                color = Step(color!, up);
                adjusted = true;
            }
            if (fg == "clay.boundary") boundary = color;
            else if (fg == "clay.well") well = color;
            else tokens[fg] = color!;
        }

        if (referenceClay is { } rc)
            clay = rc with
            {
                Well = well!, Boundary = boundary!,
                DropContact = TransferColor(rc.DropContact, t), DropAmbient = TransferColor(rc.DropAmbient, t),
                Highlight = TransferColor(rc.Highlight, t), Shade = TransferColor(rc.Shade, t), Pressed = TransferColor(rc.Pressed, t),
                Pebble = new ClayPebble(TransferColor(rc.Pebble.Fill, t), TransferColor(rc.Pebble.Gloss, t), TransferColor(rc.Pebble.Bounce, t)),
            };
        return new(tokens, clay, adjusted);
    }
}
