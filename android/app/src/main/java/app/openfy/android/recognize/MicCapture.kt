package app.openfy.android.recognize

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.SystemClock
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.buffer
import kotlinx.coroutines.flow.channelFlow
import kotlinx.coroutines.flow.flowOn

/** The UI requests RECORD_AUDIO before beginning collection. A slow network
 * consumer only needs the latest cumulative snapshot. */
@SuppressLint("MissingPermission")
internal fun microphoneSnapshots() = channelFlow {
    val minimum = AudioRecord.getMinBufferSize(SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
    if (minimum <= 0) throw MicrophoneError()
    val record = try {
        AudioRecord(MediaRecorder.AudioSource.MIC, SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT, maxOf(minimum, 8192))
    } catch (_: Exception) { throw MicrophoneError() }
    try {
        if (record.state != AudioRecord.STATE_INITIALIZED) throw MicrophoneError()
        record.startRecording()
        val deadline = SystemClock.elapsedRealtime() + 12_000
        val samples = ShortArray(MAX_SAMPLES)
        var count = 0
        var next = CHUNK
        while (count < MAX_SAMPLES && SystemClock.elapsedRealtime() < deadline) {
            currentCoroutineContext().ensureActive()
            val n = record.read(samples, count, next - count, AudioRecord.READ_NON_BLOCKING)
            if (n < 0) throw MicrophoneError()
            if (n == 0) { delay(15); continue }
            count += n
            if (count == next) {
                trySend(samples.copyOf(count))
                next += CHUNK
            }
        }
        if (count < CHUNK) throw MicrophoneError()
    } catch (_: IllegalStateException) {
        currentCoroutineContext().ensureActive()
        throw MicrophoneError()
    } finally {
        record.release()
    }
}.buffer(Channel.CONFLATED).flowOn(Dispatchers.IO)
