using System.Numerics;
using Openfy.Core;

namespace Openfy.Windows.Graphics;

/// <summary>
/// Twin of app/lib/scenes-palette.ts: each scene keeps its video palette; the vignette and the accent take the cover
/// tint, and a cover with OKLCH chroma below .08 keeps the scene's own accent. Channels are 0–1 sRGB.
/// </summary>
public static class ScenesPalette
{
    public readonly record struct Colors(Vector3 Tint, Vector3 Accent, Vector3 Vignette);
    public const string BoxInk = "#09080e";
    static readonly Dictionary<string, (string Accent, string Vignette)> Video = new()
    {
        ["aurora"] = ("#c8fa7a", "#38ae80"),
        ["relief"] = ("#f6a9ed", "#e026d6"),
        ["contours"] = ("#89edf7", "#454548"),
    };

    public static Vector3? Hex(string? value)
    {
        var hex = value?.Trim().TrimStart('#');
        if (hex is not { Length: 6 } || !int.TryParse(hex, System.Globalization.NumberStyles.HexNumber, null, out int rgb)) return null;
        return new((rgb >> 16) / 255f, ((rgb >> 8) & 255) / 255f, (rgb & 255) / 255f);
    }

    public static Vector3? Fallback(IReadOnlyList<string> palette)
    {
        foreach (var color in palette) if (Hex(color) is { } rgb) return rgb;
        return null;
    }

    /// <summary>Saturation-weighted 4-bit histogram over BGRA pixels; dark borders do not count.</summary>
    public static Vector3? Sample(byte[]? bgra)
    {
        if (bgra is not { Length: > 0 }) return null;
        var score = new double[4096]; var count = new int[4096]; var sum = new Vector3[4096];
        for (int i = 0; i + 3 < bgra.Length; i += 4)
        {
            if (bgra[i + 3] < 128) continue;
            int b = bgra[i], g = bgra[i + 1], r = bgra[i + 2];
            if (Ambient.Luma(r, g, b) < .14f * 255) continue;
            double saturation = (Math.Max(r, Math.Max(g, b)) - Math.Min(r, Math.Min(g, b))) / 255.0;
            int key = (r >> 4) * 256 + (g >> 4) * 16 + (b >> 4);
            score[key] += 1 + saturation * saturation * 14; count[key]++; sum[key] += new Vector3(r, g, b);
        }
        int best = -1;
        for (int key = 0; key < score.Length; key++) if (count[key] > 0 && (best < 0 || score[key] > score[best])) best = key;
        if (best < 0)
        {
            var rgba = new byte[bgra.Length];
            for (int i = 0; i + 3 < bgra.Length; i += 4) { rgba[i] = bgra[i + 2]; rgba[i + 1] = bgra[i + 1]; rgba[i + 2] = bgra[i]; rgba[i + 3] = bgra[i + 3]; }
            int side = (int)Math.Sqrt(bgra.Length / 4);
            return Hex(AlbumTint.Dominant(rgba, side, side, 4));
        }
        return sum[best] / count[best] / 255f;
    }

    static float Linear(float srgb) => srgb <= .04045f ? srgb / 12.92f : MathF.Pow((srgb + .055f) / 1.055f, 2.4f);
    static float Luminance(Vector3 c) => Ambient.Luma(Linear(c.X), Linear(c.Y), Linear(c.Z));

    /// <summary>OKLCH chroma (length of the OKLab a/b vector), measured before grading.</summary>
    public static float Chroma(Vector3 c)
    {
        float r = Linear(c.X), g = Linear(c.Y), b = Linear(c.Z);
        float l = MathF.Cbrt(.4122214708f * r + .5363325363f * g + .0514459929f * b);
        float m = MathF.Cbrt(.2119034982f * r + .6806995451f * g + .1073969566f * b);
        float s = MathF.Cbrt(.0883024619f * r + .2817188376f * g + .6299787005f * b);
        float a = 1.9779984951f * l - 2.428592205f * m + .4505937099f * s, bb = .0259040371f * l + .7827717662f * m - .808675766f * s;
        return MathF.Sqrt(a * a + bb * bb);
    }

    public static Colors Resolve(string scene, Vector3? cover)
    {
        var video = Video.TryGetValue(scene, out var colors) ? colors : Video["aurora"];
        var tint = cover ?? Hex(video.Vignette)!.Value;
        Vector3 vignette = tint;
        if (cover is { } c) { var (r, g, b) = Ambient.Grade(c.X, c.Y, c.Z); vignette = new(r, g, b); }
        var accent = cover is { } source && Chroma(source) >= .08f ? vignette : Hex(video.Accent)!.Value;
        float ink = Luminance(Hex(BoxInk)!.Value);
        // Bright ink must read over the scene, and the same accent backs the dark box ink.
        while ((Luminance(accent) + .05f) / (ink + .05f) < 13) accent += (Vector3.One - accent) * .14f;
        return new(tint, accent, vignette);
    }
}
