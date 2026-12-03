package app.openfy.android.playback

import kotlin.math.floor
import kotlin.math.min
import kotlin.random.Random

/**
 * Pure 3-state Shuffle (`Off`, `Shuffle`, `Smart`) and repeat-all rollover ordering,
 * matching shared/utils/queue.ts and Openfy.Core/CollectionQueue.cs.
 */
object SmartQueue {
    const val REPEAT_SHUFFLE_RECOVERY_MATCHES = 5

    private data class IndexedEntry<T>(val item: T, val sourceIndex: Int)
    private data class ScoredEntry<T>(val entry: IndexedEntry<T>, val score: Double)

    private fun randUnit(random: () -> Double): Double {
        val value = random()
        if (!value.isFinite() || value < 0.0) return 0.0
        return if (value >= 1.0) 1.0 - 1e-12 else value
    }

    private fun <T> fisherYates(items: MutableList<T>, random: () -> Double) {
        for (i in items.size - 1 downTo 1) {
            val j = floor(randUnit(random) * (i + 1)).toInt().coerceIn(0, i)
            val tmp = items[i]
            items[i] = items[j]
            items[j] = tmp
        }
    }

    private fun <T> pickSmartCandidate(
        pool: List<IndexedEntry<T>>,
        anchorAnalysis: TrackMixAnalysis?,
        step: Int,
        analysisFor: (T) -> TrackMixAnalysis?,
        random: () -> Double,
    ): IndexedEntry<T> {
        val scored = pool
            .map { entry -> ScoredEntry(entry, trackCompatibilityScore(anchorAnalysis, analysisFor(entry.item))) }
            .sortedByDescending { it.score }

        // Every 5th step widens the candidate pool so Smart Shuffle can jump energy/keys instead of looping in a tight cluster.
        val k = if (step > 0 && step % 5 == 0) scored.size else min(scored.size, 6)
        val weights = DoubleArray(k)
        var totalWeight = 0.0
        for (i in 0 until k) {
            val s = scored[i].score
            val w = s * s + 0.05
            weights[i] = w
            totalWeight += w
        }

        var threshold = randUnit(random) * totalWeight
        for (i in 0 until k) {
            threshold -= weights[i]
            if (threshold <= 0.0) return scored[i].entry
        }
        return scored[k - 1].entry
    }

    private fun <T> chainSmart(
        pool: MutableList<IndexedEntry<T>>,
        initialAnchorAnalysis: TrackMixAnalysis?,
        startStep: Int,
        analysisFor: (T) -> TrackMixAnalysis?,
        random: () -> Double,
    ): List<T> {
        val ordered = ArrayList<T>(pool.size)
        var anchorAnalysis = initialAnchorAnalysis
        var step = startStep
        while (pool.isNotEmpty()) {
            val chosen = pickSmartCandidate(pool, anchorAnalysis, step, analysisFor, random)
            val idx = pool.indexOfFirst { it.sourceIndex == chosen.sourceIndex }
            if (idx >= 0) pool.removeAt(idx)
            ordered.add(chosen.item)
            anchorAnalysis = analysisFor(chosen.item)
            step++
        }
        return ordered
    }

    /**
     * Reorders queue entries strictly after [index] according to [mode], keeping entries[0..index] untouched.
     * - [ShuffleMode.Off]: restores [originalOrder] (matched via [entryKeyOf]).
     * - [ShuffleMode.Shuffle]: Fisher-Yates shuffle of pending items.
     * - [ShuffleMode.Smart]: chained harmonic/BPM weighted selection anchored on entries[index] (or [seedAnchor]),
     *   or picking a random starting item when [hasAnchor] is false.
     */
    fun <T> orderPending(
        entries: List<T>,
        index: Int,
        originalOrder: List<String>,
        mode: ShuffleMode,
        entryKeyOf: (T) -> String = { it.toString() },
        analysisFor: (T) -> TrackMixAnalysis? = { null },
        seedAnchor: TrackMixAnalysis? = null,
        hasAnchor: Boolean? = null,
        random: () -> Double = { Random.nextDouble() },
    ): List<T> {
        val split = maxOf(0, min(entries.size, index + 1))
        val prefix = entries.subList(0, split)
        val remaining = entries.subList(split, entries.size)

        if (mode == ShuffleMode.Off) {
            val rankQueues = HashMap<String, ArrayDeque<Int>>(originalOrder.size)
            for (i in originalOrder.indices) {
                rankQueues.getOrPut(originalOrder[i]) { ArrayDeque() }.addLast(i)
            }
            for (p in prefix) {
                val queue = rankQueues[entryKeyOf(p)]
                if (queue != null && queue.size > 1) {
                    queue.removeFirst()
                }
            }
            val keyed = remaining.map { item ->
                val rank = rankQueues[entryKeyOf(item)]?.removeFirstOrNull() ?: Int.MAX_VALUE
                item to rank
            }
            val restored = keyed.sortedBy { it.second }.map { it.first }
            return ArrayList<T>(entries.size).apply {
                addAll(prefix)
                addAll(restored)
            }
        }

        if (remaining.size <= 1) return entries.toList()

        if (mode == ShuffleMode.Shuffle) {
            val shuffled = remaining.toMutableList()
            fisherYates(shuffled, random)
            return ArrayList<T>(entries.size).apply {
                addAll(prefix)
                addAll(shuffled)
            }
        }

        val pool = remaining.mapIndexed { i, item -> IndexedEntry(item, i) }.toMutableList()
        fisherYates(pool, random)

        val anchored = hasAnchor ?: (index in entries.indices || seedAnchor != null)
        if (anchored) {
            val anchorAnalysis = if (index in entries.indices) analysisFor(entries[index]) else seedAnchor
            val chained = chainSmart(pool, anchorAnalysis, startStep = 0, analysisFor, random)
            return ArrayList<T>(entries.size).apply {
                addAll(prefix)
                addAll(chained)
            }
        }

        val firstIdx = min(pool.size - 1, floor(randUnit(random) * pool.size).toInt())
        val first = pool.removeAt(firstIdx)
        val chained = chainSmart(pool, analysisFor(first.item), startStep = 0, analysisFor, random)
        return ArrayList<T>(entries.size).apply {
            addAll(prefix)
            add(first.item)
            addAll(chained)
        }
    }

    /**
     * Generates the next full queue round when wrapping `REPEAT_MODE_ALL` with shuffle/smart shuffle active,
     * avoiding repeating `entries.last()` at slot 0 whenever another distinct track exists.
     */
    fun <T> mixNextRound(
        entries: List<T>,
        mode: ShuffleMode = ShuffleMode.Shuffle,
        entryKeyOf: (T) -> String = { it.toString() },
        analysisFor: (T) -> TrackMixAnalysis? = { null },
        random: () -> Double = { Random.nextDouble() },
    ): List<T> {
        if (entries.size <= 1) return entries.toList()

        if (mode == ShuffleMode.Smart) {
            val lastIdx = entries.lastIndex
            val last = entries[lastIdx]
            val lastKey = entryKeyOf(last)
            val pool = entries.mapIndexed { i, item -> IndexedEntry(item, i) }.toMutableList()
            fisherYates(pool, random)

            var firstCandidates = pool.filter { it.sourceIndex != lastIdx && entryKeyOf(it.item) != lastKey }
            if (firstCandidates.isEmpty()) firstCandidates = pool.filter { it.sourceIndex != lastIdx }
            if (firstCandidates.isEmpty()) firstCandidates = pool

            val first = pickSmartCandidate(firstCandidates, analysisFor(last), step = 0, analysisFor, random)
            val idx = pool.indexOfFirst { it.sourceIndex == first.sourceIndex }
            if (idx >= 0) pool.removeAt(idx)
            return ArrayList<T>(entries.size).apply {
                add(first.item)
                addAll(chainSmart(pool, analysisFor(first.item), startStep = 1, analysisFor, random))
            }
        }

        val mixed = orderPending(
            entries = entries,
            index = -1,
            originalOrder = emptyList(),
            mode = ShuffleMode.Shuffle,
            entryKeyOf = entryKeyOf,
            analysisFor = analysisFor,
            random = random,
        ).toMutableList()
        val lastKey = entryKeyOf(entries.last())
        if (mixed.size > 1 && entryKeyOf(mixed[0]) == lastKey) {
            val other = (1 + floor(randUnit(random) * (mixed.size - 1)).toInt()).coerceIn(1, mixed.lastIndex)
            val tmp = mixed[0]
            mixed[0] = mixed[other]
            mixed[other] = tmp
        }
        return mixed
    }
}
