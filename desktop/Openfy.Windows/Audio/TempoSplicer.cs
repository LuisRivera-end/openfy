namespace Openfy.Windows.Audio;

/// <summary>
/// Finds where to splice a song so its tempo changes and its pitch does not (WSOLA family). The deck plays the
/// recording untouched and, once the audio is <see cref="MinDriftSeconds"/> away from the clock, jumps to the nearby
/// point whose wave looks most alike, never skipping or repeating a hit. Runs on the audio thread: no locks, no allocations.
/// </summary>
internal sealed class TempoSplicer
{
    /// <summary>Distance between audio and clock that asks for a splice.</summary>
    public const double MinDriftSeconds = 0.006;
    /// <summary>Largest distance: from here the splice no longer waits for a better place.</summary>
    public const double MaxDriftSeconds = 0.012;
    public const double FadeSeconds = 0.010;
    /// <summary>A jump can span one period of a 42 Hz bass.</summary>
    private const double MaxJumpSeconds = 0.024;
    private const double CompareSeconds = 0.016;
    private const double AttackBlockSeconds = 0.002;
    private const int AttackHistoryBlocks = 6;
    /// <summary>Energy over the previous 12 ms that counts as a hit.</summary>
    private const double AttackRatio = 4;
    private const double GoodSimilarity = 0.8;

    private readonly int maxJump, compare, fade, stride, attackBlock;
    private readonly double maxDrift;
    private readonly float[] mono;
    private readonly double[] blocks;

    public TempoSplicer(int sampleRate)
    {
        MinDriftFrames = MinDriftSeconds * sampleRate;
        maxDrift = MaxDriftSeconds * sampleRate;
        maxJump = (int)(MaxJumpSeconds * sampleRate);
        compare = (int)(CompareSeconds * sampleRate);
        fade = (int)Math.Ceiling(FadeSeconds * sampleRate);
        attackBlock = Math.Max(1, (int)(AttackBlockSeconds * sampleRate));
        stride = Math.Max(1, sampleRate / 12000);
        HistoryFrames = maxJump + AttackHistoryBlocks * attackBlock + 4;
        LookAheadFrames = maxJump + compare + 8;
        mono = new float[HistoryFrames + LookAheadFrames];
        blocks = new double[mono.Length / attackBlock + 1];
    }

    public double MinDriftFrames { get; }
    /// <summary>Frames the deck keeps behind the read position.</summary>
    public int HistoryFrames { get; }
    /// <summary>Frames the deck needs ahead of it.</summary>
    public int LookAheadFrames { get; }

    /// <summary>Frames to jump (forwards when the audio is behind the clock), or 0 to keep waiting.</summary>
    public int Find(float[] left, float[] right, int mask, long read, long oldest, long end, double drift, out double similarity)
    {
        similarity = 1;
        // Without the whole neighbourhood (end of the song, slow network) the audio simply goes on.
        if (end < read + LookAheadFrames) return 0;
        int history = (int)Math.Min(HistoryFrames, read - oldest);
        int length = history + LookAheadFrames;
        for (int i = 0; i < length; i++)
        {
            int slot = (int)((read - history + i) & mask);
            mono[i] = left[slot] + right[slot];
        }

        int direction = drift > 0 ? 1 : -1;
        double distance = Math.Abs(drift);
        bool forced = distance >= maxDrift;
        int from = Math.Max(attackBlock, (int)(distance - MinDriftFrames / 3));
        int to = Math.Min(maxJump, (int)(distance + maxDrift));
        if (direction < 0) to = Math.Min(to, history);
        int clear = Math.Min(to, ClearSpan(history, length, direction));
        if (clear >= from) to = clear;
        else if (!forced) return 0;
        if (to < from) return 0;

        int best = Search(history, from, to, stride, direction, distance, stride, out _);
        best = Search(history, Math.Max(from, best - stride), Math.Min(to, best + stride), 1, direction, distance, 1, out similarity);
        if (similarity < GoodSimilarity && !forced) return 0;
        similarity = Math.Clamp(similarity, 0, 1);
        return best * direction;
    }

    /// <summary>Longest jump that neither skips nor repeats a hit, nor lands the crossfade on one.</summary>
    private int ClearSpan(int origin, int length, int direction)
    {
        int count = length / attackBlock;
        for (int b = 0; b < count; b++)
        {
            double energy = 0;
            for (int i = b * attackBlock; i < (b + 1) * attackBlock; i += stride) energy += mono[i] * (double)mono[i];
            blocks[b] = energy;
        }
        int nearest = maxJump;
        double floor = 1e-7 * attackBlock / stride;
        for (int b = 1; b < count; b++)
        {
            int back = Math.Min(b, AttackHistoryBlocks);
            double before = 0;
            for (int k = 1; k <= back; k++) before += blocks[b - k];
            if (blocks[b] <= floor || blocks[b] <= AttackRatio * before / back) continue;
            int start = b * attackBlock - origin, stop = start + attackBlock;
            if (direction > 0)
            {
                // Everything from here to the end of the crossfade at the destination.
                if (stop > 0) nearest = Math.Min(nearest, start - fade);
            }
            else
            {
                if (stop > 0 && start < fade) return 0;
                if (stop <= 0) nearest = Math.Min(nearest, -stop);
            }
        }
        return nearest;
    }

    private int Search(int origin, int from, int to, int step, int direction, double distance, int sampleStep, out double similarity)
    {
        double reference = 0;
        for (int i = 0; i < compare; i += sampleStep) reference += mono[origin + i] * (double)mono[origin + i];
        int best = from;
        double bestScore = double.NegativeInfinity;
        similarity = 0;
        for (int jump = from; jump <= to; jump += step)
        {
            int at = origin + jump * direction;
            double dot = 0, energy = 0;
            for (int i = 0; i < compare; i += sampleStep)
            {
                double value = mono[at + i];
                dot += value * mono[origin + i];
                energy += value * value;
            }
            // Silence matches silence.
            double alike = energy + reference < 1e-9 ? 1 : dot / Math.Sqrt(energy * reference + 1e-18);
            // Between equals, the one that leaves the audio closer to the clock.
            double score = alike - 0.02 * Math.Abs(distance - jump) / maxDrift;
            if (score <= bestScore) continue;
            bestScore = score;
            best = jump;
            similarity = alike;
        }
        return best;
    }
}
