package app.openfy.android

import android.net.Uri
import android.util.Log
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.FileDataSource
import androidx.media3.datasource.TransferListener
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import app.openfy.android.playback.MixScanResult
import app.openfy.android.playback.MixScanner
import app.openfy.android.playback.StreamMixSource
import java.io.File
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Opt-in: `-e mixFile <fragmented m4a longer than 3 min>` decodes a local copy with the platform extractor;
 * `-e mixVideoId <id>` uses YouTube.
 */
@RunWith(AndroidJUnit4::class)
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class StreamMixTest {
    private val args = InstrumentationRegistry.getArguments()

    /** Serves the file for any URI and counts the bytes requested. */
    private class Counting(private val file: File, private val count: (Int) -> Unit) : DataSource {
        private val source = FileDataSource()
        override fun addTransferListener(listener: TransferListener) = Unit
        override fun open(spec: DataSpec) = source.open(spec.buildUpon().setUri(Uri.fromFile(file)).build())
        override fun read(buffer: ByteArray, offset: Int, length: Int) = source.read(buffer, offset, length).also { if (it > 0) count(it) }
        override fun getUri(): Uri? = source.uri
        override fun close() = source.close()
    }

    private fun analyze(factory: DataSource.Factory, id: String): MixScanResult.Measured {
        val start = System.currentTimeMillis()
        val result = StreamMixSource(factory, id) { true }.use { MixScanner.analyzeStream(it) { false } }
        Log.i("StreamMixTest", "$id ms=${System.currentTimeMillis() - start} $result")
        assertTrue(result.toString(), result is MixScanResult.Measured)
        return result as MixScanResult.Measured
    }

    @Test fun readsOnlyTheHeadAndTailOfAFragmentedFile() {
        val path = args.getString("mixFile")
        assumeTrue(path != null)
        val file = File(path!!)
        var read = 0L
        val analysis = analyze({ Counting(file) { read += it } }, "fixture").analysis
        Log.i("StreamMixTest", "read=$read of ${file.length()}")
        assertNotNull(analysis.outroFadeStartMs)
        assertTrue("read $read of ${file.length()}", read < file.length() * 3 / 4)
    }

    @Test fun analyzesARealStream() {
        val id = args.getString("mixVideoId")
        assumeTrue(id != null)
        val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as OpenfyApplication
        assertNotNull(analyze(app.audioFactory, id!!).analysis.outroFadeStartMs)
    }
}
