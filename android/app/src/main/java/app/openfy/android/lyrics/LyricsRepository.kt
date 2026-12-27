package app.openfy.android.lyrics

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import app.openfy.android.BuildConfig
import app.openfy.android.OpenfyApplication
import app.openfy.android.data.LibraryDao
import app.openfy.android.data.LyricsRow
import app.openfy.android.data.Song
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import okhttp3.Call
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import java.io.File
import java.text.Normalizer
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.roundToInt
import kotlin.random.Random

object Lrc {
    private val stamp = Regex("\\[(\\d+):(\\d{2})(?:[.:](\\d{1,3}))?]")
    private val wordStamp = Regex("<(\\d+):(\\d{2})(?:[.:](\\d{1,3}))?>")
    private val spaces = Regex("\\s+")

    private fun seconds(match: MatchResult, offset: Double): Double =
        match.groupValues[1].toDouble() * 60 +
            match.groupValues[2].toDouble() +
            ("0." + match.groupValues[3]).toDouble() +
            offset

    private fun timedLine(time: Double, body: String, offset: Double): LyricsLine {
        val lineTime = time.coerceAtLeast(0.0)
        val tags = wordStamp.findAll(body).filter { (it.groupValues[2].toIntOrNull() ?: 99) < 60 }.toList()
        val clean = if (tags.isEmpty()) body.trim() else body.replace(wordStamp, "").replace(spaces, " ").trim()
        val fallback = LyricsLine(lineTime, clean)
        if (tags.isEmpty()) return fallback
        val fragments = mutableListOf<LyricsWord>()
        val lead = body.substring(0, tags.first().range.first)
        if (lead.isNotBlank()) fragments.add(LyricsWord(lineTime, lead))
        tags.forEachIndexed { index, tag ->
            val start = tag.range.last + 1
            val end = tags.getOrNull(index + 1)?.range?.first ?: body.length
            fragments.add(LyricsWord(seconds(tag, offset), body.substring(start, end)))
        }
        val timed = wordLine(fragments, lineTime)
        return if (timed != null && timed.text.replace(spaces, " ") == clean) timed else fallback
    }

    fun parse(text: String): List<LyricsLine> {
        val offset = Regex("\\[offset:\\s*([+-]?\\d+)\\s*]", RegexOption.IGNORE_CASE)
            .find(text)?.groupValues?.get(1)?.toDouble()?.div(1000.0) ?: 0.0
        val parsed = text.removePrefix("\uFEFF").lineSequence().flatMap { line ->
            val stamps = stamp.findAll(line).filter { (it.groupValues[2].toIntOrNull() ?: 99) < 60 }.toList()
            if (stamps.isEmpty()) return@flatMap emptySequence()
            val body = line.substring(stamps.last().range.last + 1)
            stamps.asSequence().map { match -> timedLine(seconds(match, offset), body, offset) }
        }.sortedBy { it.time }.toList()
        return checkWordTiming(parsed, allowLineEndOverlap = false)
    }
}

internal data class LrcRecord(
    val id: Long,
    val trackName: String,
    val artistName: String,
    val albumName: String,
    val duration: Double?,
    val instrumental: Boolean,
    val hasWordSync: Boolean?,
    val plainLyrics: String?,
    val syncedLyrics: String?,
    val lyricsfile: String?
)

internal data class LyricsSignatureInfo(
    val title: String,
    val artists: List<String>,
    val album: String?,
    val duration: Double?
)

internal data class ParsedTitleMetadata(
    val base: String,
    val searchTitle: String,
    val versions: List<String>,
    val feats: List<String>
)

internal data class EvaluatedLrcCandidate(
    val record: LrcRecord,
    val lines: List<LyricsLine>,
    val plainText: String,
    val instrumental: Boolean,
    val tier: Int,
    val score: Int
)

private val combiningMarks = Regex("[\\u0300-\\u036f]+")
private val punctuationAndSymbols = Regex("[\\p{P}\\p{S}]+")
private val multiSpaces = Regex("\\s+")
private val artistTopicSuffix = Regex("\\s+-\\s+topic$", RegexOption.IGNORE_CASE)
private val artistSplitRegex = Regex("\\s*(?:,|;|&|/|•|·|\\||×|\\s+(?:feat\\.?|ft\\.?|featuring|with)\\s+)\\s*", RegexOption.IGNORE_CASE)
private val primaryArtistFeatSuffix = Regex("\\s+(?:feat\\.?|ft\\.?|featuring|with)\\s+.+$", RegexOption.IGNORE_CASE)
private val artistStopwords = setOf("the", "el", "la", "los", "las")
private val placeholderAlbums = setOf("", "null", "unknown", "sin album", "youtube music")
private val albumEditionRegex = Regex(
    "\\s*(?:\\([^()]*\\b(?:deluxe|expanded|special|anniversary|explicit|remaster(?:ed)?|edition|version|cd\\s*\\d+|disc\\s*\\d+|bonus\\s+track)\\b[^()]*\\)|\\[[^\\[\\]]*\\b(?:deluxe|expanded|special|anniversary|explicit|remaster(?:ed)?|edition|version|cd\\s*\\d+|disc\\s*\\d+|bonus\\s+track)\\b[^\\[\\]]*\\])\\s*",
    RegexOption.IGNORE_CASE
)
private val benignDecoratorRegex = Regex(
    "^(?:official(?:\\s+(?:music\\s+)?(?:video|audio|lyric(?:s)?(?:\\s+video)?|visuali[sz]er|hd(?:\\s+video)?|4k(?:\\s+video)?|mv))?|lyric(?:s)?(?:\\s+video)?|letra|con\\s+letra|audio(?:\\s+oficial)?|video(?:\\s+oficial)?|music\\s+video|visuali[sz]er|mv|hd|hq|4k|explicit(?:\\s+version)?|album\\s+version|single\\s+version|original(?:\\s+version)?|lp\\s+version|topic|m4a(?:\\s+\\d+k)?|mp3|flac|\\d+kbps|(?:\\d{4}\\s+)?remaster(?:ed)?(?:\\s+(?:version|\\d{4}))?|from\\s+.+)$"
)
private val versionKeywordRegex = Regex(
    "\\b(?:live|en\\s+vivo|ao\\s+vivo|directo|concert|unplugged|remix|rework|reworked|mashup|bootleg|megamix|flip|vip|dub|acoustic|acustic[ao]|instrumental|karaoke|backing\\s+track|off\\s+vocal|cover|tribute|sped\\s+up|speed\\s+up|slowed|reverb|nightcore|8d|chopped|screwed|demo|sessions?|a\\s+cappella|acapella|stripped|piano|orchestral|radio\\s+edit|extended|club\\s+mix|clean|censored|version|spanish|english|japanese|korean|french|italian|portuguese|spanglish)\\b"
)
private val featLeadRegex = Regex("^(?:feat\\.?|ft\\.?|featuring|with|con)\\b[:.\\s]+(.+)$", RegexOption.IGNORE_CASE)
private val featOnlyRegex = Regex("^(?:feat|ft|featuring|with|con)$")
private val trailingParenRegex = Regex("^(.*?)\\s*([(\\[])([^()\\[\\]]+)([)\\]])\\s*$")
private val prefixArtistRegex = Regex("^(.+?)\\s+[-–—|:]\\s+(.+)$")
private val suffixDashRegex = Regex("^(.+?)\\s+[-–—|]\\s+(.+)$")
private val trailingFeatRegex = Regex("^(.+?)\\s+(?:feat\\.?|ft\\.?|featuring)\\s+(.+)$", RegexOption.IGNORE_CASE)
private val versionLangWords = listOf("spanish", "english", "japanese", "korean", "french", "italian", "portuguese", "spanglish")

internal fun normalizeLyricsName(value: String): String =
    Normalizer.normalize(value, Normalizer.Form.NFKC)
        .lowercase(Locale.ROOT)
        .replace(punctuationAndSymbols, " ")
        .replace(multiSpaces, " ")
        .trim()

internal fun foldLyricsText(value: String): String {
    val decomposed = Normalizer.normalize(value, Normalizer.Form.NFD).replace(combiningMarks, "")
    return Normalizer.normalize(decomposed, Normalizer.Form.NFKC)
        .lowercase(Locale.US)
        .replace(punctuationAndSymbols, " ")
        .replace(multiSpaces, " ")
        .trim()
}

private fun stripArtistTopic(value: String): String = value.replace(artistTopicSuffix, "").trim()

internal fun splitArtistNames(value: String): List<String> {
    val cleaned = stripArtistTopic(value)
    if (cleaned.isEmpty()) return emptyList()
    val parts = cleaned.split(artistSplitRegex).map(::stripArtistTopic).filter { it.isNotEmpty() }
    return parts.ifEmpty { listOf(cleaned) }
}

private fun artistMatchTokens(artists: List<String>): Pair<Set<String>, Set<String>> {
    val full = linkedSetOf<String>()
    val parts = linkedSetOf<String>()
    for (raw in artists) {
        val cleaned = stripArtistTopic(raw)
        val foldedFull = foldLyricsText(cleaned)
        if (foldedFull.isNotEmpty()) {
            full.add(foldedFull)
            parts.add(foldedFull)
        }
        for (part in splitArtistNames(cleaned)) {
            val foldedPart = foldLyricsText(part)
            if (foldedPart.length >= 2 && foldedPart !in artistStopwords) {
                parts.add(foldedPart)
            }
        }
    }
    return full to parts
}

private fun isArtistSegment(segment: String, knownTokens: Pair<Set<String>, Set<String>>): Boolean {
    val (full, parts) = knownTokens
    val folded = foldLyricsText(segment)
    if (folded.isEmpty()) return false
    if (folded in full || folded in parts) return true
    val segParts = splitArtistNames(segment).map(::foldLyricsText).filter { it.isNotEmpty() }
    return segParts.isNotEmpty() && segParts.all { it in full || it in parts }
}

private fun canonicalVersionTokens(segment: String): List<String> {
    val folded = foldLyricsText(segment)
    if (folded.isEmpty()) return emptyList()
    val tokens = linkedSetOf<String>()
    if (Regex("\\b(?:live|en\\s+vivo|ao\\s+vivo|directo|concert|unplugged)\\b").containsMatchIn(folded)) tokens.add("live")
    if (Regex("\\b(?:acoustic|acustic[ao])\\b").containsMatchIn(folded)) tokens.add("acoustic")
    if (Regex("\\b(?:remix|rework|reworked|mashup|bootleg|megamix|flip|vip|dub)\\b").containsMatchIn(folded)) tokens.add("remix")
    if (Regex("\\b(?:instrumental|karaoke|backing\\s+track|off\\s+vocal)\\b").containsMatchIn(folded)) tokens.add("instrumental")
    if (Regex("\\b(?:sped\\s+up|speed\\s+up|nightcore)\\b").containsMatchIn(folded)) tokens.add("sped_up")
    if (Regex("\\b(?:slowed|chopped|screwed)\\b").containsMatchIn(folded)) tokens.add("slowed")
    if (Regex("\\breverb\\b").containsMatchIn(folded)) tokens.add("reverb")
    if (Regex("\\b(?:cover|tribute)\\b").containsMatchIn(folded)) tokens.add("cover")
    if (Regex("\\bdemo\\b").containsMatchIn(folded)) tokens.add("demo")
    if (Regex("\\bsessions?\\b").containsMatchIn(folded)) tokens.add("session")
    if (Regex("\\b(?:a\\s+cappella|acapella)\\b").containsMatchIn(folded)) tokens.add("acapella")
    if (Regex("\\bstripped\\b").containsMatchIn(folded)) tokens.add("stripped")
    if (Regex("\\bpiano\\b").containsMatchIn(folded)) tokens.add("piano")
    if (Regex("\\borchestral\\b").containsMatchIn(folded)) tokens.add("orchestral")
    if (Regex("\\b(?:extended|club\\s+mix)\\b").containsMatchIn(folded)) tokens.add("extended")
    if (Regex("\\bradio\\s+edit\\b").containsMatchIn(folded)) tokens.add("radio_edit")
    if (Regex("\\b(?:clean|censored)\\b").containsMatchIn(folded)) tokens.add("clean")
    if (Regex("\\b8d\\b").containsMatchIn(folded)) tokens.add("8d")
    for (lang in versionLangWords) {
        if (Regex("\\b$lang\\b").containsMatchIn(folded)) tokens.add("lang:$lang")
    }
    if (tokens.isEmpty()) {
        val stripped = folded.replace(Regex("\\bversion\\b"), "").replace(multiSpaces, " ").trim()
        tokens.add("version:${stripped.ifEmpty { folded }}")
    }
    return tokens.sorted()
}

private sealed interface QualifierKind {
    data object Decorator : QualifierKind
    data class Feat(val feats: List<String>) : QualifierKind
    data class Version(val versions: List<String>) : QualifierKind
    data object Keep : QualifierKind
}

private fun classifyQualifier(segment: String): QualifierKind {
    val folded = foldLyricsText(segment)
    if (folded.isEmpty()) return QualifierKind.Decorator
    if (benignDecoratorRegex.matches(folded)) return QualifierKind.Decorator
    featLeadRegex.matchEntire(segment.trim())?.let { match ->
        val feats = splitArtistNames(match.groupValues[1]).map(::foldLyricsText).filter { it.isNotEmpty() }
        return if (feats.isNotEmpty()) QualifierKind.Feat(feats) else QualifierKind.Decorator
    }
    if (featOnlyRegex.matches(folded)) return QualifierKind.Decorator
    if (versionKeywordRegex.containsMatchIn(folded)) {
        return QualifierKind.Version(canonicalVersionTokens(segment))
    }
    return QualifierKind.Keep
}

internal fun parseTitleMetadata(rawTitle: String, knownArtists: List<String> = emptyList()): ParsedTitleMetadata {
    var working = rawTitle.trim()
    if (working.isEmpty()) return ParsedTitleMetadata("", "", emptyList(), emptyList())
    val knownTokens = artistMatchTokens(knownArtists)
    val versions = linkedSetOf<String>()
    val feats = linkedSetOf<String>()
    val preservedVersionSuffixes = mutableListOf<String>()

    for (step in 0 until 8) {
        val paren = trailingParenRegex.matchEntire(working)
        if (paren != null && foldLyricsText(paren.groupValues[1]).isNotEmpty()) {
            val left = paren.groupValues[1].trim()
            val inner = paren.groupValues[3]
            when (val kind = classifyQualifier(inner)) {
                is QualifierKind.Keep -> Unit
                is QualifierKind.Decorator -> {
                    working = left
                    continue
                }
                is QualifierKind.Feat -> {
                    feats.addAll(kind.feats)
                    working = left
                    continue
                }
                is QualifierKind.Version -> {
                    versions.addAll(kind.versions)
                    preservedVersionSuffixes.add(0, "${paren.groupValues[2]}${inner.trim()}${paren.groupValues[4]}")
                    working = left
                    continue
                }
            }
        }

        val prefix = prefixArtistRegex.matchEntire(working)
        if (prefix != null && foldLyricsText(prefix.groupValues[2]).isNotEmpty() && isArtistSegment(prefix.groupValues[1], knownTokens)) {
            working = prefix.groupValues[2].trim()
            continue
        }

        val suffix = suffixDashRegex.matchEntire(working)
        if (suffix != null && foldLyricsText(suffix.groupValues[1]).isNotEmpty()) {
            val left = suffix.groupValues[1].trim()
            val right = suffix.groupValues[2].trim()
            if (isArtistSegment(right, knownTokens)) {
                working = left
                continue
            }
            when (val kind = classifyQualifier(right)) {
                is QualifierKind.Keep -> Unit
                is QualifierKind.Decorator -> {
                    working = left
                    continue
                }
                is QualifierKind.Feat -> {
                    feats.addAll(kind.feats)
                    working = left
                    continue
                }
                is QualifierKind.Version -> {
                    versions.addAll(kind.versions)
                    preservedVersionSuffixes.add(0, "($right)")
                    working = left
                    continue
                }
            }
        }

        val trailingFeat = trailingFeatRegex.matchEntire(working)
        if (trailingFeat != null && foldLyricsText(trailingFeat.groupValues[1]).isNotEmpty()) {
            feats.addAll(splitArtistNames(trailingFeat.groupValues[2]).map(::foldLyricsText).filter { it.isNotEmpty() })
            working = trailingFeat.groupValues[1].trim()
            continue
        }

        break
    }

    val base = foldLyricsText(working)
    if (base.isEmpty()) {
        return ParsedTitleMetadata(foldLyricsText(rawTitle), rawTitle.trim(), emptyList(), emptyList())
    }
    val searchTitle = if (preservedVersionSuffixes.isNotEmpty()) {
        "$working ${preservedVersionSuffixes.joinToString(" ")}"
    } else working
    return ParsedTitleMetadata(base, searchTitle, versions.sorted(), feats.sorted())
}

private data class ArtistMatch(val matched: Boolean, val fullExact: Boolean, val overlapCount: Int)

private fun matchArtists(recordArtistName: String, signatureArtists: List<String>): ArtistMatch {
    val (sigFull, sigParts) = artistMatchTokens(signatureArtists)
    val (_, recParts) = artistMatchTokens(listOf(recordArtistName))
    val sigJoined = foldLyricsText(signatureArtists.joinToString(" ", transform = ::stripArtistTopic))
    val recSingle = foldLyricsText(stripArtistTopic(recordArtistName))
    val fullExact = recSingle.isNotEmpty() && (recSingle == sigJoined || recSingle in sigFull)
    var overlapCount = 0
    for (part in sigParts) {
        if (part in recParts) overlapCount++
    }
    if (!fullExact && overlapCount == 0) {
        return ArtistMatch(matched = false, fullExact = false, overlapCount = 0)
    }
    return ArtistMatch(matched = true, fullExact = fullExact, overlapCount = maxOf(overlapCount, if (fullExact) 1 else 0))
}

private fun cleanAlbumName(value: String): String = foldLyricsText(value.replace(albumEditionRegex, " "))

private fun scoreAlbumMatch(recordAlbum: String, signatureAlbum: String?): Int {
    val recFolded = foldLyricsText(recordAlbum)
    val sigFolded = foldLyricsText(signatureAlbum ?: "")
    if (sigFolded.isEmpty() || sigFolded in placeholderAlbums) {
        return if (recFolded.isNotEmpty() && recFolded !in placeholderAlbums) 20 else 0
    }
    if (recFolded.isEmpty() || recFolded in placeholderAlbums) return 0
    if (recFolded == sigFolded) return 200
    val recClean = cleanAlbumName(recordAlbum)
    val sigClean = cleanAlbumName(signatureAlbum ?: "")
    if (recClean.isNotEmpty() && sigClean.isNotEmpty() && recClean == sigClean) return 160
    if (recClean.length >= 4 && sigClean.length >= 4 && (recClean in sigClean || sigClean in recClean)) return 80
    return 20
}

internal fun matchesLyrics(record: LrcRecord, signature: LyricsSignatureInfo): Boolean {
    if (signature.duration != null && (record.duration == null || abs(record.duration - signature.duration) > 2.0)) {
        return false
    }
    if (!matchArtists(record.artistName, signature.artists).matched) return false
    val knownArtists = signature.artists + record.artistName
    val recTitle = parseTitleMetadata(record.trackName, knownArtists)
    val sigTitle = parseTitleMetadata(signature.title, knownArtists)
    if (recTitle.base.isEmpty() || sigTitle.base.isEmpty()) return false
    if (recTitle.base != sigTitle.base) return false
    if (recTitle.versions != sigTitle.versions) return false
    if (recTitle.feats.isNotEmpty() && sigTitle.feats.isNotEmpty() && recTitle.feats.none { it in sigTitle.feats }) {
        return false
    }
    return true
}

internal fun scoreLyricsCandidate(record: LrcRecord, signature: LyricsSignatureInfo, tier: Int): Int {
    var score = tier * 1000
    if (foldLyricsText(record.trackName) == foldLyricsText(signature.title)) {
        score += 300
        if (normalizeLyricsName(record.trackName) == normalizeLyricsName(signature.title)) score += 20
    } else {
        score += 150
    }
    val artistMatch = matchArtists(record.artistName, signature.artists)
    score += if (artistMatch.fullExact) 250 else 120 + minOf(60, artistMatch.overlapCount * 30)

    val knownArtists = signature.artists + record.artistName
    val recTitle = parseTitleMetadata(record.trackName, knownArtists)
    val sigTitle = parseTitleMetadata(signature.title, knownArtists)
    if (recTitle.feats.isNotEmpty() && sigTitle.feats.isNotEmpty() && recTitle.feats.any { it in sigTitle.feats }) {
        score += 30
    }

    score += scoreAlbumMatch(record.albumName, signature.album)

    if (signature.duration != null && record.duration != null) {
        score += maxOf(0, 100 - (abs(record.duration - signature.duration) * 40.0).roundToInt())
    } else if (record.duration != null) {
        score += 20
    }
    return score
}

private fun parseLrcRecord(record: LrcRecord): EvaluatedLrcCandidate? {
    if (record.instrumental) {
        return EvaluatedLrcCandidate(record, emptyList(), "", instrumental = true, tier = 1, score = 0)
    }
    val parsedYaml = if (!record.lyricsfile.isNullOrBlank() && (record.hasWordSync != false || record.syncedLyrics.isNullOrBlank())) {
        Lyricsfile.parse(record.lyricsfile)
    } else null
    val yamlLines = parsedYaml?.lines?.takeIf { lines -> lines.any { it.text.isNotEmpty() } }.orEmpty()
    val yamlHasWords = yamlLines.any { it.words.isNotEmpty() }

    val lrcLinesAll = if (!yamlHasWords && !record.syncedLyrics.isNullOrBlank()) Lrc.parse(record.syncedLyrics) else emptyList()
    val lrcLines = lrcLinesAll.takeIf { lines -> lines.any { it.text.isNotEmpty() } }.orEmpty()
    val lrcHasWords = lrcLines.any { it.words.isNotEmpty() }

    val chosenLines = when {
        yamlHasWords -> yamlLines
        lrcHasWords -> lrcLines
        lrcLines.isNotEmpty() -> lrcLines
        else -> yamlLines
    }
    val plainText = record.plainLyrics?.trim()?.takeIf { it.isNotEmpty() }
        ?: parsedYaml?.plainText?.takeIf { it.isNotEmpty() }
        ?: chosenLines.joinToString("\n") { it.text }.trim()
    val yamlInstrumental = parsedYaml?.instrumental == true && chosenLines.isEmpty() && plainText.isEmpty()
    if (!yamlInstrumental && plainText.isEmpty() && chosenLines.isEmpty()) return null
    val tier = when {
        yamlInstrumental -> 1
        yamlHasWords || lrcHasWords -> 4
        chosenLines.isNotEmpty() -> 3
        else -> 2
    }
    return EvaluatedLrcCandidate(
        record = record,
        lines = if (yamlInstrumental) emptyList() else chosenLines,
        plainText = if (yamlInstrumental) "" else plainText,
        instrumental = yamlInstrumental,
        tier = tier,
        score = 0
    )
}

internal fun selectBestLrcCandidate(records: List<LrcRecord>, signature: LyricsSignatureInfo): EvaluatedLrcCandidate? {
    var best: EvaluatedLrcCandidate? = null
    for (record in records) {
        if (!matchesLyrics(record, signature)) continue
        val parsed = parseLrcRecord(record) ?: continue
        val score = scoreLyricsCandidate(record, signature, parsed.tier)
        if (best == null || score > best.score) {
            best = parsed.copy(score = score)
        }
    }
    return best
}

private fun JsonElement?.asPrimitive(): JsonPrimitive? = this as? JsonPrimitive

private fun parseRecordObject(obj: JsonObject): LrcRecord? {
    val id = obj["id"].asPrimitive()?.contentOrNull?.toLongOrNull() ?: return null
    val trackName = obj["trackName"].asPrimitive()?.contentOrNull ?: return null
    val artistName = obj["artistName"].asPrimitive()?.contentOrNull ?: return null
    val albumName = obj["albumName"].asPrimitive()?.contentOrNull.orEmpty()
    val duration = obj["duration"].asPrimitive()?.doubleOrNull?.takeIf { it.isFinite() }
    val instrumental = obj["instrumental"].asPrimitive()?.booleanOrNull ?: false
    val hasWordSync = obj["hasWordSync"].asPrimitive()?.booleanOrNull
    val plainLyrics = obj["plainLyrics"].asPrimitive()?.contentOrNull?.take(200_000)
    val syncedLyrics = obj["syncedLyrics"].asPrimitive()?.contentOrNull?.take(200_000)
    val lyricsfile = obj["lyricsfile"].asPrimitive()?.contentOrNull?.takeIf { it.length <= MAX_LYRICSFILE_LENGTH }
    return LrcRecord(id, trackName, artistName, albumName, duration, instrumental, hasWordSync, plainLyrics, syncedLyrics, lyricsfile)
}

internal fun songSignature(song: Song): LyricsSignatureInfo {
    val artists = splitArtistNames(song.artist).ifEmpty {
        listOf(song.artist.trim()).filter { it.isNotEmpty() }
    }
    val album = song.album.trim().takeIf { it.isNotEmpty() && foldLyricsText(it) !in placeholderAlbums }
    val duration = if (song.duration > 0L) song.duration / 1000.0 else null
    return LyricsSignatureInfo(song.title, artists, album, duration)
}

internal interface LyricsStore {
    suspend fun lyrics(id: String): LyricsRow?
    suspend fun putLyrics(row: LyricsRow)
}

private class RoomLyricsStore(private val dao: LibraryDao) : LyricsStore {
    override suspend fun lyrics(id: String): LyricsRow? = dao.lyrics(id)
    override suspend fun putLyrics(row: LyricsRow) = dao.putLyrics(row)
}

internal fun hasInternetConnection(context: Context): Boolean {
    val connectivity = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return false
    val network = connectivity.activeNetwork ?: return false
    val caps = connectivity.getNetworkCapabilities(network) ?: return false
    return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
}

private class LyricsUnavailableException(message: String) : IllegalStateException(message)

class LyricsRepository internal constructor(
    private val store: LyricsStore,
    private val http: Call.Factory,
    private val hasInternet: () -> Boolean,
    private val embeddedReader: (File) -> String? = EmbeddedLyrics::read,
    private val youtubeFallback: suspend (Song) -> String? = { null },
    private val now: () -> Long = System::currentTimeMillis,
    private val delayFn: suspend (Long) -> Unit = { delay(it) },
    private val jitter: () -> Double = { Random.nextDouble(0.0, 0.3) },
    private val lrclibBaseUrl: String = "https://lrclib.net/api/get",
    private val userAgent: String = "Openfy/${BuildConfig.VERSION_NAME} (https://github.com/LuisRivera-end/openfy)"
) {
    constructor(app: OpenfyApplication) : this(
        store = RoomLyricsStore(app.database.library()),
        http = app.http,
        hasInternet = { hasInternetConnection(app) },
        youtubeFallback = { song ->
            val fallback = app.provider.call("lyrics", buildJsonObject { put("id", song.id.removePrefix("youtube:")) })
            fallback["plainText"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() }
        }
    )

    private val inFlightMutex = Mutex()
    private val inFlight = mutableMapOf<String, Deferred<LyricsRow>>()
    private val lrcMutex = Mutex()
    private var lastLrcRequestAt = 0L
    private var blockedUntil = 0L

    suspend fun resolve(song: Song, refresh: Boolean = false): LyricsRow {
        if (!refresh) {
            val active = inFlightMutex.withLock { inFlight[song.id] }
            if (active != null) return active.await()
        }
        val deferred = CompletableDeferred<LyricsRow>()
        val registered = if (!refresh) {
            inFlightMutex.withLock {
                val existing = inFlight[song.id]
                if (existing != null) return existing.await()
                inFlight[song.id] = deferred
                true
            }
        } else false

        return try {
            val result = withContext(Dispatchers.IO) { resolveInternal(song, refresh) }
            if (registered) deferred.complete(result)
            result
        } catch (error: Throwable) {
            if (registered) deferred.completeExceptionally(error)
            throw error
        } finally {
            if (registered) {
                inFlightMutex.withLock {
                    if (inFlight[song.id] === deferred) inFlight.remove(song.id)
                }
            }
        }
    }

    private suspend fun resolveInternal(song: Song, refresh: Boolean): LyricsRow {
        val currentNow = now()
        val previous = store.lyrics(song.id)
        if (previous != null && !refresh) {
            if (!hasInternet() && previous.status != "error") return previous
            if (!needsRefresh(previous, song, currentNow)) return previous
        }

        val embedded = song.path?.let { embeddedReader(File(it)) }
        val embeddedLines = embedded?.let(Lrc::parse).orEmpty()
        if (embeddedLines.isNotEmpty()) {
            return store(song.id, "synced", embedded!!, embeddedLines, "embedded")
        }

        if (!hasInternet()) {
            if (isUseful(previous)) return previous!!
            if (embedded != null) return ephemeral(song.id, "plain", embedded, "embedded", format = 2)
            return errorRow(song.id)
        }

        return try {
            val candidate = fetchLrc(song)
            val chosenLines = candidate?.lines.orEmpty()
            val plainText = candidate?.plainText.orEmpty()

            if (chosenLines.isNotEmpty()) {
                return store(song.id, "synced", plainText, chosenLines, "lrclib")
            }
            if (embedded != null) {
                return store(song.id, "plain", embedded, emptyList(), "embedded")
            }
            if (candidate?.instrumental == true) {
                return store(song.id, "instrumental", "", emptyList(), "lrclib")
            }
            if (plainText.isNotEmpty()) {
                if (previous != null && previous.status == "synced" && song.offlineReady) {
                    return preserveUseful(previous)
                }
                return store(song.id, "plain", plainText, emptyList(), "lrclib")
            }

            if (song.source == "youtube") {
                val youtubeText = youtubeFallback(song)?.trim()?.takeIf { it.isNotEmpty() }
                if (youtubeText != null) {
                    if (previous != null && previous.status == "synced" && song.offlineReady) {
                        return preserveUseful(previous)
                    }
                    return store(song.id, "plain", youtubeText, emptyList(), "youtube")
                }
            }

            if (isUseful(previous) && (song.offlineReady || previous!!.format != LYRICS_FORMAT)) {
                return preserveUseful(previous!!)
            }
            store(song.id, "not_found", "", emptyList(), "")
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            if (isUseful(previous)) return previous!!
            if (embedded != null) return ephemeral(song.id, "plain", embedded, "embedded", format = 2)
            errorRow(song.id)
        }
    }

    private fun searchBaseUrl(): HttpUrl {
        val parsed = lrclibBaseUrl.toHttpUrl()
        val path = parsed.encodedPath
        return if (path.endsWith("/get")) {
            parsed.newBuilder().encodedPath(path.removeSuffix("/get") + "/search").build()
        } else {
            parsed.newBuilder().addPathSegment("search").build()
        }
    }

    private suspend fun executeLrcJson(url: HttpUrl): JsonElement? = lrcMutex.withLock {
        val checkNow = now()
        if (blockedUntil > checkNow) {
            throw LyricsUnavailableException("LRCLIB cooldown active")
        }
        val wait = lastLrcRequestAt + LRCLIB_MIN_SPACING_MS - checkNow
        if (wait > 0L) delayFn(wait)
        lastLrcRequestAt = now()

        val request = Request.Builder()
            .url(url)
            .header("User-Agent", userAgent)
            .header("Accept", "application/json")
            .build()

        http.newCall(request).execute().use { response ->
            if (response.code == 404) return@withLock null
            if (response.code == 429 || response.code == 503) {
                val retryNow = now()
                val retrySeconds = parseRetryAfterSeconds(response.header("Retry-After"), retryNow)
                blockedUntil = retryNow + ceil(retrySeconds * (1.0 + jitter().coerceIn(0.0, 0.3))).toLong() * 1000L
                throw LyricsUnavailableException("Lyrics provider busy (${response.code})")
            }
            if (!response.isSuccessful) throw LyricsUnavailableException("Lyrics unavailable (${response.code})")
            val body = response.body?.string() ?: throw LyricsUnavailableException("Empty lyrics response")
            Json.parseToJsonElement(body)
        }
    }

    private suspend fun fetchSearch(trackName: String? = null, artistName: String? = null, q: String? = null): List<LrcRecord> {
        val builder = searchBaseUrl().newBuilder()
        if (!q.isNullOrBlank()) {
            builder.addQueryParameter("q", q)
        } else {
            if (!trackName.isNullOrBlank()) builder.addQueryParameter("track_name", trackName)
            if (!artistName.isNullOrBlank()) builder.addQueryParameter("artist_name", artistName)
        }
        val element = executeLrcJson(builder.build()) ?: return emptyList()
        val array = element as? JsonArray ?: throw LyricsUnavailableException("Unexpected search response shape")
        return array.mapNotNull { item -> (item as? JsonObject)?.let(::parseRecordObject) }
    }

    private suspend fun fetchLrc(song: Song): EvaluatedLrcCandidate? {
        if (song.title.isBlank() || song.artist.isBlank() || song.artist == "Artista desconocido") {
            return null
        }
        val signature = songSignature(song)
        if (signature.title.isBlank() || signature.artists.isEmpty()) return null

        val rawPrimaryArtist = stripArtistTopic(song.artist).ifBlank { signature.artists.first() }
        val candidates = linkedMapOf<Long, LrcRecord>()
        fun addCandidates(records: List<LrcRecord>): EvaluatedLrcCandidate? {
            for (record in records) {
                candidates.putIfAbsent(record.id, record)
            }
            return selectBestLrcCandidate(candidates.values.toList(), signature)
        }

        val getBuilder = lrclibBaseUrl.toHttpUrl().newBuilder()
            .addQueryParameter("track_name", song.title)
            .addQueryParameter("artist_name", rawPrimaryArtist)
        if (!signature.album.isNullOrBlank()) getBuilder.addQueryParameter("album_name", signature.album)
        if (signature.duration != null && signature.duration in 1.0..3600.0) {
            getBuilder.addQueryParameter("duration", signature.duration.roundToInt().toString())
        }
        val getPayload = executeLrcJson(getBuilder.build())
        var best: EvaluatedLrcCandidate? = null
        if (getPayload != null) {
            val obj = getPayload as? JsonObject ?: throw LyricsUnavailableException("Invalid LRCLIB record")
            val record = parseRecordObject(obj) ?: throw LyricsUnavailableException("Malformed LRCLIB record")
            best = addCandidates(listOf(record))
            if (best?.tier == 4) return best
        }

        val titleInfo = parseTitleMetadata(signature.title, signature.artists)
        val searchTitle = titleInfo.searchTitle.ifBlank { signature.title }
        val primaryArtist = stripArtistTopic(signature.artists.first()).replace(primaryArtistFeatSuffix, "").trim()
            .ifBlank { signature.artists.first() }

        suspend fun runSearch(trackName: String? = null, artistName: String? = null, q: String? = null) {
            try {
                val found = fetchSearch(trackName = trackName, artistName = artistName, q = q)
                if (found.isNotEmpty()) best = addCandidates(found)
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                if (best == null || best!!.tier < 3) throw error
            }
        }

        runSearch(trackName = searchTitle, artistName = primaryArtist)
        if (best?.tier == 4) return best

        if (best == null || best!!.tier < 4) {
            val keywordQuery = "$searchTitle $primaryArtist".trim()
            if (keywordQuery.isNotEmpty()) {
                runSearch(q = keywordQuery)
                if (best?.tier == 4) return best
            }
        }

        if (best == null) {
            val seen = mutableSetOf(foldLyricsText(primaryArtist))
            for (candidateArtist in signature.artists) {
                for (part in listOf(stripArtistTopic(candidateArtist)) + splitArtistNames(candidateArtist)) {
                    val folded = foldLyricsText(part)
                    if (part.isBlank() || folded.isEmpty() || !seen.add(folded) || (folded.length < 2 && signature.artists.size > 1) || folded in artistStopwords) {
                        continue
                    }
                    runSearch(trackName = searchTitle, artistName = part)
                    if (best != null) break
                }
                if (best != null) break
            }
        }

        return best
    }

    private suspend fun preserveUseful(previous: LyricsRow): LyricsRow {
        val currentNow = now()
        val updated = previous.copy(
            fetchedAt = currentNow,
            expiresAt = expiry(previous.status, currentNow),
            format = LYRICS_FORMAT
        )
        store.putLyrics(updated)
        return updated
    }

    private suspend fun store(id: String, status: String, text: String, lines: List<LyricsLine>, source: String): LyricsRow {
        val currentNow = now()
        val plain = if (lines.isEmpty()) text else lines.joinToString("\n") { it.text }.trim()
        val result = LyricsRow(
            id = id,
            status = status,
            plainText = plain,
            lines = Json.encodeToString(lines),
            source = source,
            fetchedAt = currentNow,
            expiresAt = expiry(status, currentNow),
            format = LYRICS_FORMAT
        )
        store.putLyrics(result)
        return result
    }

    private fun ephemeral(id: String, status: String, text: String, source: String, format: Int): LyricsRow {
        val currentNow = now()
        return LyricsRow(
            id = id,
            status = status,
            plainText = text,
            lines = "[]",
            source = source,
            fetchedAt = currentNow,
            expiresAt = currentNow,
            format = format
        )
    }

    private fun errorRow(id: String): LyricsRow =
        LyricsRow(id, "error", plainText = "No se pudieron consultar las letras. Reintenta cuando tengas conexión.")

    companion object {
        private const val LRCLIB_MIN_SPACING_MS = 300L
        private const val POSITIVE_TTL_MS = 30L * 86_400_000L
        private const val NOT_FOUND_TTL_MS = 86_400_000L

        fun isUseful(row: LyricsRow?): Boolean =
            row != null && row.status != "not_found" && row.status != "error"

        fun needsRefresh(row: LyricsRow?, song: Song, now: Long = System.currentTimeMillis()): Boolean {
            if (row == null) return true
            if (row.status == "error") return true
            if (row.format != LYRICS_FORMAT) return true
            if (row.status == "not_found") return row.expiresAt <= now
            if (song.offlineReady) return false
            return row.expiresAt <= now
        }

        internal fun expiry(status: String, now: Long): Long =
            now + if (status == "not_found") NOT_FOUND_TTL_MS else POSITIVE_TTL_MS

        internal fun parseRetryAfterSeconds(header: String?, nowMs: Long): Long {
            val trimmed = header?.trim()
            if (!trimmed.isNullOrEmpty()) {
                trimmed.toLongOrNull()?.let { if (it > 0) return it }
                runCatching {
                    val targetMs = ZonedDateTime.parse(trimmed, DateTimeFormatter.RFC_1123_DATE_TIME)
                        .toInstant().toEpochMilli()
                    val delta = ceil((targetMs - nowMs) / 1000.0).toLong()
                    if (delta > 0) return delta
                }
            }
            return 30L
        }
    }
}

/** Bounded tag readers; never load the audio body just to find lyrics. */
object EmbeddedLyrics {
    fun read(file: File): String? = runCatching {
        when (file.extension.lowercase()) {
            "mp3", "aac" -> id3(file)
            "flac" -> flac(file)
            "m4a" -> mp4(file)
            else -> null
        }
    }.getOrNull()?.trim()?.takeIf { it.isNotEmpty() }

    private fun size(bytes: ByteArray, sync: Boolean = false): Int =
        bytes.fold(0) { n, b -> (n shl if (sync) 7 else 8) or (b.toInt() and if (sync) 127 else 255) }

    private fun id3(file: File): String? = java.io.RandomAccessFile(file, "r").use { input ->
        val header = ByteArray(10); input.readFully(header)
        if (String(header, 0, 3) != "ID3") return null
        val version = header[3].toInt()
        val end = minOf(file.length(), 10L + size(header.copyOfRange(6, 10), true), 4L * 1024 * 1024)
        if (header[5].toInt() and 64 != 0) return null
        var plain: String? = null
        while (input.filePointer + 10 <= end) {
            val tag = ByteArray(10); input.readFully(tag); val length = size(tag.copyOfRange(4, 8), version == 4)
            if (length <= 0 || input.filePointer + length > end) break
            if (String(tag, 0, 4) == "USLT") {
                val bytes = ByteArray(length); input.readFully(bytes)
                val charset = when (bytes[0].toInt()) {
                    1 -> Charsets.UTF_16; 2 -> Charsets.UTF_16BE; 3 -> Charsets.UTF_8; else -> Charsets.ISO_8859_1
                }
                val decoded = String(bytes, 4, bytes.size - 4, charset)
                plain = decoded.substringAfter('\u0000', decoded)
            } else if (String(tag, 0, 4) == "SYLT") {
                val bytes = ByteArray(length); input.readFully(bytes)
                synchronizedId3(bytes)?.let { return it }
            } else {
                input.seek(input.filePointer + length)
            }
        }
        plain
    }

    private fun synchronizedId3(bytes: ByteArray): String? {
        if (bytes.size < 8 || bytes[4].toInt() != 2) return null
        val encoding = bytes[0].toInt()
        val charset = when (encoding) {
            1 -> Charsets.UTF_16; 2 -> Charsets.UTF_16BE; 3 -> Charsets.UTF_8; else -> Charsets.ISO_8859_1
        }
        val terminator = if (encoding in 1..2) 2 else 1
        var at = 6
        fun text(): String {
            val start = at
            while (at + terminator <= bytes.size && !(bytes[at] == 0.toByte() && (terminator == 1 || bytes[at + 1] == 0.toByte()))) at += terminator
            val result = String(bytes, start, at - start, charset)
            at += terminator
            return result
        }
        text() // descriptor
        val entries = mutableListOf<Pair<Long, String>>()
        while (at < bytes.size) {
            val value = text()
            if (at + 4 > bytes.size) break
            val time = size(bytes.copyOfRange(at, at + 4)).toLong() and 0xffffffffL; at += 4
            entries += time to value
        }
        if (entries.isEmpty()) return null
        fun stamp(ms: Long) = String.format(java.util.Locale.US, "%02d:%02d.%03d", ms / 60000, ms / 1000 % 60, ms % 1000)
        val breaks = entries.count { it.second.contains('\n') }
        val fragments = breaks > 0 && breaks < entries.size * .7 && entries.any { !it.second.contains('\n') && it.second.isNotBlank() }
        if (!fragments) return entries.joinToString("\n") { "[${stamp(it.first)}]${it.second}" }
        val lines = mutableListOf<String>(); var line = StringBuilder(); var start = 0L
        fun flush() { if (line.isNotEmpty()) { lines += "[${stamp(start)}]$line"; line = StringBuilder() } }
        entries.forEach { (time, value) ->
            value.split('\n').forEachIndexed { index, part ->
                if (index > 0) flush()
                if (part.isNotEmpty() || value.isEmpty()) { if (line.isEmpty()) start = time; line.append("<${stamp(time)}>$part") }
            }
        }
        flush(); return lines.joinToString("\n")
    }

    private fun flac(file: File): String? = java.io.RandomAccessFile(file, "r").use { input ->
        val signature = ByteArray(4); input.readFully(signature); if (String(signature) != "fLaC") return null
        while (input.filePointer + 4 < file.length()) {
            val flag = input.readUnsignedByte()
            val length = (input.readUnsignedByte() shl 16) or (input.readUnsignedByte() shl 8) or input.readUnsignedByte()
            if (length > 4 * 1024 * 1024) return null
            if (flag and 127 == 4) {
                val bytes = ByteArray(length); input.readFully(bytes)
                val data = java.nio.ByteBuffer.wrap(bytes).order(java.nio.ByteOrder.LITTLE_ENDIAN)
                val vendor = data.int; if (vendor < 0 || vendor > data.remaining()) return null; data.position(data.position() + vendor)
                val count = data.int
                repeat(count.coerceIn(0, 10000)) {
                    val n = data.int; if (n < 0 || n > data.remaining()) return null
                    val value = ByteArray(n); data.get(value); val tag = String(value, Charsets.UTF_8)
                    if (tag.substringBefore('=').uppercase() in setOf("LYRICS", "UNSYNCEDLYRICS")) return tag.substringAfter('=')
                }
            } else input.seek(input.filePointer + length)
            if (flag and 128 != 0) break
        }
        null
    }

    private fun mp4(file: File): String? = java.io.RandomAccessFile(file, "r").use { input ->
        fun atoms(end: Long, depth: Int): String? {
            if (depth > 8) return null
            while (input.filePointer + 8 <= end) {
                val start = input.filePointer; var length = input.readInt().toLong() and 0xffffffffL
                val type = ByteArray(4); input.readFully(type); val name = String(type, Charsets.ISO_8859_1)
                if (length == 1L) length = input.readLong()
                if (length < 8 || start + length > end) return null
                if (name in setOf("moov", "udta", "meta", "ilst", "©lyr")) {
                    if (name == "meta") input.skipBytes(4)
                    if (name == "©lyr") {
                        if (length <= 1024 * 1024) {
                            input.skipBytes(16); val bytes = ByteArray((start + length - input.filePointer).toInt()); input.readFully(bytes)
                            return String(bytes, Charsets.UTF_8)
                        }
                    } else atoms(start + length, depth + 1)?.let { return it }
                }
                input.seek(start + length)
            }
            return null
        }
        atoms(input.length(), 0)
    }
}
