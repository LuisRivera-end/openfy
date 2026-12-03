namespace Openfy.Core;

public static class CollectionQueue
{
    /// <summary>Shuffle every occurrence, including the first, without changing the source collection.</summary>
    public static T[] Mix<T>(IEnumerable<T> source, Random? random = null)
    {
        var result = source.ToArray();
        random ??= Random.Shared;
        for (int i = result.Length - 1; i > 0; i--) {
            int j = random.Next(i + 1);
            (result[i], result[j]) = (result[j], result[i]);
        }
        return result;
    }

    /// <summary>
    /// Orders <paramref name="items"/> using Smart Shuffle harmonic/BPM compatibility chaining
    /// (matching shared/utils/queue.ts).
    /// </summary>
    public static T[] SmartMix<T>(
        IReadOnlyList<T> items,
        Func<T, TrackMixAnalysis?> analysisFor,
        TrackMixAnalysis? seedAnchor = null,
        Func<double>? nextDouble = null,
        bool? hasAnchor = null)
    {
        ArgumentNullException.ThrowIfNull(items);
        ArgumentNullException.ThrowIfNull(analysisFor);
        if (items.Count == 0) return [];
        if (items.Count == 1) return [items[0]];

        var random = nextDouble ?? (() => Random.Shared.NextDouble());
        var pool = new List<(T Item, int SourceIndex)>(items.Count);
        for (int i = 0; i < items.Count; i++) pool.Add((items[i], i));
        FisherYates(pool, random);

        var ordered = new List<T>(items.Count);
        bool anchored = hasAnchor ?? seedAnchor != null;
        TrackMixAnalysis? anchorAnalysis = seedAnchor;
        if (!anchored)
        {
            int firstIdx = Math.Min(pool.Count - 1, (int)Math.Floor(RandUnit(random) * pool.Count));
            var first = pool[firstIdx];
            pool.RemoveAt(firstIdx);
            ordered.Add(first.Item);
            anchorAnalysis = analysisFor(first.Item);
        }

        ChainSmart(pool, anchorAnalysis, startStep: 0, analysisFor, random, ordered);
        return ordered.ToArray();
    }

    /// <summary>
    /// Produces the next Smart Shuffle round chained from <c>items[^1]</c>, excluding
    /// <c>items[^1]</c> (and any item with the same non-null id) from slot 0 when possible.
    /// </summary>
    public static T[] SmartNextRound<T>(
        IReadOnlyList<T> items,
        Func<T, string?> idFor,
        Func<T, TrackMixAnalysis?> analysisFor,
        Func<double>? nextDouble = null)
    {
        ArgumentNullException.ThrowIfNull(items);
        ArgumentNullException.ThrowIfNull(idFor);
        ArgumentNullException.ThrowIfNull(analysisFor);
        if (items.Count == 0) return [];
        if (items.Count == 1) return [items[0]];

        var random = nextDouble ?? (() => Random.Shared.NextDouble());
        int lastIndex = items.Count - 1;
        T last = items[lastIndex];
        string? lastId = idFor(last);

        var pool = new List<(T Item, int SourceIndex)>(items.Count);
        for (int i = 0; i < items.Count; i++) pool.Add((items[i], i));
        FisherYates(pool, random);

        var firstCandidates = new List<(T Item, int SourceIndex)>(items.Count - 1);
        for (int i = 0; i < pool.Count; i++)
        {
            var candidate = pool[i];
            if (candidate.SourceIndex == lastIndex) continue;
            if (lastId != null && string.Equals(idFor(candidate.Item), lastId, StringComparison.Ordinal)) continue;
            firstCandidates.Add(candidate);
        }
        if (firstCandidates.Count == 0)
        {
            for (int i = 0; i < pool.Count; i++)
            {
                var candidate = pool[i];
                if (candidate.SourceIndex != lastIndex) firstCandidates.Add(candidate);
            }
        }

        var first = PickSmartCandidate(firstCandidates, analysisFor(last), step: 0, analysisFor, random);
        for (int i = 0; i < pool.Count; i++)
        {
            if (pool[i].SourceIndex == first.SourceIndex)
            {
                pool.RemoveAt(i);
                break;
            }
        }

        var ordered = new List<T>(items.Count) { first.Item };
        ChainSmart(pool, analysisFor(first.Item), startStep: 1, analysisFor, random, ordered);
        return ordered.ToArray();
    }

    private static double RandUnit(Func<double> random)
    {
        double value = random();
        if (!double.IsFinite(value) || value < 0.0) return 0.0;
        return value >= 1.0 ? 1.0 - 1e-12 : value;
    }

    private static void FisherYates<T>(List<T> items, Func<double> random)
    {
        for (int i = items.Count - 1; i > 0; i--)
        {
            int j = (int)Math.Floor(RandUnit(random) * (i + 1));
            (items[i], items[j]) = (items[j], items[i]);
        }
    }

    private static (T Item, int SourceIndex) PickSmartCandidate<T>(
        IReadOnlyList<(T Item, int SourceIndex)> pool,
        TrackMixAnalysis? anchorAnalysis,
        int step,
        Func<T, TrackMixAnalysis?> analysisFor,
        Func<double> random)
    {
        var scored = new List<((T Item, int SourceIndex) Entry, double Score)>(pool.Count);
        for (int i = 0; i < pool.Count; i++)
        {
            var entry = pool[i];
            scored.Add((entry, MixAnalysis.TrackCompatibilityScore(anchorAnalysis, analysisFor(entry.Item))));
        }
        var ordered = scored.OrderByDescending(item => item.Score).ToList();

        // Every 5th step widens the candidate pool so Smart Shuffle can jump energy/keys instead of looping in a tight cluster.
        int k = step > 0 && step % 5 == 0 ? ordered.Count : Math.Min(ordered.Count, 6);
        double totalWeight = 0.0;
        double[] weights = new double[k];
        for (int i = 0; i < k; i++)
        {
            double s = ordered[i].Score;
            double w = s * s + 0.05;
            weights[i] = w;
            totalWeight += w;
        }

        double threshold = RandUnit(random) * totalWeight;
        for (int i = 0; i < k; i++)
        {
            threshold -= weights[i];
            if (threshold <= 0.0) return ordered[i].Entry;
        }
        return ordered[k - 1].Entry;
    }

    private static void ChainSmart<T>(
        List<(T Item, int SourceIndex)> pool,
        TrackMixAnalysis? initialAnchorAnalysis,
        int startStep,
        Func<T, TrackMixAnalysis?> analysisFor,
        Func<double> random,
        List<T> ordered)
    {
        TrackMixAnalysis? anchorAnalysis = initialAnchorAnalysis;
        int step = startStep;
        while (pool.Count > 0)
        {
            var chosen = PickSmartCandidate(pool, anchorAnalysis, step, analysisFor, random);
            for (int i = 0; i < pool.Count; i++)
            {
                if (pool[i].SourceIndex == chosen.SourceIndex)
                {
                    pool.RemoveAt(i);
                    break;
                }
            }
            ordered.Add(chosen.Item);
            anchorAnalysis = analysisFor(chosen.Item);
            step++;
        }
    }
}
