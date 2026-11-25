package app.openfy.android.lyrics

import kotlinx.serialization.Serializable
import org.snakeyaml.engine.v2.api.lowlevel.Compose
import org.snakeyaml.engine.v2.api.LoadSettings
import org.snakeyaml.engine.v2.constructor.StandardConstructor
import org.snakeyaml.engine.v2.nodes.MappingNode
import org.snakeyaml.engine.v2.nodes.Node
import org.snakeyaml.engine.v2.nodes.SequenceNode
import org.snakeyaml.engine.v2.nodes.Tag
import java.util.IdentityHashMap
import java.util.Optional

const val LYRICS_FORMAT = 3
const val MAX_LYRICSFILE_LENGTH = 1_000_000

@Serializable
data class LyricsWord(val time: Double, val text: String, val end: Double? = null)

@Serializable
data class LyricsLine(val time: Double, val text: String, val words: List<LyricsWord> = emptyList(), val end: Double? = null)

data class ParsedLyricsfile(
    val lines: List<LyricsLine>,
    val plainText: String,
    val instrumental: Boolean,
    val format: Int = LYRICS_FORMAT
)

private val whitespaceRun = Regex("\\s+")

/**
 * Builds a line from timed fragments. Whitespace-only fragments join the previous word, a trailing empty
 * fragment becomes the explicit end, and outer whitespace is trimmed so the words concatenate to the text.
 */
internal fun wordLine(fragments: List<LyricsWord>, lineTime: Double? = null, explicitEnd: Double? = null): LyricsLine? {
    val words = mutableListOf<LyricsWord>()
    var end: Double? = null
    fragments.forEachIndexed { index, fragment ->
        if (fragment.text.isBlank()) {
            if (index == fragments.lastIndex && fragment.text.isEmpty()) {
                end = fragment.time
            } else if (words.isNotEmpty()) {
                val previous = words.removeAt(words.lastIndex)
                words.add(previous.copy(text = previous.text + fragment.text))
            }
            return@forEachIndexed
        }
        val time = fragment.time.coerceAtLeast(0.0)
        val wordEnd = fragment.end?.takeIf { it.isFinite() && it >= time }
        words.add(LyricsWord(time, fragment.text, wordEnd))
    }
    if (words.isEmpty()) return null
    words[0] = words[0].copy(text = words[0].text.trimStart())
    words[words.lastIndex] = words.last().copy(text = words.last().text.trimEnd())
    val resolvedStart = (lineTime ?: words[0].time).coerceAtLeast(0.0)
    val text = words.joinToString("") { it.text }
    val resolvedEnd = (explicitEnd ?: end)?.takeIf { it.isFinite() && it >= words.last().time }
    return LyricsLine(resolvedStart, text, words, resolvedEnd)
}

private fun validWords(line: LyricsLine, next: Double?, allowLineEndOverlap: Boolean): LyricsLine {
    val words = line.words
    if (words.isEmpty()) return line
    if (words[0].time < line.time - 0.5) return line.copy(words = emptyList(), end = null)
    for (i in 1 until words.size) {
        if (words[i].time < words[i - 1].time) return line.copy(words = emptyList(), end = null)
    }
    val cleanedLineEnd = line.end?.takeIf { it >= words.last().time }
    val cleanedWords = words.map { word ->
        if (word.end != null && word.end < word.time) word.copy(end = null) else word
    }
    val valid = if (allowLineEndOverlap) {
        val upper = cleanedLineEnd ?: next
        upper == null || cleanedWords.last().time <= upper + 0.5
    } else {
        val last = cleanedLineEnd ?: cleanedWords.last().time
        next == null || last <= next + 0.5
    }
    return if (valid) line.copy(words = cleanedWords, end = cleanedLineEnd) else line.copy(words = emptyList(), end = null)
}

/** Drops per-word timing that decreases or runs past its line boundary. Lines must be sorted. */
internal fun checkWordTiming(lines: List<LyricsLine>, allowLineEndOverlap: Boolean = false): List<LyricsLine> =
    lines.mapIndexed { index, line ->
        if (line.words.isEmpty()) {
            line
        } else {
            val next = lines.drop(index + 1).firstOrNull { it.time > line.time }?.time
            validWords(line, next, allowLineEndOverlap)
        }
    }

/**
 * Twin of `activeLyricsWord` in `shared/utils/lyrics.ts` and `RenderPolicy.ActiveLyricsWord` in `Openfy.Core`.
 * Returns `(wordIndex, progress)` (`-1 to 0f` before the first word), or `null` when the line has no word timing.
 */
fun activeLyricsWord(line: LyricsLine?, nextTime: Double?, position: Double): Pair<Int, Float>? {
    val words = line?.words
    if (words.isNullOrEmpty()) return null
    if (position < words[0].time) return -1 to 0f
    var low = 0
    var high = words.lastIndex
    var found = 0
    while (low <= high) {
        val middle = (low + high) ushr 1
        if (words[middle].time <= position) {
            found = middle
            low = middle + 1
        } else {
            high = middle - 1
        }
    }
    val start = words[found].time
    val nextStart = words.getOrNull(found + 1)?.time
    val wordEnd = words[found].end
    val end = if (wordEnd != null) {
        if (nextStart != null) minOf(wordEnd, nextStart) else wordEnd
    } else {
        nextStart ?: line.end ?: nextTime ?: (start + 1.0)
    }
    val progress = if (end <= start) 1f else ((position - start) / (end - start)).toFloat().coerceIn(0f, 1f)
    return found to progress
}

/**
 * Parses a Lyricsfile 1.0 YAML document strictly without allowing duplicate keys,
 * custom tags, or YAML alias expansion. Returns null when invalid or unsupported.
 */
object Lyricsfile {
    private val allowedTags = setOf(
        Tag.MAP, Tag.SEQ, Tag.STR, Tag.INT, Tag.FLOAT, Tag.BOOL, Tag.NULL
    )

    private val settings = LoadSettings.builder()
        .setAllowDuplicateKeys(false)
        .setMaxAliasesForCollections(0)
        .setAllowRecursiveKeys(false)
        .setCodePointLimit(MAX_LYRICSFILE_LENGTH)
        .build()

    private fun validateNode(node: Node, seen: IdentityHashMap<Node, Boolean>): Boolean {
        // Reject any alias reuse (including scalar aliases) and any non-core YAML tags.
        if (seen.put(node, true) != null) return false
        if (node.tag !in allowedTags) return false
        return when (node) {
            is MappingNode -> node.value.all { tuple ->
                validateNode(tuple.keyNode, seen) && validateNode(tuple.valueNode, seen)
            }
            is SequenceNode -> node.value.all { item -> validateNode(item, seen) }
            else -> true
        }
    }

    private fun validMs(value: Any?): Double? = when (value) {
        is Number -> value.toDouble().takeIf { it.isFinite() && it >= 0.0 }
        else -> null
    }

    fun parse(input: String): ParsedLyricsfile? {
        val raw = input.removePrefix("\uFEFF")
        if (raw.isBlank() || raw.length > MAX_LYRICSFILE_LENGTH) return null

        val data = try {
            val iterator = Compose(settings).composeAllFromString(raw).iterator()
            if (!iterator.hasNext()) return null
            val root = iterator.next()
            if (iterator.hasNext() || root !is MappingNode) return null
            if (!validateNode(root, IdentityHashMap())) return null
            StandardConstructor(settings).constructSingleDocument(Optional.of(root))
        } catch (_: Exception) {
            return null
        }

        val rootMap = data as? Map<*, *> ?: return null
        if (rootMap["version"] != "1.0") return null
        val metadata = rootMap["metadata"] as? Map<*, *> ?: return null
        val instrumentalValue = metadata["instrumental"]
        if (instrumentalValue == true) {
            return ParsedLyricsfile(emptyList(), "", instrumental = true)
        }
        if (instrumentalValue != null && instrumentalValue !is Boolean) return null

        val parsedLines = mutableListOf<LyricsLine>()
        if (rootMap.containsKey("lines")) {
            val rawLines = rootMap["lines"] as? List<*> ?: return null
            for (entry in rawLines) {
                val map = entry as? Map<*, *> ?: continue
                val rawText = map["text"] as? String ?: continue
                val startMs = validMs(map["start_ms"]) ?: continue
                val time = startMs / 1000.0
                val endMs = validMs(map["end_ms"])
                val lineEnd = if (endMs != null && endMs >= startMs) endMs / 1000.0 else null
                val text = rawText.trim()
                if (text.isEmpty()) {
                    parsedLines.add(LyricsLine(time, ""))
                    continue
                }

                var timed: LyricsLine? = null
                val rawWords = map["words"] as? List<*>
                if (!rawWords.isNullOrEmpty()) {
                    val fragments = ArrayList<LyricsWord>(rawWords.size)
                    var validShape = true
                    for (rawWord in rawWords) {
                        val wordMap = rawWord as? Map<*, *>
                        val wordText = wordMap?.get("text") as? String
                        val wordStartMs = validMs(wordMap?.get("start_ms"))
                        if (wordText == null || wordStartMs == null) {
                            validShape = false
                            break
                        }
                        val wordTime = wordStartMs / 1000.0
                        val wordEndMs = validMs(wordMap["end_ms"])
                        val wordEnd = if (wordEndMs != null && wordEndMs >= wordStartMs) wordEndMs / 1000.0 else null
                        fragments.add(LyricsWord(wordTime, wordText, wordEnd))
                    }
                    if (validShape) {
                        val candidate = wordLine(fragments, time, lineEnd)
                        if (candidate != null &&
                            candidate.text.replace(whitespaceRun, " ") == text.replace(whitespaceRun, " ")
                        ) {
                            timed = candidate
                        }
                    }
                }
                parsedLines.add(timed ?: LyricsLine(time, text))
            }
        }

        val checkedLines = checkWordTiming(parsedLines.sortedBy { it.time }, allowLineEndOverlap = true)
        val plainFromField = (rootMap["plain"] as? String)?.trim().orEmpty()
        val plainText = plainFromField.ifEmpty { checkedLines.joinToString("\n") { it.text }.trim() }
        if (checkedLines.isEmpty() && plainText.isEmpty()) return null

        return ParsedLyricsfile(checkedLines, plainText, instrumental = false)
    }
}
