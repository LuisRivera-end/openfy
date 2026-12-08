namespace Openfy.Core;

/// <summary>
/// Shared continuous video-scroll rules (YouTube-style fullscreen scroll).
/// The scroll-contract members are the native twin of shared/utils/video-scroll.ts,
/// pinned by tests/fixtures/video-scroll-contract.json; queue signature, reuse planning,
/// and incremental realization helpers are native-only.
/// </summary>
public static class VideoScroll
{
    /// <summary>Fraction of the viewport height scrolled before the queue section counts as revealed.</summary>
    public const double RevealThresholdRatio = 0.08;

    /// <summary>Minimum scroll offset in pixels before the queue section counts as revealed.</summary>
    public const int RevealMinPx = 24;

    /// <summary>Fraction of the viewport height targeted when toggling the queue open from fullscreen video.</summary>
    public const double RevealTargetRatio = 0.62;

    /// <summary>Minimum container width in pixels for a 2-column 16:9 video queue grid.</summary>
    public const int TwoColumnMinWidth = 520;

    /// <summary>Minimum container width in pixels for a 3-column 16:9 video queue grid.</summary>
    public const int ThreeColumnMinWidth = 900;

    /// <summary>Native-only batch size for incremental realization of Big Picture video queue cards.</summary>
    public const int QueueBatchSize = 24;

    /// <summary>Native-only bottom proximity threshold (in viewport heights) that triggers realizing the next queue batch.</summary>
    public const double QueuePrefetchViewports = 1.5;

    /// <summary>
    /// Native-only result of planning an incremental reuse update for the video queue grid
    /// using occurrence-disambiguated slot keys.
    /// </summary>
    public sealed record QueueReusePlan(
        IReadOnlyList<string> OrderedKeys,
        IReadOnlyList<string> KeptKeys,
        IReadOnlyList<string> AddedKeys,
        IReadOnlyList<string> RemovedKeys);

    /// <summary>Normalized scroll progress through the fullscreen hero viewport in [0, 1].</summary>
    public static double Progress(double scrollOffset, double viewportHeight)
    {
        if (!double.IsFinite(scrollOffset) || !double.IsFinite(viewportHeight) || viewportHeight <= 0 || scrollOffset <= 0)
            return 0;
        double ratio = scrollOffset / viewportHeight;
        return ratio >= 1 ? 1 : ratio;
    }

    /// <summary>Minimum scroll offset before the queue section is considered revealed.</summary>
    public static int RevealThreshold(double viewportHeight)
    {
        if (!double.IsFinite(viewportHeight) || viewportHeight <= 0)
            return RevealMinPx;
        return Math.Max(RevealMinPx, (int)Math.Round(viewportHeight * RevealThresholdRatio, MidpointRounding.AwayFromZero));
    }

    /// <summary>True once the user has scrolled far enough down to reveal the video queue below the hero.</summary>
    public static bool IsRevealed(double scrollOffset, double viewportHeight)
    {
        if (!double.IsFinite(scrollOffset) || scrollOffset <= 0)
            return false;
        return scrollOffset >= RevealThreshold(viewportHeight);
    }

    /// <summary>Target scroll offset when clicking the chevron or queue button from fullscreen video.</summary>
    public static int RevealOffset(double viewportHeight)
    {
        if (!double.IsFinite(viewportHeight) || viewportHeight <= 0)
            return 0;
        return (int)Math.Round(viewportHeight * RevealTargetRatio, MidpointRounding.AwayFromZero);
    }

    /// <summary>Target scroll offset when toggling the queue button or chevron: reveals queue or returns to top.</summary>
    public static int ToggleTarget(double scrollOffset, double viewportHeight) =>
        IsRevealed(scrollOffset, viewportHeight) ? 0 : RevealOffset(viewportHeight);

    /// <summary>Responsive 16:9 video queue grid column count for a given container width (px or dp).</summary>
    public static int GridColumns(double containerWidth)
    {
        if (!double.IsFinite(containerWidth) || containerWidth < TwoColumnMinWidth)
            return 1;
        if (containerWidth < ThreeColumnMinWidth)
            return 2;
        return 3;
    }

    /// <summary>
    /// Native-only helper (no TypeScript twin). Builds an unambiguous signature for the video queue grid
    /// column count and serialized row keys so UI updates only run when layout columns or realized row inputs change.
    /// </summary>
    public static string QueueSignature(int columns, IEnumerable<string> rowKeys)
    {
        ArgumentNullException.ThrowIfNull(rowKeys);
        var keys = rowKeys as IReadOnlyList<string> ?? rowKeys.ToList();
        var sb = new System.Text.StringBuilder();
        sb.Append(columns).Append('\u001f').Append(keys.Count);
        foreach (string? key in keys)
        {
            string value = key ?? string.Empty;
            sb.Append('\u001f').Append(value.Length).Append(':').Append(value);
        }
        return sb.ToString();
    }

    /// <summary>
    /// Native-only helper (no TypeScript twin). Computes the number of queue cards to realize for a queue
    /// of length <paramref name="totalCount"/>, preserving at least <paramref name="currentRealized"/>
    /// (and at least one batch of <paramref name="batchSize"/> when non-empty), capped by <paramref name="totalCount"/>.
    /// </summary>
    public static int TargetRealizedCount(int totalCount, int currentRealized, int batchSize = QueueBatchSize)
    {
        if (totalCount <= 0) return 0;
        int minBatch = Math.Max(1, batchSize);
        int desired = Math.Max(minBatch, currentRealized);
        return Math.Min(totalCount, desired);
    }

    /// <summary>
    /// Native-only helper (no TypeScript twin). Returns true when the scroll offset is past the top
    /// and within <paramref name="prefetchViewports"/> viewport heights of the bottom of the scrollable area.
    /// </summary>
    public static bool ShouldRealizeMore(
        double verticalOffset,
        double scrollableHeight,
        double viewportHeight,
        double prefetchViewports = QueuePrefetchViewports)
    {
        if (!double.IsFinite(verticalOffset)
            || !double.IsFinite(scrollableHeight)
            || !double.IsFinite(viewportHeight)
            || !double.IsFinite(prefetchViewports)
            || viewportHeight <= 0
            || scrollableHeight <= 0
            || verticalOffset <= 0
            || prefetchViewports < 0)
        {
            return false;
        }

        return scrollableHeight - verticalOffset <= viewportHeight * prefetchViewports;
    }

    /// <summary>
    /// Native-only helper (no TypeScript twin). Disambiguates duplicate raw row keys using a per-key
    /// occurrence counter so identical rows never collide in the live card dictionary.
    /// </summary>
    public static IReadOnlyList<string> DisambiguateQueueKeys(IEnumerable<string> rawKeys)
    {
        ArgumentNullException.ThrowIfNull(rawKeys);
        var list = rawKeys as IReadOnlyList<string> ?? rawKeys.ToList();
        if (list.Count == 0) return Array.Empty<string>();

        var counts = new Dictionary<string, int>(list.Count, StringComparer.Ordinal);
        var result = new string[list.Count];
        for (int i = 0; i < list.Count; i++)
        {
            string raw = list[i] ?? string.Empty;
            counts.TryGetValue(raw, out int occurrence);
            counts[raw] = occurrence + 1;
            result[i] = string.Concat(occurrence, "\u001f", raw);
        }
        return result;
    }

    /// <summary>
    /// Native-only helper (no TypeScript twin). Plans an incremental reuse update from the currently
    /// live disambiguated keys to the next ordered raw row keys, reporting kept, added, and removed slot keys.
    /// </summary>
    public static QueueReusePlan PlanQueueReuse(
        IEnumerable<string> existingDisambiguatedKeys,
        IEnumerable<string> nextRawKeys)
    {
        ArgumentNullException.ThrowIfNull(existingDisambiguatedKeys);
        ArgumentNullException.ThrowIfNull(nextRawKeys);

        var existing = new HashSet<string>(StringComparer.Ordinal);
        var existingOrdered = new List<string>();
        foreach (string? key in existingDisambiguatedKeys)
        {
            string value = key ?? string.Empty;
            if (existing.Add(value))
                existingOrdered.Add(value);
        }

        var orderedNext = DisambiguateQueueKeys(nextRawKeys);
        var nextSet = new HashSet<string>(orderedNext, StringComparer.Ordinal);
        var kept = new List<string>();
        var added = new List<string>();

        foreach (string slotKey in orderedNext)
        {
            if (existing.Contains(slotKey))
                kept.Add(slotKey);
            else
                added.Add(slotKey);
        }

        var removed = new List<string>();
        foreach (string oldKey in existingOrdered)
        {
            if (!nextSet.Contains(oldKey))
                removed.Add(oldKey);
        }

        return new QueueReusePlan(orderedNext, kept, added, removed);
    }
}
