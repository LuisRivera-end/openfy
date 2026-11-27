using System.Text;
using System.Text.RegularExpressions;

namespace Openfy.Core;

/// <summary>A sung word of the «Escenas» Big Picture: start, end, position in the lyrics and deterministic style.</summary>
public sealed record KineticWord(string Text, double Time, double End, int Line, int Word, string Style);
/// <summary>The three words on screen; Progress runs 0..1 across the current word.</summary>
public readonly record struct KineticStack(KineticWord? Prev, KineticWord? Current, KineticWord? Next, double Progress);
public sealed record SceneSection(int Index, double Start, string Scene);

/// <summary>
/// Twin of shared/utils/kinetic.ts, pinned by tests/fixtures/kinetic-lyrics-contract.json (also Android Kinetic.kt).
/// Rounding mirrors JavaScript Math.round (half toward +∞) so interpolated times match to the millisecond.
/// </summary>
public static partial class Kinetic
{
    public static readonly string[] Styles = ["classic", "scenes"];
    public static readonly string[] Scenes = ["aurora", "relief", "contours"];
    public static readonly string[] WordStyles = ["plain", "accent", "star", "box"];
    static readonly int[] StyleWeights = [0, 0, 0, 0, 0, 1, 1, 2, 3, 3];

    public const int WordInMs = 180;
    public const int SceneFadeMs = 1200;
    public const double Gap = 3.5;
    public const double Linger = 1.5;
    public const double Lead = 1;
    public const int SectionLines = 8;
    public const double MinWord = .12;
    public const double MaxWordPerToken = .9;
    public const double DefaultWordPerToken = .4;

    [GeneratedRegex(@"\s+")] private static partial Regex Whitespace();
    [GeneratedRegex(@"[\p{L}\p{N}]")] private static partial Regex LetterOrDigit();

    /// <summary>Unknown or missing stored values fall back to the classic layout (old settings files).</summary>
    public static string BigPictureStyle(string? value) => value == "scenes" ? "scenes" : "classic";

    /// <summary>32-bit FNV-1a over the UTF-8 bytes.</summary>
    public static uint Fnv1a(string value)
    {
        uint hash = 0x811c9dc5;
        foreach (var b in Encoding.UTF8.GetBytes(value)) { hash ^= b; hash = unchecked(hash * 0x01000193); }
        return hash;
    }

    static double Round(double value) => Math.Floor(value * 1000 + .5) / 1000;
    static int Weight(string token) => Math.Max(1, LetterOrDigit().Count(token));

    /// <summary>Words of one line: real timing is kept (ends follow ActiveLyricsWord); otherwise the span is split by letters.</summary>
    public static List<(string Text, double Time, double End)> InterpolateWords(LyricsLine line, double? nextTime)
    {
        var result = new List<(string, double, double)>();
        if (line.Words is { Length: > 0 } words)
        {
            for (int i = 0; i < words.Length; i++)
            {
                var word = words[i];
                double? nextStart = i + 1 < words.Length ? words[i + 1].Time : null;
                double end = word.End is { } wordEnd
                    ? (nextStart is { } n ? Math.Min(wordEnd, n) : wordEnd)
                    : (nextStart ?? line.End ?? nextTime ?? word.Time + 1);
                var text = word.Text.Trim();
                if (text.Length > 0) result.Add((text, Round(word.Time), Round(Math.Max(word.Time, end))));
            }
            return result;
        }
        var tokens = Whitespace().Split(line.Text).Where(token => token.Length > 0).ToArray();
        if (tokens.Length == 0) return result;
        int count = tokens.Length;
        double upper = line.End ?? nextTime ?? line.Time + DefaultWordPerToken * count;
        double span = Math.Min(MaxWordPerToken * count, Math.Max(MinWord * count, upper - line.Time));
        var weights = tokens.Select(Weight).ToArray();
        double total = weights.Sum(), spare = span - MinWord * count, cursor = line.Time;
        for (int i = 0; i < count; i++)
        {
            double time = cursor;
            cursor += MinWord + spare * weights[i] / total;
            result.Add((tokens[i], Round(time), Round(i == count - 1 ? line.Time + span : cursor)));
        }
        return result;
    }

    /// <summary>Every word of the song in order with its style; a box never follows a box.</summary>
    public static List<KineticWord> Words(IReadOnlyList<LyricsLine> lines, string trackId)
    {
        var result = new List<KineticWord>();
        for (int lineIndex = 0; lineIndex < lines.Count; lineIndex++)
        {
            var line = lines[lineIndex];
            double? nextTime = null;
            for (int j = lineIndex + 1; j < lines.Count; j++) if (lines[j].Time > line.Time) { nextTime = lines[j].Time; break; }
            var words = InterpolateWords(line, nextTime);
            for (int wordIndex = 0; wordIndex < words.Count; wordIndex++)
            {
                var style = WordStyles[StyleWeights[Fnv1a($"{trackId}:{lineIndex}:{wordIndex}") % 10]];
                if (style == "box" && result.Count > 0 && result[^1].Style == "box") style = "accent";
                var (text, time, end) = words[wordIndex];
                result.Add(new KineticWord(text, time, end, lineIndex, wordIndex, style));
            }
        }
        return result;
    }

    /// <summary>The sung word lingers after its end; neighbours split off at a Gap; with nothing shown the next is announced Lead early.</summary>
    public static KineticStack Stack(IReadOnlyList<KineticWord> words, double position)
    {
        int low = 0, high = words.Count - 1, found = -1;
        while (low <= high) { int mid = (low + high) >>> 1; if (words[mid].Time <= position) { found = mid; low = mid + 1; } else high = mid - 1; }
        var current = found >= 0 && position - words[found].End <= Linger ? words[found] : null;
        if (current is null)
        {
            var upcoming = found + 1 < words.Count ? words[found + 1] : null;
            return new(null, null, upcoming is not null && upcoming.Time - position <= Lead ? upcoming : null, 0);
        }
        var before = found > 0 ? words[found - 1] : null;
        var after = found + 1 < words.Count ? words[found + 1] : null;
        double duration = current.End - current.Time;
        return new(
            before is not null && current.Time - before.End < Gap ? before : null,
            current,
            after is not null && after.Time - current.End < Gap ? after : null,
            duration <= 0 ? 1 : Math.Clamp((position - current.Time) / duration, 0, 1));
    }

    /// <summary>A section starts after a Gap silence between lines or every SectionLines lines; scenes rotate from the track offset.</summary>
    public static List<SceneSection> Sections(IReadOnlyList<KineticWord> words, string trackId)
    {
        int offset = (int)(Fnv1a(trackId) % (uint)Scenes.Length);
        string Scene(int index) => Scenes[(offset + index) % Scenes.Length];
        var sections = new List<SceneSection> { new(0, 0, Scene(0)) };
        int lines = 0, lastLine = -1;
        double lastEnd = double.NegativeInfinity;
        foreach (var word in words)
        {
            if (word.Line == lastLine) { lastEnd = word.End; continue; }
            if (lastLine >= 0 && (word.Time - lastEnd >= Gap || lines >= SectionLines))
            {
                sections.Add(new(sections.Count, word.Time, Scene(sections.Count)));
                lines = 0;
            }
            lines++;
            lastLine = word.Line;
            lastEnd = word.End;
        }
        return sections;
    }

    public static SceneSection SceneAt(IReadOnlyList<SceneSection> sections, double position)
    {
        var found = sections[0];
        foreach (var section in sections) if (section.Start <= position) found = section;
        return found;
    }
}
