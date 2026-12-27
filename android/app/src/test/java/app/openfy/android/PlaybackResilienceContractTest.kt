package app.openfy.android

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Source-contract guards for the Media3 SQLite isolation, playback cache fallback,
 * YouTube timeout resilience, and polyfills fast-path fixes.
 */
class PlaybackResilienceContractTest {

    private fun readSource(relativePath: String): String {
        val candidates = listOf(
            File(relativePath),
            File("app/$relativePath"),
            File("../$relativePath"),
        )
        val file = candidates.firstOrNull { it.isFile }
            ?: error("Could not locate source file $relativePath from ${File(".").absolutePath}")
        return file.readText()
    }

    @Test
    fun openfyApplicationAndDownloadsShareOneWalDatabaseProviderAndIsolateMotionCache() {
        val appSource = readSource("src/main/java/app/openfy/android/OpenfyApplication.kt")
        val downloadsSource = readSource("src/main/java/app/openfy/android/downloads/Downloads.kt")

        assertTrue(
            "OpenfyApplication must define a shared downloadsDatabaseProvider",
            appSource.contains("downloadsDatabaseProvider by lazy { ExoDatabaseProvider(this, StandaloneDatabaseProvider.DATABASE_NAME) }"),
        )
        assertTrue(
            "OpenfyApplication must isolate motionVideoCache onto exoplayer_motion.db",
            appSource.contains("ExoDatabaseProvider(this, \"exoplayer_motion.db\")"),
        )
        assertFalse(
            "OpenfyApplication must not instantiate StandaloneDatabaseProvider directly",
            appSource.contains("StandaloneDatabaseProvider(this)"),
        )
        assertFalse(
            "Downloads must not instantiate its own StandaloneDatabaseProvider",
            downloadsSource.contains("StandaloneDatabaseProvider("),
        )
        assertTrue(
            "Downloads must share app.downloadsDatabaseProvider",
            downloadsSource.contains("app.downloadsDatabaseProvider"),
        )
        assertTrue(
            "audioFactory must set FLAG_IGNORE_CACHE_ON_ERROR so cache init errors never block playback",
            appSource.contains("FLAG_IGNORE_CACHE_ON_ERROR"),
        )
        assertTrue(
            "audioFactory must separate playback streaming (writeCacheMetadata=false) from downloads",
            appSource.contains("writeCacheMetadata=false") && appSource.contains("writeCacheMetadata=true"),
        )
        assertTrue(
            "audioFactory must route local URIs directly without touching SimpleCache",
            appSource.contains("SchemeRoutingDataSource"),
        )
    }

    @Test
    fun youtubeDataSourcePassesTimeoutInternallyWithoutDestructiveOuterWithTimeout() {
        val source = readSource("src/main/java/app/openfy/android/playback/YouTubeDataSource.kt")
        assertFalse(
            "YouTubeDataSource must not wrap provider.call in an outer withTimeout that kills the QuickJS VM",
            source.contains("withTimeout("),
        )
        assertTrue(
            "YouTubeDataSource must pass timeoutMillis into provider.call",
            source.contains("timeoutMillis = RESOLVE_TIMEOUT_MS"),
        )
    }

    @Test
    fun polyfillsDecodesFetchTextDirectlyFromBase64WithoutByteByByteLoop() {
        val polyfills = readSource("../provider-js/polyfills.js")
        assertTrue(
            "fetch() should preserve result.base64 on Response for zero-loop text() decoding",
            polyfills.contains("_base64:result.base64") || polyfills.contains("_base64: result.base64"),
        )
        assertTrue(
            "Response.text() must decode _base64 directly via __utf8",
            polyfills.contains("if (this._base64 != null) return __utf8(this._base64, false)"),
        )
    }
}
