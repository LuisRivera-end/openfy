package app.openfy.android.lyrics

import java.text.Normalizer
import java.util.Locale
import kotlin.math.floor

/**
 * "Scenes" Big Picture: kinetic word-by-word lyrics over a generative scene that changes per song section.
 * Twin of `shared/utils/kinetic.ts` and `Openfy.Core/Kinetic.cs`, pinned by `tests/fixtures/kinetic-lyrics-contract.json`.
 */

enum class BigPictureStyle(val value: String) {
    Classic("classic"),
    Scenes("scenes")
}

enum class SceneName(val value: String) {
    Aurora("aurora"),
    Relief("relief"),
    Contours("contours")
}

enum class WordStyle(val value: String) {
    Plain("plain"),
    Accent("accent"),
    Icon("icon"),
    Box("box")
}

enum class LyricIcon(val value: String) {
    Star("star"),
    Sparkle("sparkle"),
    Heart("heart"),
    BrokenHeart("brokenHeart"),
    Moon("moon"),
    Sun("sun"),
    Fire("fire"),
    Bolt("bolt"),
    Drop("drop"),
    Cloud("cloud"),
    Snow("snow"),
    Wave("wave"),
    Leaf("leaf"),
    Flower("flower"),
    Butterfly("butterfly"),
    Planet("planet"),
    Globe("globe"),
    Wing("wing"),
    Eye("eye"),
    Lips("lips"),
    Ghost("ghost"),
    Skull("skull"),
    Crown("crown"),
    Diamond("diamond"),
    Infinity("infinity"),
    Hourglass("hourglass"),
    Key("key"),
    Lock("lock"),
    Music("music"),
    Vinyl("vinyl"),
    Mic("mic"),
    Wine("wine"),
    Home("home");

    companion object {
        private val byValue = entries.associateBy { it.value }
        fun fromValue(value: String?): LyricIcon? = value?.let { byValue[it] }
    }
}

val BIG_PICTURE_STYLES: List<BigPictureStyle> = BigPictureStyle.entries
val SCENES: List<SceneName> = SceneName.entries
val WORD_STYLES: List<WordStyle> = WordStyle.entries

object BIG_PICTURE_SCENES {
    /** Word entrance animation. */
    const val wordInMs: Int = 180
    /** Cross-fade between two scenes. */
    const val sceneFadeMs: Int = 1200
    /** A silence this long (seconds) splits the stack and starts a new section. */
    const val gap: Double = 3.5
    /** The last sung word stays on screen this long after it ends. */
    const val linger: Double = 1.5
    /** The next word is announced this long before it is sung when nothing is on screen. */
    const val lead: Double = 1.0
    /** A section also ends after this many lines. */
    const val sectionLines: Int = 8
    /** Interpolated words last at least this long. */
    const val minWord: Double = 0.12
    /** Interpolated lines are capped to this much time per word. */
    const val maxWordPerToken: Double = 0.9
    /** Interpolated lines without an end or next line use this much time per word. */
    const val defaultWordPerToken: Double = 0.4
}

/** Unknown or missing stored values fall back to the classic layout (old state files). */
fun bigPictureStyle(value: Any?): BigPictureStyle =
    if (value == BigPictureStyle.Scenes.value) BigPictureStyle.Scenes else BigPictureStyle.Classic

/** 32-bit FNV-1a over the UTF-8 bytes; identical in TypeScript and C#. */
fun fnv1a(value: String): Long {
    var hash = 0x811c9dc5.toInt()
    for (byte in value.toByteArray(Charsets.UTF_8)) {
        hash = hash xor (byte.toInt() and 0xFF)
        hash *= 0x01000193
    }
    return hash.toLong() and 0xFFFFFFFFL
}

// Match JS Math.round(x * 1000) / 1000, which rounds .5 toward +infinity (not banker's rounding).
private fun roundMs(value: Double): Double = floor(value * 1000.0 + 0.5) / 1000.0

private val whitespaceRun = Regex("\\s+")
private val letterOrDigit = Regex("[\\p{L}\\p{N}]")
private val combiningMarks = Regex("\\p{Mn}+")
private val outerPunct = Regex("^[^\\p{L}\\p{N}]+|[^\\p{L}\\p{N}]+$")
private val possessiveS = Regex("['’]s$")
private val styleWeights = intArrayOf(0, 0, 0, 0, 0, 1, 1, 1, 3, 3)

private val lyricIconByTerm: Map<String, LyricIcon> = buildMap {
    fun add(icon: LyricIcon, vararg terms: String) {
        for (term in terms) put(term, icon)
    }
    add(LyricIcon.Star, "star", "stars", "starlight", "starry", "superstar", "estrella", "estrellas", "estelar", "lucero")
    add(LyricIcon.Sparkle, "magic", "shine", "shining", "glow", "sparkle", "sparkles", "magia", "brillar", "brillo", "destello", "destellos")
    add(LyricIcon.Heart, "heart", "hearts", "heartbeat", "love", "loves", "loved", "lover", "lovers", "loving", "corazon", "corazones", "amor", "amores", "latido", "latidos")
    add(LyricIcon.BrokenHeart, "heartbreak", "heartbroken", "heartache", "desamor")
    add(LyricIcon.Moon, "moon", "moonlight", "moonbeam", "luna", "lunar", "lunita")
    add(LyricIcon.Sun, "sun", "sunshine", "sunlight", "sunrise", "sunset", "sol", "soleado", "amanecer", "atardecer")
    add(LyricIcon.Fire, "fire", "fires", "flame", "flames", "burn", "burning", "fuego", "llama", "llamas", "ardiendo")
    add(LyricIcon.Bolt, "lightning", "thunder", "electric", "spark", "sparks", "rayo", "rayos", "trueno", "truenos", "relampago", "chispa", "chispas")
    add(LyricIcon.Drop, "rain", "raining", "rainy", "raindrop", "raindrops", "tear", "tears", "teardrop", "lluvia", "llover", "gota", "gotas", "lagrima", "lagrimas")
    add(LyricIcon.Cloud, "cloud", "clouds", "cloudy", "nube", "nubes", "nublado")
    add(LyricIcon.Snow, "snow", "snowing", "ice", "frozen", "winter", "nieve", "hielo", "congelado", "invierno")
    add(LyricIcon.Wave, "wave", "waves", "ocean", "sea", "tide", "ola", "olas", "oceano", "mar", "marea")
    add(LyricIcon.Leaf, "leaf", "leaves", "tree", "forest", "autumn", "hoja", "hojas", "arbol", "bosque", "otono")
    add(LyricIcon.Flower, "flower", "flowers", "rose", "roses", "flor", "flores", "rosa", "rosas")
    add(LyricIcon.Butterfly, "butterfly", "butterflies", "mariposa", "mariposas")
    add(LyricIcon.Planet, "planet", "planets", "universe", "galaxy", "space", "cosmos", "orbit", "planeta", "planetas", "universo", "galaxia", "espacio", "orbita")
    add(LyricIcon.Globe, "world", "earth", "globe", "mundo", "tierra")
    add(LyricIcon.Wing, "wing", "wings", "angel", "angels", "fly", "flying", "ala", "alas", "angeles", "volar", "vuelo")
    add(LyricIcon.Eye, "eye", "eyes", "gaze", "ojo", "ojos", "mirada")
    add(LyricIcon.Lips, "kiss", "kisses", "kissing", "lips", "beso", "besos", "besar", "labios")
    add(LyricIcon.Ghost, "ghost", "ghosts", "phantom", "spirit", "fantasma", "fantasmas", "espectro")
    add(LyricIcon.Skull, "skull", "skulls", "bones", "calavera", "huesos")
    add(LyricIcon.Crown, "crown", "king", "queen", "corona", "rey", "reina")
    add(LyricIcon.Diamond, "diamond", "diamonds", "gem", "diamante", "diamantes", "joya")
    add(LyricIcon.Infinity, "infinity", "infinite", "forever", "endless", "eternal", "eternity", "infinito", "siempre", "eterno", "eternidad")
    add(LyricIcon.Hourglass, "midnight", "clock", "hourglass", "medianoche", "reloj")
    add(LyricIcon.Key, "key", "keys", "unlock", "llave", "llaves", "clave")
    add(LyricIcon.Lock, "lock", "locked", "cage", "chain", "chains", "candado", "jaula", "cadena", "cadenas")
    add(LyricIcon.Music, "music", "song", "songs", "melody", "sing", "singing", "musica", "cancion", "canciones", "melodia", "cantar", "ritmo", "rhythm")
    add(LyricIcon.Vinyl, "vinyl", "record", "stereo", "radio", "vinilo", "disco")
    add(LyricIcon.Mic, "mic", "microphone", "voice", "scream", "microfono", "voz", "grito", "gritar")
    add(LyricIcon.Wine, "wine", "champagne", "cheers", "toast", "vino", "copa", "brindis", "brindar")
    add(LyricIcon.Home, "home", "house", "casa", "hogar")
}

/** Strips diacritics, outer punctuation, and English possessive 's for bilingual icon matching. */
fun normalizeLyricToken(raw: String): String {
    val stripped = Normalizer.normalize(raw, Normalizer.Form.NFD)
        .replace(combiningMarks, "")
        .lowercase(Locale.ROOT)
        .replace(outerPunct, "")
    return stripped.replace(possessiveS, "").replace(outerPunct, "")
}

/** Semantic icon matching one lyric token, or null when the word should use plain/accent/box. */
fun lyricIcon(raw: String): LyricIcon? {
    val token = normalizeLyricToken(raw)
    return if (token.isNotEmpty()) lyricIconByTerm[token] else null
}

private fun wordWeight(token: String): Int = maxOf(1, letterOrDigit.findAll(token).count())

data class TimedWord(
    val text: String,
    val time: Double,
    val end: Double
)

data class KineticWord(
    val text: String,
    val time: Double,
    val end: Double,
    val line: Int,
    val word: Int,
    val style: WordStyle,
    val icon: LyricIcon? = null
)

/**
 * Words of one line with start and end. Real word timing is kept (ends follow `activeLyricsWord`);
 * otherwise the line's span is split across whitespace tokens: each gets `minWord`, the rest by letter count.
 */
fun interpolateWords(line: LyricsLine, nextTime: Double?): List<TimedWord> {
    if (line.words.isNotEmpty()) {
        val words = line.words
        return words.mapIndexedNotNull { i, word ->
            val trimmed = word.text.trim()
            if (trimmed.isEmpty()) return@mapIndexedNotNull null
            val nextStart = words.getOrNull(i + 1)?.time
            val end = if (word.end != null) {
                if (nextStart != null) minOf(word.end, nextStart) else word.end
            } else {
                nextStart ?: line.end ?: nextTime ?: (word.time + 1.0)
            }
            TimedWord(
                text = trimmed,
                time = roundMs(word.time),
                end = roundMs(maxOf(word.time, end))
            )
        }
    }
    val tokens = line.text.split(whitespaceRun).filter { it.isNotEmpty() }
    if (tokens.isEmpty()) return emptyList()
    val n = tokens.size
    val minWord = BIG_PICTURE_SCENES.minWord
    val maxWordPerToken = BIG_PICTURE_SCENES.maxWordPerToken
    val defaultWordPerToken = BIG_PICTURE_SCENES.defaultWordPerToken
    val upper = line.end ?: nextTime ?: (line.time + defaultWordPerToken * n)
    val span = minOf(maxWordPerToken * n, maxOf(minWord * n, upper - line.time))
    val weights = tokens.map(::wordWeight)
    val total = weights.sum()
    val spare = span - minWord * n
    var cursor = line.time
    return tokens.mapIndexed { i, text ->
        val time = cursor
        cursor += minWord + spare * weights[i] / total
        TimedWord(
            text = text,
            time = roundMs(time),
            end = roundMs(if (i == n - 1) line.time + span else cursor)
        )
    }
}

/** Every word of the song in order, with its deterministic/semantic style. Empty lines (instrumental markers) have none. */
fun kineticWords(lines: List<LyricsLine>, trackId: String): List<KineticWord> {
    val result = mutableListOf<KineticWord>()
    lines.forEachIndexed { lineIndex, line ->
        val nextTime = lines.subList(lineIndex + 1, lines.size).firstOrNull { it.time > line.time }?.time
        interpolateWords(line, nextTime).forEachIndexed { wordIndex, word ->
            val prev = result.lastOrNull()
            val matched = lyricIcon(word.text)
            if (matched != null) {
                val isRepeat = prev?.style == WordStyle.Icon
                result.add(
                    KineticWord(
                        text = word.text,
                        time = word.time,
                        end = word.end,
                        line = lineIndex,
                        word = wordIndex,
                        style = if (isRepeat) WordStyle.Accent else WordStyle.Icon,
                        icon = if (isRepeat) null else matched
                    )
                )
            } else {
                var style = WORD_STYLES[styleWeights[(fnv1a("$trackId:$lineIndex:$wordIndex") % 10L).toInt()]]
                if (style == WordStyle.Box && prev?.style == WordStyle.Box) {
                    style = WordStyle.Accent
                }
                result.add(
                    KineticWord(
                        text = word.text,
                        time = word.time,
                        end = word.end,
                        line = lineIndex,
                        word = wordIndex,
                        style = style
                    )
                )
            }
        }
    }
    return result
}

data class KineticStack(
    val prev: KineticWord?,
    val current: KineticWord?,
    val next: KineticWord?,
    /** 0..1 across the current word. */
    val progress: Double
)

/**
 * The three words on screen: the sung one, and its neighbours unless a `gap` silence separates them.
 * The sung word lingers after its end; with nothing on screen the next word is announced `lead` seconds early.
 */
fun kineticStack(words: List<KineticWord>, position: Double): KineticStack {
    val gap = BIG_PICTURE_SCENES.gap
    val linger = BIG_PICTURE_SCENES.linger
    val lead = BIG_PICTURE_SCENES.lead
    var low = 0
    var high = words.lastIndex
    var found = -1
    while (low <= high) {
        val middle = (low + high) ushr 1
        if (words[middle].time <= position) {
            found = middle
            low = middle + 1
        } else {
            high = middle - 1
        }
    }
    val current = if (found >= 0 && position - words[found].end <= linger) words[found] else null
    if (current == null) {
        val upcoming = words.getOrNull(found + 1)
        return KineticStack(
            prev = null,
            current = null,
            next = if (upcoming != null && upcoming.time - position <= lead) upcoming else null,
            progress = 0.0
        )
    }
    val before = words.getOrNull(found - 1)
    val after = words.getOrNull(found + 1)
    val duration = current.end - current.time
    return KineticStack(
        prev = if (before != null && current.time - before.end < gap) before else null,
        current = current,
        next = if (after != null && after.time - current.end < gap) after else null,
        progress = if (duration <= 0.0) 1.0 else ((position - current.time) / duration).coerceIn(0.0, 1.0)
    )
}

data class SceneSection(
    val index: Int,
    val start: Double,
    val scene: SceneName
)

/**
 * Song sections: a new one starts after a `gap` silence between lines or every `sectionLines` lines.
 * Scenes rotate from an offset derived from the track id; without lines the whole song is section 0.
 */
fun sceneSections(words: List<KineticWord>, trackId: String): List<SceneSection> {
    val offset = (fnv1a(trackId) % SCENES.size.toLong()).toInt()
    fun scene(index: Int): SceneName = SCENES[(offset + index) % SCENES.size]
    val sections = mutableListOf(SceneSection(index = 0, start = 0.0, scene = scene(0)))
    var lines = 0
    var lastLine = -1
    var lastEnd = Double.NEGATIVE_INFINITY
    for (word in words) {
        if (word.line == lastLine) {
            lastEnd = word.end
            continue
        }
        if (lastLine >= 0 && (word.time - lastEnd >= BIG_PICTURE_SCENES.gap || lines >= BIG_PICTURE_SCENES.sectionLines)) {
            sections.add(SceneSection(index = sections.size, start = word.time, scene = scene(sections.size)))
            lines = 0
        }
        lines++
        lastLine = word.line
        lastEnd = word.end
    }
    return sections
}

/** The section playing at `position`. */
fun sceneAt(sections: List<SceneSection>, position: Double): SceneSection {
    var found = sections[0]
    for (section in sections) {
        if (section.start <= position) found = section
    }
    return found
}
