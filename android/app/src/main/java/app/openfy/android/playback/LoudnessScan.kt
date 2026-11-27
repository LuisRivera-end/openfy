package app.openfy.android.playback

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Process
import androidx.work.*
import app.openfy.android.OpenfyApplication
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.withContext
import java.nio.ByteOrder
import java.util.concurrent.TimeUnit

/** Outcome of measuring one file. */
sealed interface LoudnessScanResult {
    data class Measured(val lufs: Double, val truePeakDb: Double) : LoudnessScanResult
    /** Decoded fine but nothing above the -70 LUFS gate. */
    data object Silent : LoudnessScanResult
    /** Permanently unmeasurable: no audio track or a PCM layout the meter does not read. Stored as scanned = 2. */
    data object Unsupported : LoudnessScanResult
    /** Transient failure (decoder or I/O exception). Nothing is stored, so a later pass tries again. */
    data object Failed : LoudnessScanResult
    /** Stopped on request (playback started or the worker was cancelled); nothing is stored. */
    data object Aborted : LoudnessScanResult
}

/** Decodes a local file with MediaExtractor + MediaCodec and measures it with [Bs1770Meter]. */
object LoudnessScanner {
    fun measure(path: String, shouldAbort: () -> Boolean): LoudnessScanResult {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            extractor.setDataSource(path)
            val track = (0 until extractor.trackCount).firstOrNull { extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true }
                ?: return LoudnessScanResult.Unsupported
            extractor.selectTrack(track)
            val format = extractor.getTrackFormat(track)
            codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            codec.configure(format, null, null, 0)
            codec.start()

            val info = MediaCodec.BufferInfo()
            var meter: Bs1770Meter? = null
            var encoding = AudioFormat.ENCODING_PCM_16BIT
            var channels = 0
            var scratch = DoubleArray(0)
            var inputDone = false
            var outputDone = false
            var iterations = 0
            while (!outputDone) {
                if (++iterations % 64 == 0 && shouldAbort()) return LoudnessScanResult.Aborted
                if (!inputDone) {
                    val index = codec.dequeueInputBuffer(10_000)
                    if (index >= 0) {
                        val buffer = codec.getInputBuffer(index)!!
                        val size = extractor.readSampleData(buffer, 0)
                        if (size < 0) { codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM); inputDone = true }
                        else { codec.queueInputBuffer(index, 0, size, extractor.sampleTime, 0); extractor.advance() }
                    }
                }
                val out = codec.dequeueOutputBuffer(info, 10_000)
                when {
                    out == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val outFormat = codec.outputFormat
                        channels = outFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                        val rate = outFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        encoding = if (outFormat.containsKey(MediaFormat.KEY_PCM_ENCODING)) outFormat.getInteger(MediaFormat.KEY_PCM_ENCODING) else AudioFormat.ENCODING_PCM_16BIT
                        if (encoding != AudioFormat.ENCODING_PCM_16BIT && encoding != AudioFormat.ENCODING_PCM_FLOAT) return LoudnessScanResult.Unsupported
                        if (meter == null || meter.sampleRate != rate || meter.channels != channels) {
                            // A mid-stream change of layout is not expected; measuring the first layout only is enough.
                            if (meter == null) meter = Bs1770Meter(rate, channels)
                        }
                    }
                    out >= 0 -> {
                        val buffer = codec.getOutputBuffer(out)
                        if (buffer != null && info.size > 0) {
                            if (meter == null) {
                                val outFormat = codec.outputFormat
                                channels = outFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                                meter = Bs1770Meter(outFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE), channels)
                            }
                            buffer.order(ByteOrder.nativeOrder()); buffer.position(info.offset); buffer.limit(info.offset + info.size)
                            val bytes = if (encoding == AudioFormat.ENCODING_PCM_FLOAT) 4 else 2
                            val frames = info.size / (bytes * channels)
                            if (scratch.size < frames * channels) scratch = DoubleArray(frames * channels)
                            if (encoding == AudioFormat.ENCODING_PCM_FLOAT) { val f = buffer.asFloatBuffer(); for (i in 0 until frames * channels) scratch[i] = f.get(i).toDouble() }
                            else { val s = buffer.asShortBuffer(); for (i in 0 until frames * channels) scratch[i] = s.get(i) / 32768.0 }
                            meter.add(scratch, frames)
                        }
                        codec.releaseOutputBuffer(out, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
                    }
                }
            }
            val result = meter ?: return LoudnessScanResult.Unsupported
            val lufs = result.integratedLufs() ?: return LoudnessScanResult.Silent
            return LoudnessScanResult.Measured(lufs, result.truePeakDb)
        } catch (_: Exception) {
            return LoudnessScanResult.Failed
        } finally {
            runCatching { codec?.stop() }
            runCatching { codec?.release() }
            runCatching { extractor.release() }
        }
    }
}

/**
 * Measures the loudness of local songs that arrived without ReplayGain tags. One unique, sequential worker at background
 * priority; it waits while anything is playing and never writes results for a file it had to abandon.
 */
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class LoudnessScanWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val app = applicationContext as OpenfyApplication
        val dao = app.database.library()
        var waited = 0L
        val attempts = HashMap<String, Int>()
        var transientFailure = false
        while (currentCoroutineContext().isActive) {
            val target = dao.unscanned().firstOrNull { (attempts[it.id] ?: 0) < MAX_ATTEMPTS }
                ?: return if (transientFailure && runAttemptCount < 5) Result.retry() else Result.success()
            if (!java.io.File(target.path).exists()) { dao.setLoudness(target.id, null, null, 2); continue }
            if (app.nowPlaying.value.playing) {
                if (waited >= MAX_WAIT_MS) return Result.retry()
                delay(POLL_MS); waited += POLL_MS
                continue
            }
            val outcome = withContext(Dispatchers.Default) {
                val previous = Process.getThreadPriority(Process.myTid())
                Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
                try { LoudnessScanner.measure(target.path) { app.nowPlaying.value.playing || isStopped } }
                finally { Process.setThreadPriority(previous) }
            }
            when (outcome) {
                is LoudnessScanResult.Measured -> {
                    dao.setLoudness(target.id, outcome.lufs, outcome.truePeakDb, 1)
                    app.effects.setLoudness(target.id, LoudnessInfo(outcome.lufs, outcome.truePeakDb))
                }
                LoudnessScanResult.Silent, LoudnessScanResult.Unsupported -> dao.setLoudness(target.id, null, null, 2)
                // Leave the song unscanned (0): a later worker run tries again, up to MAX_ATTEMPTS times per run.
                LoudnessScanResult.Failed -> { attempts[target.id] = (attempts[target.id] ?: 0) + 1; transientFailure = true }
                LoudnessScanResult.Aborted -> if (isStopped) return Result.retry()
            }
        }
        return Result.retry()
    }

    companion object {
        private const val MAX_ATTEMPTS = 2
        private const val POLL_MS = 15_000L
        private const val MAX_WAIT_MS = 8 * 60_000L

        /** Idempotent: a scan already queued or running is kept; it re-reads the pending list until it is empty. */
        fun schedule(context: Context) {
            val request = OneTimeWorkRequestBuilder<LoudnessScanWorker>()
                .setConstraints(Constraints.Builder().setRequiresBatteryNotLow(true).build())
                .setBackoffCriteria(BackoffPolicy.LINEAR, 1, TimeUnit.MINUTES).build()
            WorkManager.getInstance(context).enqueueUniqueWork("loudness-scan", ExistingWorkPolicy.KEEP, request)
        }
    }
}
