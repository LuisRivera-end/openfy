package app.openfy.android.ui

internal typealias ContactLine = Pair<String, String>

/**
 * Contact email rules (bug report and suggestion). Pinned by tests/fixtures/contact-report-contract.json.
 * The mailto length limit does not apply here: Android receives the text as an intent extra.
 */
internal object ContactReport {
    const val Address = "leliezerrivera@gmail.com"
    const val MaxLogChars = 256 * 1024
    private const val MaxErrors = 5
    private const val MaxErrorChars = 160

    /** The subject stays in Spanish in every language so the recipient can filter it. */
    val platforms = listOf("Web", "PWA", "Windows", "Android", "iOS", "macOS")
    val areas = linkedMapOf(
        "playback" to "Reproducción", "downloads" to "Descargas", "lyrics" to "Letras", "mixup" to "Mixup",
        "sync" to "Sincronización", "search" to "Búsqueda", "appearance" to "Apariencia",
        "updates" to "Actualizaciones", "other" to "Otro",
    )
    val frequencies = listOf("always", "sometimes", "once")

    private val redactions = listOf(
        """https?://[^\s"'<>)\]\\]*googlevideo\.com[^\s"'<>)\]\\]*""" to "https://<googlevideo>",
        """(https?://)[^\s/@"'<>\\]+@""" to "$1",
        """(https?://[^\s"'<>)\]?#\\]+)[?#](?!<)[^\s"'<>)\]\\]*""" to "$1?<redacted>",
        """Bearer[ \t]+[A-Za-z0-9._~+/=-]+""" to "Bearer <redacted>",
        """\b(sig|signature|token|key|password|secret|cookie|authorization)(["\\]*[ \t]*[=:][ \t]*["\\]*)[^\s&,;"'<>)\]\\}]+""" to "$1$2<redacted>",
        """[A-Z0-9._%+-]+@[A-Z0-9-]+(?:\.[A-Z0-9-]+)*\.[A-Z]{2,}\b""" to "<email>",
        """((?:[A-Z]:)?[\\/]+(?:Users|home)[\\/]+)(?:[^\\/"'\r\n:<>|]+(?=[\\/])|[^\\/\s"':<>|]+)""" to "$1<user>",
        """\b[A-Z0-9-]+(?:\.[A-Z0-9-]+)*\.(?:ts\.net|local)\b""" to "<host>",
        """(?<![\d.])(?!127\.0\.0\.1(?!\d))(?:(?:25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])\.){3}(?:25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])(?![\d.]*\d)""" to "<ip>",
        """(?<![\w:])(?:fe80|f[cd][0-9a-f]{2}|2[0-9a-f]{3}):[0-9a-f:]*[0-9a-f](?:%\w+)?""" to "<ip>",
    ).map { (pattern, replacement) -> Regex(pattern, RegexOption.IGNORE_CASE) to replacement }
    private val errorLine = Regex(""" [EW]/[\w.]+: """)

    /** Removes signed links, credentials, addresses and the account name from a log. */
    fun redact(text: String): String = redactions.fold(text) { result, (pattern, replacement) -> pattern.replace(result, replacement) }

    fun subject(bug: Boolean, area: String, platform: String, version: String, build: String): String =
        "[Openfy] " + (if (bug) "Error · ${areas.getValue(area)}" else "Mejora") + " · $platform $version ($build)"

    /** Answers under their questions; unanswered questions are left out. */
    fun message(fields: List<ContactLine>): String =
        fields.filter { it.second.isNotBlank() }.joinToString("\n\n") { (label, value) -> "$label\n${value.trim()}" }

    private fun technicalText(lines: List<ContactLine>) =
        lines.filter { it.second.isNotBlank() }.joinToString("\n") { (label, value) -> "$label: ${value.trim()}" }

    /** Keeps the end of a long log, starting on a whole line. */
    fun tail(text: String, limit: Int = MaxLogChars): String =
        if (text.length <= limit) text else text.takeLast(limit).let { it.substring(it.indexOf('\n') + 1) }

    /** The last failures of a log, for the summary inside the email. */
    fun recentErrors(text: String): List<String> = text.lines()
        .filter { "\"outcome\":\"failed\"" in it || errorLine.containsMatchIn(it) }
        .takeLast(MaxErrors)
        .map { line ->
            val clean = redact(line.trim())
            clean.substring(0, clean.offsetByCodePoints(0, minOf(MaxErrorChars, clean.codePointCount(0, clean.length))))
        }

    private fun join(blocks: List<String>) = blocks.filter { it.isNotEmpty() }.joinToString("\n\n")

    /** The attached file. */
    fun report(subject: String, message: String, technical: List<ContactLine>, logs: List<ContactLine>): String =
        join(listOf(subject, message, technicalText(technical)) + logs.map { (title, text) -> "--- $title ---\n${text.trim().ifEmpty { "-" }}" }) + "\n"

    /** The text of the email. */
    fun body(message: String, technical: List<ContactLine>, errors: List<String>): String =
        join(listOf(message, technicalText(technical), errors.joinToString("\n")))
}
