package app.openfy.android

import app.openfy.android.playback.*
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.sin

class AudioEffectsTests {
    private val fixture = Json.parseToJsonElement(javaClass.classLoader!!.getResourceAsStream("audio-effects-contract.json")!!.bufferedReader().readText()).jsonObject
    private fun JsonElement.num() = jsonPrimitive.double

    @Test fun bandsQAndPresetsMatchTheContract() {
        assertEquals(fixture.getValue("bands").jsonArray.map { it.num() }, Eq.BANDS.toList())
        assertEquals(fixture.getValue("q").num(), Eq.Q, 0.0)
        val presets = fixture.getValue("presets").jsonArray.map { it.jsonObject }
        assertEquals(presets.size, EQ_PRESETS.size)
        presets.zip(EQ_PRESETS).forEach { (expected, actual) ->
            assertEquals(expected.getValue("id").jsonPrimitive.content, actual.id)
            assertEquals(expected.getValue("name").jsonPrimitive.content, actual.name)
            assertEquals(expected.getValue("bands").jsonArray.map { it.num() }, actual.bands)
        }
    }

    @Test fun coefficientsMatchTheContract() {
        val tolerance = fixture.getValue("coefficientTolerance").num()
        for (case in fixture.getValue("coefficients").jsonArray.map { it.jsonObject }) {
            val type = when (case.getValue("type").jsonPrimitive.content) { "lowshelf" -> BiquadType.LowShelf; "highshelf" -> BiquadType.HighShelf; else -> BiquadType.Peaking }
            val c = biquadCoefficients(type, case.getValue("frequency").num(), case.getValue("gain").num(), case.getValue("q").num(), case.getValue("sampleRate").num())
            val e = case.getValue("expected").jsonObject
            assertEquals(e.getValue("b0").num(), c.b0, tolerance); assertEquals(e.getValue("b1").num(), c.b1, tolerance)
            assertEquals(e.getValue("b2").num(), c.b2, tolerance); assertEquals(e.getValue("a1").num(), c.a1, tolerance)
            assertEquals(e.getValue("a2").num(), c.a2, tolerance)
        }
    }

    @Test fun magnitudesMatchTheContract() {
        val tolerance = fixture.getValue("magnitudeToleranceDb").num()
        for (case in fixture.getValue("magnitudes").jsonArray.map { it.jsonObject }) {
            val rate = case.getValue("sampleRate").num()
            val bands = case.getValue("bands").jsonArray.map { it.num() }
            val preamp = case.getValue("preamp").num()
            for (point in case.getValue("points").jsonArray.map { it.jsonObject }) {
                val f = point.getValue("frequency").num()
                val total = preamp + bands.indices.sumOf { magnitudeDb(bandCoefficients(it, bands[it], rate), f, rate) }
                assertEquals("${case.getValue("name")} @ $f", point.getValue("expected").num(), total, tolerance)
            }
        }
    }

    @Test fun sanitizeMatchesTheContract() {
        for (case in fixture.getValue("sanitize").jsonArray.map { it.jsonObject }) {
            val actual = sanitizeAudioEffects(case["input"])
            val expected = sanitizeExpected(case.getValue("expected").jsonObject)
            assertEquals(case["name"].toString(), expected, actual)
        }
    }

    private fun sanitizeExpected(o: JsonObject): AudioEffectsSettings {
        val eq = o.getValue("equalizer").jsonObject
        return AudioEffectsSettings(
            EqualizerSettings(eq.getValue("enabled").jsonPrimitive.boolean, eq.getValue("presetId").jsonPrimitive.content,
                eq.getValue("bands").jsonArray.map { it.num() }, eq.getValue("preamp").num()),
            o.getValue("customPresets").jsonArray.map { it.jsonObject }.map { CustomPreset(it.getValue("id").jsonPrimitive.content, it.getValue("name").jsonPrimitive.content, it.getValue("bands").jsonArray.map { b -> b.num() }, it.getValue("preamp").num()) },
            o.getValue("normalize").jsonPrimitive.boolean)
    }

    @Test fun normalizationMatchesTheContract() {
        for (case in fixture.getValue("normalization").jsonArray.map { it.jsonObject }) {
            val input = case["input"] as? JsonObject
            fun field(key: String) = (input?.get(key) as? JsonPrimitive)?.takeIf { !it.isString && it !is JsonNull }?.doubleOrNull
            assertEquals(case["name"].toString(), case.getValue("expected").num(), normalizationGain(input?.let { LoudnessInfo(field("integrated"), field("truePeak")) }), 1e-12)
        }
        for (c in fixture.getValue("replayGain").jsonArray.map { it.jsonObject }) {
            val lufs = replayGainToLufs(c.getValue("trackGainDb").num())
            assertEquals(c.getValue("expectedLufs").num(), lufs, 1e-9)
            val peak = replayGainPeakToDb(c.getValue("linearPeak").num())
            assertEquals(c.getValue("expectedPeakDb").num(), peak, 1e-9)
            assertEquals(c.getValue("expectedGain").num(), normalizationGain(LoudnessInfo(lufs, peak)), 1e-12)
        }
        for (c in fixture.getValue("youtube").jsonArray.map { it.jsonObject }) {
            val lufs = youtubeLoudnessToLufs(c.getValue("loudnessDb").num())
            assertEquals(c.getValue("expectedLufs").num(), lufs, 1e-9)
            assertEquals(c.getValue("expectedGain").num(), normalizationGain(LoudnessInfo(lufs, null)), 1e-12)
        }
    }

    @Test fun editsFollowTheAutoEnableRule() {
        var s = AudioEffectsSettings.DEFAULT
        s = EqualizerEdits.selectPreset(s, "rock")
        assertTrue(s.equalizer.enabled); assertEquals("rock", s.equalizer.presetId)
        s = EqualizerEdits.setEnabled(s, false)
        s = EqualizerEdits.setBand(s, 3, 2.0)
        assertTrue(s.equalizer.enabled); assertEquals(Eq.MANUAL_PRESET_ID, s.equalizer.presetId)
        s = EqualizerEdits.setEnabled(s, false)
        s = EqualizerEdits.reset(s)
        assertFalse(s.equalizer.enabled); assertTrue(s.equalizerIsFlat)
        s = EqualizerEdits.setPreamp(s, -3.0)
        assertTrue(s.equalizer.enabled); assertEquals(-3.0, s.equalizer.preamp, 0.0)
        val saved = EqualizerEdits.save(s, "  Mío  ").getOrThrow()
        assertEquals("Mío", saved.customPresets.single().name)
        assertEquals(saved.customPresets.single().id, saved.equalizer.presetId)
        assertTrue(EqualizerEdits.save(saved, "mío").isFailure)
        assertTrue(EqualizerEdits.save(saved, "Rock").isFailure)
        assertTrue(EqualizerEdits.save(saved, "   ").isFailure)
        val deleted = EqualizerEdits.delete(saved, saved.customPresets.single().id)
        assertTrue(deleted.customPresets.isEmpty()); assertEquals(Eq.MANUAL_PRESET_ID, deleted.equalizer.presetId)
        assertEquals(s.equalizer.bands, deleted.equalizer.bands)
    }

    @Test fun settingsRoundTripThroughJson() {
        val s = EqualizerEdits.save(EqualizerEdits.selectPreset(AudioEffectsSettings.DEFAULT, "pop"), "Uno").getOrThrow().copy(normalize = true)
        assertEquals(s, sanitizeAudioEffects(s.toJson()))
        assertEquals(AudioEffectsSettings.DEFAULT, sanitizeAudioEffects("{not json"))
    }

    // ---- DSP ----

    private fun sine(frames: Int, channels: Int, freq: Double, amp: Double, rate: Int) =
        DoubleArray(frames * channels) { amp * sin(2 * PI * freq * (it / channels) / rate) }

    private fun run(engine: EffectsEngine, input: DoubleArray): DoubleArray {
        val frames = input.size / engine.channels
        val out = DoubleArray(input.size + engine.lookaheadFrames * engine.channels)
        val first = engine.process(input, frames, out)
        val tail = DoubleArray(engine.lookaheadFrames * engine.channels)
        val rest = engine.drain(tail)
        System.arraycopy(tail, 0, out, first * engine.channels, rest * engine.channels)
        assertEquals(frames, first + rest)
        return out.copyOf(input.size)
    }

    @Test fun engineIsBitExactWhenEverythingIsOff() {
        val input = sine(48000, 2, 440.0, 0.95, 48000)
        val engine = EffectsEngine(48000, 2).also { it.setEqualizer(EqParams.OFF); it.setNormalizationDb(0.0) }
        assertArrayEquals(input, run(engine, input), 0.0)
    }

    @Test fun processorCopies16BitPcmExactly() {
        val processor = EffectsAudioProcessor()
        processor.configure(androidx.media3.common.audio.AudioProcessor.AudioFormat(44100, 2, androidx.media3.common.C.ENCODING_PCM_16BIT))
        processor.flush(androidx.media3.common.audio.AudioProcessor.StreamMetadata.DEFAULT)
        val shorts = ShortArray(20000) { ((it * 7919) % 65536 - 32768).toShort() }
        val input = ByteBuffer.allocateDirect(shorts.size * 2).order(ByteOrder.nativeOrder()).also { b -> shorts.forEach { b.putShort(it) }; b.flip() }
        val received = ArrayList<Short>()
        fun collect() { val o = processor.output; while (o.remaining() >= 2) received += o.short }
        processor.queueInput(input); collect()
        processor.queueEndOfStream(); collect()
        assertEquals(shorts.toList(), received)
        assertTrue(processor.isEnded)
    }

    @Test fun unsupportedEncodingIsInactiveNotAnError() {
        val processor = EffectsAudioProcessor()
        val out = processor.configure(androidx.media3.common.audio.AudioProcessor.AudioFormat(44100, 2, androidx.media3.common.C.ENCODING_PCM_24BIT))
        assertEquals(androidx.media3.common.audio.AudioProcessor.AudioFormat.NOT_SET, out)
    }

    @Test fun equalizerAppliesTheDesignedGainAtTheBandFrequency() {
        val rate = 48000
        val engine = EffectsEngine(rate, 1)
        val gains = DoubleArray(10).also { it[5] = 6.0 }
        engine.setEqualizer(EqParams(true, 0.0, gains))
        val out = run(engine, sine(rate * 2, 1, 1000.0, 0.1, rate))
        val tail = out.copyOfRange(out.size - 4800, out.size)
        val gainDb = 20 * log10(tail.maxOf { abs(it) } / 0.1)
        assertEquals(6.0, gainDb, 0.1)
    }

    @Test fun limiterKeepsEveryFrameBelowTheCeiling() {
        val rate = 44100
        val engine = EffectsEngine(rate, 2)
        engine.setNormalizationDb(6.0)
        val input = sine(rate * 2, 2, 220.0, 0.9, rate)
        // A burst of full scale in the middle.
        for (i in rate * 2 / 2 until rate * 2 / 2 + 200) { input[i * 2] = 1.0; input[i * 2 + 1] = -1.0 }
        val out = run(engine, input)
        assertTrue(out.maxOf { abs(it) } <= dbToGain(-1.0) + 1e-12)
    }

    @Test fun normalizationGainRampsOver50Ms() {
        val rate = 48000
        val engine = EffectsEngine(rate, 1)
        engine.setNormalizationDb(0.0)
        val first = run(engine, DoubleArray(4800) { 0.1 })
        assertEquals(0.1, first.last(), 1e-12)
        engine.setNormalizationDb(-6.0)
        val out = DoubleArray(4800)
        val produced = engine.process(DoubleArray(4800) { 0.1 }, 4800, out)
        assertTrue(produced > 0)
        assertEquals(0.1 * dbToGain(-6.0), out[produced - 1], 1e-9)
        assertTrue(out[0] > out[produced / 2] && out[produced / 2] > out[produced - 1])
    }

    // ---- BS.1770 ----

    private fun measure(rate: Int, channels: Int, segments: List<Pair<Double, List<Pair<Double, Double>>>>): Bs1770Meter {
        val meter = Bs1770Meter(rate, channels)
        for ((seconds, tones) in segments) {
            val frames = Math.round(seconds * rate).toInt()
            val data = DoubleArray(frames * channels) { val (f, db) = tones[it % channels]; Math.pow(10.0, db / 20) * sin(2 * PI * f * (it / channels) / rate) }
            meter.add(data, frames)
        }
        return meter
    }

    @Test fun ebuStereoSineAtMinus23IsMinus23Lufs() {
        val meter = measure(48000, 2, listOf(10.0 to listOf(997.0 to -23.0, 997.0 to -23.0)))
        assertEquals(-23.0, meter.integratedLufs()!!, 0.1)
    }

    @Test fun monoSineAtMinus20DbfsIsMinus23Lufs() {
        assertEquals(-23.0, measure(48000, 1, listOf(10.0 to listOf(997.0 to -20.0))).integratedLufs()!!, 0.1)
    }

    @Test fun silenceHasNoLoudness() {
        val meter = Bs1770Meter(44100, 2)
        meter.add(DoubleArray(44100 * 4), 44100 * 2)
        assertNull(meter.integratedLufs())
    }

    @Test fun matchesFfmpegReferences() {
        val section = fixture.getValue("bs1770").jsonObject
        val lufsTolerance = section.getValue("lufsToleranceLu").num()
        val peakTolerance = section.getValue("truePeakToleranceDb").num()
        for (case in section.getValue("cases").jsonArray.map { it.jsonObject }) {
            val segments = case.getValue("segments").jsonArray.map { it.jsonObject }.map { s ->
                s.getValue("seconds").num() to s.getValue("channels").jsonArray.map { it.jsonObject.getValue("frequency").num() to it.jsonObject.getValue("dbfs").num() }
            }
            val meter = measure(case.getValue("sampleRate").jsonPrimitive.int, segments[0].second.size, segments)
            val name = case.getValue("name").jsonPrimitive.content
            assertEquals("$name LUFS", case.getValue("expectedLufs").num(), meter.integratedLufs()!!, lufsTolerance)
            assertEquals("$name true peak", case.getValue("expectedTruePeakDb").num(), meter.truePeakDb, peakTolerance)
        }
    }

    // ---- ReplayGain tags ----

    @Test fun readsId3Txxx() {
        fun frame(desc: String, value: String): ByteArray {
            val body = byteArrayOf(0) + desc.toByteArray(Charsets.ISO_8859_1) + byteArrayOf(0) + value.toByteArray(Charsets.ISO_8859_1)
            return "TXXX".toByteArray() + byteArrayOf(0, 0, 0, body.size.toByte(), 0, 0) + body
        }
        val body = frame("REPLAYGAIN_TRACK_GAIN", "-6.54 dB") + frame("replaygain_track_peak", "0.987654") + ByteArray(10)
        val rg = ReplayGainTags.fromPairs(ReplayGainTags.id3Frames(3, 0, body))!!
        assertEquals(-6.54, rg.trackGainDb!!, 1e-9); assertEquals(0.987654, rg.trackPeak!!, 1e-9)
    }

    @Test fun readsVorbisComments() {
        fun le(n: Int) = byteArrayOf(n.toByte(), 0, 0, 0)
        val entries = listOf("TITLE=x", "REPLAYGAIN_TRACK_GAIN=+3.10 dB", "REPLAYGAIN_TRACK_PEAK=0.5")
        var body = le(3) + "abc".toByteArray() + le(entries.size)
        for (e in entries) body += le(e.length) + e.toByteArray()
        val rg = ReplayGainTags.fromPairs(ReplayGainTags.vorbisComments(body))!!
        assertEquals(3.10, rg.trackGainDb!!, 1e-9); assertEquals(0.5, rg.trackPeak!!, 1e-9)
    }

    @Test fun readsMp4Freeform() {
        fun box(type: String, body: ByteArray) = ByteBuffer.allocate(8 + body.size).putInt(8 + body.size).put(type.toByteArray()).put(body).array()
        fun free(name: String, value: String) = box("----", box("mean", ByteArray(4) + "com.apple.iTunes".toByteArray()) +
            box("name", ByteArray(4) + name.toByteArray()) + box("data", ByteArray(8) + value.toByteArray()))
        val moov = box("udta", box("meta", ByteArray(4) + box("ilst", free("replaygain_track_gain", "-2.00 dB") + free("replaygain_track_peak", "0.8"))))
        val rg = ReplayGainTags.fromPairs(ReplayGainTags.mp4Freeform(moov))!!
        assertEquals(-2.0, rg.trackGainDb!!, 1e-9); assertEquals(0.8, rg.trackPeak!!, 1e-9)
    }

    @Test fun processorStillAppliesEffectsAfterEndOfStreamAndFlush() {
        val processor = EffectsAudioProcessor()
        val format = androidx.media3.common.audio.AudioProcessor.AudioFormat(44100, 2, androidx.media3.common.C.ENCODING_PCM_16BIT)
        processor.configure(format)
        processor.flush(androidx.media3.common.audio.AudioProcessor.StreamMetadata.DEFAULT)
        processor.setEqualizer(EqParams(true, 0.0, DoubleArray(10).also { it[5] = 12.0 }))
        fun buffer(frames: Int) = ByteBuffer.allocateDirect(frames * 4).order(ByteOrder.nativeOrder()).also { b ->
            for (i in 0 until frames) { val v = (6000 * sin(2 * PI * 1000.0 * i / 44100)).toInt().toShort(); b.putShort(v); b.putShort(v) }
            b.flip()
        }
        fun drainOutput(): List<Short> { val o = processor.output; val r = ArrayList<Short>(); while (o.remaining() >= 2) r += o.short; return r }
        processor.queueInput(buffer(512)); drainOutput()
        processor.queueEndOfStream(); drainOutput()
        processor.flush(androidx.media3.common.audio.AudioProcessor.StreamMetadata.DEFAULT)
        processor.queueInput(buffer(4096))
        val out = drainOutput() + run { processor.queueEndOfStream(); drainOutput() }
        assertEquals(4096 * 2, out.size)
        // +12 dB at 1 kHz: far above the 6000 input peak, so the chain is clearly still running (not the failed copy).
        val peak = out.takeLast(2000).maxOf { abs(it.toInt()) }
        assertTrue("peak $peak", peak > 12000)
    }

    @Test fun bandEditsAlwaysLeaveThePreset() {
        val rock = EqualizerEdits.selectPreset(AudioEffectsSettings.DEFAULT, "rock")
        val same = EqualizerEdits.setBand(rock, 0, rock.equalizer.bands[0])
        assertEquals(Eq.MANUAL_PRESET_ID, same.equalizer.presetId)
        assertEquals(Eq.MANUAL_PRESET_ID, EqualizerEdits.setPreamp(rock, 0.0).equalizer.presetId)
    }

    @Test fun presetNamesMatchTheFixture() {
        fun resource(name: String) = javaClass.classLoader!!.getResourceAsStream(name)!!.bufferedReader().readText()
        val reserved = reservedPresetNames(listOf("es-MX.json", "en-US.json").map { app.openfy.android.ui.LocaleManager.parse(resource(it)) })
        for (example in fixture.getValue("presetNames").jsonObject.getValue("cases").jsonArray.map { it.jsonObject }) {
            val customs = example.getValue("customs").jsonArray.map { it.jsonObject }
                .map { CustomPreset(it.getValue("id").jsonPrimitive.content, it.getValue("name").jsonPrimitive.content, List(Eq.BAND_COUNT) { 0.0 }, 0.0) }
            val exceptId = example["exceptId"]?.jsonPrimitive?.content
            assertEquals(example.toString(), example.getValue("taken").jsonPrimitive.boolean,
                presetNameTaken(example.getValue("name").jsonPrimitive.content, customs, reserved, exceptId))
        }
        assertEquals("clasica", presetNameKey("Cla\u0301sica"))
        assertTrue(reserved.containsAll(listOf("Plano", "Flat", "Clásica", "Classical", "Manual")))
    }

    @Test fun presetErrorsAreCodesAndDuplicatesIncludeLocalizedBuiltIns() {
        fun code(r: Result<*>) = (r.exceptionOrNull() as EqualizerException).error
        val s = AudioEffectsSettings.DEFAULT
        assertEquals(EqualizerError.NameRequired, code(EqualizerEdits.save(s, " ")))
        assertEquals(EqualizerError.Duplicate, code(EqualizerEdits.save(s, "Rock")))
        assertEquals(EqualizerError.Duplicate, code(EqualizerEdits.save(s, "Bass Booster", listOf("Bass booster"))))
        var full = s
        repeat(Eq.MAX_CUSTOM_PRESETS) { full = EqualizerEdits.save(full, "P$it").getOrThrow() }
        assertEquals(EqualizerError.Full, code(EqualizerEdits.save(full, "Otro")))
        assertEquals(EqualizerError.Missing, code(EqualizerEdits.rename(s, "nope", "X")))
    }

    @Test fun engineKeepsFiltersContinuousWhenABandIsEditedLive() {
        val rate = 48000
        val engine = EffectsEngine(rate, 1)
        val gains = DoubleArray(10).also { it[4] = 6.0 }
        engine.setEqualizer(EqParams(true, 0.0, gains))
        val input = sine(rate, 1, 500.0, 0.2, rate)
        val out = DoubleArray(input.size)
        var produced = engine.process(input, rate / 2, out)
        // Take the band to 0 dB and back: no band is dropped from the chain, so no state is stale and nothing jumps.
        gains[4] = 0.0; engine.setEqualizer(EqParams(true, 0.0, gains.copyOf()))
        produced += engine.process(input.copyOfRange(rate / 2, rate / 2 + 4800), 4800, out.also { })
        gains[4] = 6.0; engine.setEqualizer(EqParams(true, 0.0, gains.copyOf()))
        val more = DoubleArray(9600)
        val n = engine.process(sine(9600, 1, 500.0, 0.2, rate), 9600, more)
        var maxStep = 0.0
        for (i in 1 until n) maxStep = maxOf(maxStep, abs(more[i] - more[i - 1]))
        assertTrue("step $maxStep", maxStep < 0.1)
        assertTrue(produced > 0)
    }
}
