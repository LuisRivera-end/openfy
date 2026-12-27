package app.openfy.android.ui

import app.openfy.android.BuildConfig
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.stringPreferencesKey
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale

internal fun OpenfyStrings.releaseLabel(version: String = BuildConfig.VERSION_NAME): String =
    if (version == BuildConfig.VERSION_NAME && BuildConfig.OPENFY_STAGE == "pre-release")
        t("releaseNotes.preReleaseVersion", "version" to version) else version

internal val ReleaseNotesLastSeenPref = stringPreferencesKey("releaseNotesLastSeen")

@Serializable
internal data class ReleaseNoteItem(
    val type: String,
    val text: String,
)

/**
 * Release notes entry from `shared/release-notes.json`.
 * [intro]: an optional animated presentation shown once before the list.
 */
@Serializable
internal data class ReleaseNote(
    val version: String,
    val date: String,
    val summary: String? = null,
    val intro: String? = null,
    val items: List<ReleaseNoteItem> = emptyList(),
)

@Serializable
internal data class ReleaseNotesCatalog(
    val releases: List<ReleaseNote> = emptyList(),
)

internal data class ReleaseVersion(
    val major: Int,
    val minor: Int,
    val patch: Int,
) : Comparable<ReleaseVersion> {
    override fun compareTo(other: ReleaseVersion): Int {
        if (major != other.major) return major.compareTo(other.major)
        if (minor != other.minor) return minor.compareTo(other.minor)
        return patch.compareTo(other.patch)
    }
}

internal data class PendingReleaseNotes(
    val currentVersion: String,
    val releases: List<ReleaseNote>,
    val sinceVersion: String?,
    val intro: String?,
    val introRelease: ReleaseNote?,
    val persistSilently: Boolean,
)

/**
 * Twin of `shared/utils/release-notes.ts` and `desktop/Openfy.Core/ReleaseNotes.cs`,
 * pinned by `tests/fixtures/release-notes-contract.json`.
 */
internal object ReleaseNotes {
    private const val AssetPath = "release-notes.json"
    private val versionPattern = Regex("^(\\d{1,5})\\.(\\d{1,5})\\.(\\d{1,5})$")
    private val json = Json { ignoreUnknownKeys = true }

    val labels: Map<String, String> = mapOf(
        "new" to "Nuevo",
        "improved" to "Mejora",
        "fixed" to "Arreglo",
    )

    @Volatile
    private var cached: List<ReleaseNote>? = null

    fun loadBundled(context: Context): List<ReleaseNote> {
        cached?.let { return it }
        synchronized(this) {
            cached?.let { return it }
            val loaded = runCatching {
                context.assets.open(AssetPath).bufferedReader().use { parseCatalog(it.readText()) }
            }.getOrDefault(emptyList())
            cached = loaded
            return loaded
        }
    }

    fun parseCatalog(raw: String): List<ReleaseNote> = runCatching {
        json.decodeFromString(ReleaseNotesCatalog.serializer(), raw).releases
    }.getOrDefault(emptyList())

    /** Strips the `-debug` buildType suffix from `BuildConfig.VERSION_NAME`. */
    fun normalizeAppVersion(versionName: String): String =
        versionName.trim().removeSuffix("-debug")

    fun parseReleaseVersion(value: String?): ReleaseVersion? {
        val text = value?.trim() ?: return null
        val match = versionPattern.matchEntire(text) ?: return null
        return ReleaseVersion(
            major = match.groupValues[1].toInt(),
            minor = match.groupValues[2].toInt(),
            patch = match.groupValues[3].toInt(),
        )
    }

    /**
     * Notes to show after an update: every release in `(lastSeen, current]`, newest first;
     * only [current] when there is no valid history. Build numbers are ignored.
     */
    fun <T> releasesSince(
        releases: List<T>,
        version: (T) -> String,
        lastSeen: String?,
        current: String,
    ): List<T> {
        val now = parseReleaseVersion(current) ?: return emptyList()
        val seen = parseReleaseVersion(lastSeen)
        return releases
            .mapNotNull { release ->
                val parsed = parseReleaseVersion(version(release)) ?: return@mapNotNull null
                val keep = if (seen == null) parsed == now else parsed > seen && parsed <= now
                if (keep) release to parsed else null
            }
            .sortedByDescending { it.second }
            .map { it.first }
    }

    fun releasesSince(
        releases: List<ReleaseNote>,
        lastSeen: String?,
        current: String,
    ): List<ReleaseNote> = releasesSince(releases, { it.version }, lastSeen, current)

    /**
     * The intro to play before the notes: the newest release returned by [releasesSince]
     * that declares one, or null.
     */
    fun <T> introFor(
        releases: List<T>,
        version: (T) -> String,
        intro: (T) -> String?,
        lastSeen: String?,
        current: String,
    ): String? = releasesSince(releases, version, lastSeen, current)
        .firstNotNullOfOrNull { intro(it)?.takeIf(String::isNotEmpty) }

    fun introFor(
        releases: List<ReleaseNote>,
        lastSeen: String?,
        current: String,
    ): String? = introFor(releases, { it.version }, { it.intro }, lastSeen, current)

    /**
     * The intro to replay from Ajustes → Novedades: only that of the running version's own entry,
     * so it is exclusive to that version (shared/utils/release-notes.ts `historyIntroFor`).
     */
    fun <T> historyIntroFor(
        releases: List<T>,
        version: (T) -> String,
        intro: (T) -> String?,
        current: String,
    ): String? {
        val now = parseReleaseVersion(current) ?: return null
        return releases.firstOrNull { parseReleaseVersion(version(it)) == now }?.let(intro)?.takeIf(String::isNotEmpty)
    }

    fun historyIntroFor(releases: List<ReleaseNote>, current: String): String? =
        historyIntroFor(releases, { it.version }, { it.intro }, current)

    /**
     * True when the device shows evidence of an existing Openfy installation prior to
     * `releaseNotesLastSeen` tracking (either existing preferences or an APK update over an older install).
     */
    fun hasPreviousInstallMarker(
        context: Context,
        preferences: Preferences,
        themePreferences: Preferences,
    ): Boolean {
        if (preferences.asMap().keys.any { it != ReleaseNotesLastSeenPref }) return true
        if (themePreferences.asMap().isNotEmpty()) return true
        val info = runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.packageManager.getPackageInfo(
                    context.packageName,
                    PackageManager.PackageInfoFlags.of(0L),
                )
            } else {
                @Suppress("DEPRECATION")
                context.packageManager.getPackageInfo(context.packageName, 0)
            }
        }.getOrNull() ?: return false
        return info.lastUpdateTime > info.firstInstallTime
    }

    /**
     * Resolves what should happen on startup for the given [lastSeen] and [currentVersionName].
     *
     * - On a first install (`lastSeen == null && !hasPreviousInstall`), records the current version
     *   silently and shows nothing unless the current release declares an [ReleaseNote.intro].
     * - When there are no pending notes, records [currentVersion] silently if it differs from [lastSeen].
     * - Otherwise returns the pending notes (and optional intro) to present; the caller persists
     *   `lastSeen = currentVersion` only after the sheet is dismissed.
     */
    fun resolvePending(
        releases: List<ReleaseNote>,
        lastSeen: String?,
        currentVersionName: String,
        hasPreviousInstall: Boolean,
    ): PendingReleaseNotes? {
        val current = normalizeAppVersion(currentVersionName)
        if (parseReleaseVersion(current) == null) return null

        val pending = releasesSince(releases, lastSeen, current)
        if (pending.isEmpty()) {
            return if (lastSeen != current) {
                PendingReleaseNotes(
                    currentVersion = current,
                    releases = emptyList(),
                    sinceVersion = null,
                    intro = null,
                    introRelease = null,
                    persistSilently = true,
                )
            } else {
                null
            }
        }

        val intro = introFor(releases, lastSeen, current)
        val isFirstInstall = lastSeen == null && !hasPreviousInstall
        if (isFirstInstall && intro == null) {
            return PendingReleaseNotes(
                currentVersion = current,
                releases = emptyList(),
                sinceVersion = null,
                intro = null,
                introRelease = null,
                persistSilently = true,
            )
        }

        val introRelease = intro?.let { id -> pending.firstOrNull { it.intro == id } }
        val since = if (pending.size > 1 && parseReleaseVersion(lastSeen) != null) lastSeen else null
        return PendingReleaseNotes(
            currentVersion = current,
            releases = pending,
            sinceVersion = since,
            intro = intro,
            introRelease = introRelease,
            persistSilently = false,
        )
    }

    fun labelForType(type: String, strings: OpenfyStrings? = null): String {
        val fallback = labels[type] ?: labels.getValue("new")
        if (strings == null) return fallback
        val key = "releaseNotes.labels.$type"
        val resolved = strings.t(key)
        return if (resolved == key) fallback else resolved
    }

    fun formatDate(date: String, localeTag: String = LocaleEsMx): String = runCatching {
        val parsed = LocalDate.parse(date.trim())
        val isEnglish = localeTag.startsWith("en", ignoreCase = true)
        val locale = if (isEnglish) Locale.US else Locale.forLanguageTag("es-MX")
        val pattern = if (isEnglish) "MMMM d, yyyy" else "d 'de' MMMM 'de' yyyy"
        parsed.format(DateTimeFormatter.ofPattern(pattern, locale))
    }.getOrDefault(date)
}
