using System.Diagnostics;
using System.Numerics;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;
using Openfy.Windows.Services;
using Windows.Foundation;

namespace Openfy.Windows.Views;

/// <summary>Flows word blocks like running text so each sung word can carry its own fill.</summary>
public sealed partial class WordWrapPanel : Panel
{
    protected override Size MeasureOverride(Size available)
    {
        double x = 0, y = 0, line = 0, width = 0;
        foreach (var child in Children)
        {
            child.Measure(new Size(available.Width, double.PositiveInfinity));
            var size = child.DesiredSize;
            if (x > 0 && x + size.Width > available.Width) { y += line; x = 0; line = 0; }
            x += size.Width; line = Math.Max(line, size.Height); width = Math.Max(width, x);
        }
        return new Size(double.IsInfinity(available.Width) ? width : Math.Min(width, available.Width), y + line);
    }

    protected override Size ArrangeOverride(Size final)
    {
        double x = 0, y = 0, line = 0;
        foreach (var child in Children)
        {
            var size = child.DesiredSize;
            if (x > 0 && x + size.Width > final.Width) { y += line; x = 0; line = 0; }
            child.Arrange(new Rect(x, y, size.Width, size.Height));
            x += size.Width; line = Math.Max(line, size.Height);
        }
        return final;
    }
}

/// <summary>
/// Per-word fill for a line whose source carries word timing (RenderPolicy.ActiveLyricsWord, twin of
/// activeLyricsWord in shared/utils/lyrics.ts): sung words lit, the current word filled left to right.
/// </summary>
public sealed class LyricWords
{
    private readonly LyricsWord[] words;
    private readonly TextBlock[] blocks;
    private readonly LyricGlow[] glows;
    private readonly int[] groups;
    private readonly SolidColorBrush on, off;
    private readonly LinearGradientBrush sweep = new() { StartPoint = new(0, .5), EndPoint = new(1, .5) };
    private readonly GradientStop litEdge, dimEdge;
    private readonly GradientStop? crestEdge, midEdge;
    private readonly bool enhanced;
    private bool glowEnabled;
    private int index = int.MinValue;
    private int activeGroup = int.MinValue;
    private double trailLag = -1, trailPosition, lastPosition = double.NaN;
    private long lastTick;
    public WordWrapPanel Panel { get; } = new();

    public LyricWords(
        LyricsWord[] words,
        double size,
        double lineHeight,
        global::Windows.UI.Color lit,
        global::Windows.UI.Color dim,
        bool enhanced = false,
        global::Windows.UI.Color? glowColor = null,
        bool lightBackground = false,
        bool glowEnabled = true,
        bool compact = false)
    {
        this.words = words;
        this.enhanced = enhanced;
        this.glowEnabled = glowEnabled;
        on = new(lit); off = new(dim);
        litEdge = new GradientStop { Color = lit }; dimEdge = new GradientStop { Color = dim };
        sweep.GradientStops.Add(litEdge);
        if (enhanced)
        {
            crestEdge = new GradientStop { Color = global::Windows.UI.Color.FromArgb(245, lit.R, lit.G, lit.B) };
            midEdge = new GradientStop { Color = global::Windows.UI.Color.FromArgb(148, lit.R, lit.G, lit.B) };
            sweep.GradientStops.Add(crestEdge);
            sweep.GradientStops.Add(midEdge);
        }
        sweep.GradientStops.Add(dimEdge);
        double space = size * (enhanced ? .22 : .28);
        var resolvedGlow = glowColor ?? lit;
        groups = new int[words.Length];
        int group = 0;
        for (int i = 0; i < words.Length; i++)
        {
            groups[i] = group;
            if (words[i].Text.Length > 0 && char.IsWhiteSpace(words[i].Text[^1])) group++;
        }
        blocks = new TextBlock[words.Length];
        glows = new LyricGlow[words.Length];
        for (int i = 0; i < words.Length; i++)
        {
            var word = words[i];
            var text = Ui.Text(word.Text.TrimEnd(), size, true); text.LineHeight = lineHeight; text.Foreground = off;
            var glow = new LyricGlow(text, resolvedGlow, enhanced, lightBackground, compact);
            glow.Configure(resolvedGlow, glowEnabled);
            // Syllable fragments join without a gap; a fragment that ends in whitespace keeps one.
            if (word.Text.Length > 0 && char.IsWhiteSpace(word.Text[^1])) glow.Host.Margin = new Thickness(0, 0, space, 0);
            blocks[i] = text;
            glows[i] = glow;
            Panel.Children.Add(glow.Host);
        }
        Panel.IsHitTestVisible = false;
    }

    public void SetColors(global::Windows.UI.Color lit, global::Windows.UI.Color dim, global::Windows.UI.Color? glowColor = null, bool? glowEnabled = null)
    {
        on.Color = lit;
        off.Color = dim;
        litEdge.Color = lit;
        if (crestEdge != null) crestEdge.Color = global::Windows.UI.Color.FromArgb(245, lit.R, lit.G, lit.B);
        if (midEdge != null) midEdge.Color = global::Windows.UI.Color.FromArgb(148, lit.R, lit.G, lit.B);
        dimEdge.Color = dim;
        if (glowEnabled is { } nextEnabled) this.glowEnabled = nextEnabled;
        var resolvedGlow = glowColor ?? lit;
        foreach (var g in glows) g.Configure(resolvedGlow, this.glowEnabled);
    }

    // How far behind the voice the bloom's tail sweeps: about one word's time, so fast singing keeps a short
    // trail and slow singing a long one, bounded to these seconds.
    private const double TrailMinSeconds = 0.2, TrailMaxSeconds = 0.75, TrailWords = 1.2, TrailEaseSeconds = 0.18;

    /// <summary>
    /// Playback position the bloom's tail has reached; pass it to RenderPolicy.ActiveLyricsWord for <c>trail</c>.
    /// The lag eases toward the pace of the current words and the tail never moves backwards, except on a seek.
    /// </summary>
    public double GlowTrailPosition(int current, double position)
    {
        double target = Math.Clamp(WordPace(current) * TrailWords, TrailMinSeconds, TrailMaxSeconds);
        long now = Stopwatch.GetTimestamp();
        bool jump = trailLag < 0 || double.IsNaN(lastPosition) || position < lastPosition - 0.05 || position - lastPosition > 1;
        if (jump)
        {
            trailLag = target;
            trailPosition = position - target;
        }
        else
        {
            double dt = Stopwatch.GetElapsedTime(lastTick, now).TotalSeconds;
            trailLag += (target - trailLag) * (1 - Math.Exp(-dt / TrailEaseSeconds));
            trailPosition = Math.Max(trailPosition, position - trailLag);
        }
        lastTick = now;
        lastPosition = position;
        return trailPosition;
    }

    // Mean sung length of the current and previous word, in seconds.
    private double WordPace(int current)
    {
        if (current < 0 || current >= words.Length) return TrailMaxSeconds;
        double sum = WordLength(current);
        if (current == 0) return sum;
        return (sum + WordLength(current - 1)) / 2;
    }

    private double WordLength(int i)
    {
        double start = words[i].Time;
        double end = i + 1 < words.Length ? words[i + 1].Time : double.PositiveInfinity;
        if (words[i].End is { } explicitEnd) end = Math.Min(end, explicitEnd);
        return double.IsFinite(end) && end > start ? end - start : TrailMaxSeconds;
    }
    private const float TrailFeather = 0.3f;

    /// <param name="trail">The word state at <see cref="GlowTrailPosition"/>; the bloom fades out behind it,
    /// so it never lingers on sung words or through an instrumental. Null keeps sung words lit.</param>
    public void Update(int current, double progress, bool animate = true, bool? glow = null, (int Index, double Progress)? trail = null)
    {
        bool wantGlow = (glow ?? glowEnabled) && glowEnabled;
        bool motion = animate && WindowsIntegration.AnimationsEnabled;
        if (current != index)
        {
            index = current;
            for (int i = 0; i < blocks.Length; i++) blocks[i].Foreground = i < current ? on : i == current ? sweep : off;
        }
        double lead;
        float leadFeather;
        if (enhanced)
        {
            double center = motion ? -0.12 + progress * 1.24 : 1.24;
            litEdge.Offset = Math.Clamp(center - .12, 0, 1);
            crestEdge!.Offset = Math.Clamp(center - .02, 0, 1);
            midEdge!.Offset = Math.Clamp(center + .06, 0, 1);
            dimEdge.Offset = Math.Clamp(center + .12, 0, 1);
            lead = center; leadFeather = .10f;

            bool liftActive = animate && MotionUi.RichMotion;
            int nextGroup = liftActive && current >= 0 && current < groups.Length ? groups[current] : int.MinValue;
            if (nextGroup != activeGroup)
            {
                int previousGroup = activeGroup;
                activeGroup = nextGroup;
                for (int i = 0; i < blocks.Length; i++)
                {
                    if (groups[i] == nextGroup) SetWordLift(glows[i].Host, -2.5f, animate: true);
                    else if (groups[i] == previousGroup) SetWordLift(glows[i].Host, 0f, animate: liftActive);
                }
            }
        }
        else
        {
            double fill = motion ? progress : 1.2;
            litEdge.Offset = Math.Clamp(fill - .06, 0, 1); dimEdge.Offset = Math.Clamp(fill + .06, 0, 1);
            lead = fill; leadFeather = .06f;
        }
        PaintGlow(current, (float)lead, leadFeather, wantGlow, motion ? trail : null, animate && MotionUi.RichMotion);
    }

    // The bloom is a window that opens with the fill (lead) and closes about one word later (tail), word by word.
    private void PaintGlow(int current, float lead, float leadFeather, bool wantGlow, (int Index, double Progress)? trail, bool fade)
    {
        int currentGroup = current >= 0 && current < groups.Length ? groups[current] : int.MinValue;
        for (int i = 0; i < glows.Length; i++)
        {
            if (!wantGlow || i > current) { glows[i].SetLevel(LyricGlowLevel.None, fade); continue; }
            float? wordLead = i == current ? lead : null;
            float? wordTail = null;
            if (trail is { Index: >= 0 } t)
            {
                if (i < t.Index || (i == t.Index && t.Progress >= 1)) { glows[i].SetLevel(LyricGlowLevel.None, fade); continue; }
                if (i == t.Index) wordTail = (float)(-TrailFeather + t.Progress * (1 + 2 * TrailFeather));
            }
            if (wordLead is { } l && wordTail is { } tail && tail >= l) { glows[i].SetLevel(LyricGlowLevel.None, fade); continue; }
            glows[i].SetReveal(wordLead, wordTail, leadFeather, TrailFeather);
            // With a trail every word in the window shares one strength, so word changes cause no opacity steps.
            var level = trail != null || i == current || groups[i] == currentGroup ? LyricGlowLevel.Peak : LyricGlowLevel.Soft;
            glows[i].SetLevel(level, fade);
        }
    }

    private static void SetWordLift(FrameworkElement element, float offsetY, bool animate)
    {
        if (!animate)
        {
            if (MotionUi.GetAttachment(element) is { Visual: { } existing })
            {
                existing.StopAnimation("Translation.Y");
                existing.Properties.InsertVector3("Translation", Vector3.Zero);
            }
            return;
        }
        var att = MotionUi.GetOrCreate(element);
        var visual = MotionUi.EnsureVisual(element, att, translation: true);
        using var spring = MotionTokens.SpringGentleScalar(visual.Compositor, offsetY);
        visual.StartAnimation("Translation.Y", spring);
    }
}
