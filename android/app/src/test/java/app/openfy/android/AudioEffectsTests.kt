package app.openfy.android

import app.openfy.android.playback.*
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.sin
import kotlin.math.sqrt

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
            o.getValue("normalize").jsonPrimitive.boolean,
            sanitizeTransitionMode(o["transitionMode"]?.jsonPrimitive?.contentOrNull),
            sanitizeCrossfadeSeconds(o["crossfadeSeconds"]?.jsonPrimitive?.doubleOrNull),
            (o["smartDuration"] as? JsonPrimitive)?.takeIf { it !is JsonNull && !it.isString }?.booleanOrNull ?: MixConstants.DEFAULT_SMART_DURATION,
        )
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
        val s = EqualizerEdits.save(EqualizerEdits.selectPreset(AudioEffectsSettings.DEFAULT, "pop"), "Uno")
            .getOrThrow()
            .copy(normalize = true)
            .withTransitionMode(TransitionMode.Automix)
            .withCrossfadeSeconds(8.3)
            .withSmartDuration(false)
        assertEquals(TransitionMode.Automix, s.transitionMode)
        assertEquals(8.5, s.crossfadeSeconds, 0.0)
        assertFalse(s.smartDuration)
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

    /** The direct copy used while every effect is off must be indistinguishable from the full chain, switches included. */
    @Test fun directCopyMatchesTheFullChainAcrossLiveChanges() {
        for (channels in 1..2) {
            val rate = 44100
            val format = androidx.media3.common.audio.AudioProcessor.AudioFormat(rate, channels, androidx.media3.common.C.ENCODING_PCM_16BIT)
            val processor = EffectsAudioProcessor()
            processor.configure(format)
            processor.flush(androidx.media3.common.audio.AudioProcessor.StreamMetadata.DEFAULT)
            val reference = EffectsEngine(rate, channels).also { it.setEqualizer(EqParams.OFF); it.setNormalizationDb(0.0) }
            val eq = EqParams(true, -2.0, DoubleArray(10) { if (it % 2 == 0) 4.0 else -3.0 })
            val random = java.util.Random(7)
            val expected = ArrayList<Short>()
            val received = ArrayList<Short>()
            fun collect() { val o = processor.output; while (o.remaining() >= 2) received += o.short }
            val resting = HashSet<Int>()
            repeat(900) { step ->
                when (step) {
                    200 -> { processor.setEqualizer(eq); reference.setEqualizer(eq) }
                    350 -> { processor.setEqualizer(EqParams.OFF); reference.setEqualizer(EqParams.OFF) }
                    500 -> { processor.setTrackGainDb(5.0); reference.setNormalizationDb(5.0) }
                    600 -> { processor.setTrackGainDb(0.0); reference.setNormalizationDb(0.0) }
                    700 -> { processor.setForceLimiter(true); reference.setForceLimiter(true) }
                    720 -> { processor.setForceLimiter(false); reference.setForceLimiter(false) }
                }
                if (reference.transparent) resting += step
                // Shorter and longer than the delay line. The limiter takes about 2 s to release, so each state lasts longer.
                val frames = 1 + random.nextInt(if (step % 3 == 0) 60 else 4000)
                val shorts = ShortArray(frames * channels) { (random.nextInt(65536) - 32768).toShort() }
                val input = ByteBuffer.allocateDirect(shorts.size * 2).order(ByteOrder.nativeOrder())
                shorts.forEach { input.putShort(it) }
                input.flip()
                processor.queueInput(input)
                assertEquals(0, input.remaining())
                collect()
                val out = DoubleArray(shorts.size)
                val produced = reference.process(DoubleArray(shorts.size) { shorts[it] / 32768.0 }, frames, out)
                for (i in 0 until produced * channels) expected += toPcm16(out[i])
            }
            processor.queueEndOfStream(); collect()
            val tail = DoubleArray(reference.lookaheadFrames * channels)
            val rest = reference.drain(tail)
            for (i in 0 until rest * channels) expected += toPcm16(tail[i])
            // The copy comes back after every effect is switched off again.
            assertTrue("$resting", resting.containsAll(listOf(199, 499, 699, 899)))
            assertTrue((210..349).none { it in resting } && (501..599).none { it in resting })
            assertEquals(expected, received)
        }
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

    // ---- Mix transition DSP ----

    private fun dualTone(frames: Int, channels: Int, freqA: Double, freqB: Double, ampEach: Double, rate: Int) =
        DoubleArray(frames * channels) {
            val f = it / channels
            val t = f.toDouble() / rate
            ampEach * (sin(2 * PI * freqA * t) + sin(2 * PI * freqB * t))
        }

    private fun toneAmplitude(samples: DoubleArray, channels: Int, fromFrame: Int, toFrame: Int, freq: Double, rate: Int, ch: Int = 0): Double {
        val n = toFrame - fromFrame
        var re = 0.0
        var im = 0.0
        val step = 2.0 * PI * freq / rate
        for (i in 0 until n) {
            val s = samples[(fromFrame + i) * channels + ch]
            val angle = step * i
            re += s * cos(angle)
            im -= s * sin(angle)
        }
        return 2.0 * sqrt(re * re + im * im) / n
    }

    @Test fun bassSwapAttenuates80HzAndPreserves2kHzForOutgoingAndIncoming() {
        val rate = 48000
        val amp = 0.35
        val durationSec = 6.0
        val totalFrames = (durationSec * rate).toInt()
        val input = dualTone(totalFrames + rate, 2, 80.0, 2000.0, amp, rate)

        // Outgoing deck: check at progress ~0.76 (where bass is cut by -18 dB)
        val outEngine = EffectsEngine(rate, 2)
        outEngine.setMixTransition(MixTransitionSpec(MixTransitionRole.Outgoing, durationSec, bassSwap = true))
        val outRendered = run(outEngine, input)
        assertTrue(outRendered.all { it.isFinite() })
        val outFrom = (0.76 * totalFrames).toInt()
        val outTo = outFrom + 2400
        val out80 = toneAmplitude(outRendered, 2, outFrom, outTo, 80.0, rate)
        val out2000 = toneAmplitude(outRendered, 2, outFrom, outTo, 2000.0, rate)
        val outBassDiffDb = 20.0 * log10(out80 / out2000)
        assertTrue("outBassDiffDb=$outBassDiffDb", outBassDiffDb in -18.5..-13.5)
        val midOut = (outFrom + outTo) / 2.0 / totalFrames
        val expOutGain = equalPowerGains(midOut).out
        val out2kRelDb = 20.0 * log10(out2000 / (amp * expOutGain))
        assertTrue("out2kRelDb=$out2kRelDb", out2kRelDb in -0.5..0.5)

        // Incoming deck: check at progress ~0.20 (-18 dB bass) and post-transition unity (0 dB)
        val inEngine = EffectsEngine(rate, 2)
        inEngine.setMixTransition(MixTransitionSpec(MixTransitionRole.Incoming, durationSec, bassSwap = true))
        val inRendered = run(inEngine, input)
        assertTrue(inRendered.all { it.isFinite() })
        val inFrom = (0.20 * totalFrames).toInt()
        val inTo = inFrom + 2400
        val in80 = toneAmplitude(inRendered, 2, inFrom, inTo, 80.0, rate)
        val in2000 = toneAmplitude(inRendered, 2, inFrom, inTo, 2000.0, rate)
        val inBassDiffDb = 20.0 * log10(in80 / in2000)
        assertTrue("inBassDiffDb=$inBassDiffDb", inBassDiffDb in -18.5..-13.5)
        val midIn = (inFrom + inTo) / 2.0 / totalFrames
        val expInGain = equalPowerGains(midIn).`in`
        val in2kRelDb = 20.0 * log10(in2000 / (amp * expInGain))
        assertTrue("in2kRelDb=$in2kRelDb", in2kRelDb in -0.5..0.5)

        // Post-transition steady state returns cleanly to unity
        val postFrom = totalFrames + rate / 4
        val postTo = postFrom + 2400
        val post80Db = 20.0 * log10(toneAmplitude(inRendered, 2, postFrom, postTo, 80.0, rate) / amp)
        val post2kDb = 20.0 * log10(toneAmplitude(inRendered, 2, postFrom, postTo, 2000.0, rate) / amp)
        assertTrue("post80Db=$post80Db", post80Db in -0.25..0.25)
        assertTrue("post2kDb=$post2kDb", post2kDb in -0.25..0.25)
    }

    @Test fun asymmetricEqualPowerCurvesMatchFormulaAndPreserveRms() {
        val rate = 44100
        val amp = 0.4
        val durationSec = 4.0
        val totalFrames = (durationSec * rate).toInt()
        val inA = sine(totalFrames, 1, 500.0, amp, rate)
        val inB = sine(totalFrames, 1, 1500.0, amp, rate)

        val engineA = EffectsEngine(rate, 1).apply {
            setMixTransition(MixTransitionSpec(MixTransitionRole.Outgoing, durationSec, outCurvePower = 0.85, inCurvePower = 1.25))
        }
        val engineB = EffectsEngine(rate, 1).apply {
            setMixTransition(MixTransitionSpec(MixTransitionRole.Incoming, durationSec, outCurvePower = 0.85, inCurvePower = 1.25))
        }
        val outA = run(engineA, inA)
        val outB = run(engineB, inB)
        for (t in listOf(0.25, 0.50, 0.75)) {
            val center = (t * totalFrames).toInt()
            val from = center - 220
            val to = center + 220
            val ampA = toneAmplitude(outA, 1, from, to, 500.0, rate)
            val ampB = toneAmplitude(outB, 1, from, to, 1500.0, rate)
            val exp = equalPowerGains(t, outCurvePower = 0.85, inCurvePower = 1.25)
            assertEquals(amp * exp.out, ampA, 0.015)
            assertEquals(amp * exp.`in`, ampB, 0.015)
        }
    }

    @Test fun forceLimiterClampsAboveMinus1DbTpAndCancelRampIsSmooth() {
        val rate = 48000
        val ceiling = dbToGain(-1.0)
        // Force limiter active with flat EQ and 0 dB norm -> clamps hot input below -1 dBTP
        val hotEngine = EffectsEngine(rate, 2).apply { setForceLimiter(true) }
        val hotIn = sine(rate, 2, 1000.0, 1.4, rate)
        val hotOut = run(hotEngine, hotIn)
        assertTrue(hotOut.all { it.isFinite() })
        assertTrue("peak=${hotOut.maxOf { abs(it) }}", hotOut.maxOf { abs(it) } <= ceiling + 1e-9)

        // 10 ms anti-click cancel ramp recovers Incoming mid-transition back to unity / 0 dB smoothly
        val cancelEngine = EffectsEngine(rate, 2).apply {
            setMixTransition(MixTransitionSpec(MixTransitionRole.Incoming, 4.0, bassSwap = true))
        }
        val tone = dualTone(rate, 2, 80.0, 2000.0, 0.35, rate)
        val preOut = DoubleArray(tone.size)
        val halfFrames = rate / 2
        val firstChunk = cancelEngine.process(tone.copyOf(halfFrames * 2), halfFrames, preOut)
        cancelEngine.clearMixTransition(10.0)
        val postOut = DoubleArray(tone.size)
        val secondFrames = rate / 2
        val secondChunk = cancelEngine.process(tone.copyOfRange(halfFrames * 2, rate * 2), secondFrames, postOut)
        assertTrue(firstChunk > 0 && secondChunk > 0)
        assertTrue(postOut.copyOf(secondChunk * 2).all { it.isFinite() })

        // Verify no large sample jump across cancel boundary
        val prevSample = preOut[(firstChunk - 1) * 2]
        var maxJump = abs(postOut[0] - prevSample)
        for (i in 1 until secondChunk) maxJump = maxOf(maxJump, abs(postOut[i * 2] - postOut[(i - 1) * 2]))
        assertTrue("maxJump=$maxJump", maxJump < 0.12)

        // Tail has returned cleanly to 0 dB unity at both 80 Hz and 2 kHz
        val tailFrom = secondChunk - 2400
        val db80 = 20.0 * log10(toneAmplitude(postOut, 2, tailFrom, secondChunk, 80.0, rate) / 0.35)
        val db2k = 20.0 * log10(toneAmplitude(postOut, 2, tailFrom, secondChunk, 2000.0, rate) / 0.35)
        assertTrue("db80=$db80", db80 in -0.3..0.3)
        assertTrue("db2k=$db2k", db2k in -0.3..0.3)

        // Fresh idle engine with MixTransitionRole.None remains bit-exact pass-through
        val idleEngine = EffectsEngine(rate, 2).apply {
            setEqualizer(EqParams.OFF)
            setNormalizationDb(0.0)
            setForceLimiter(false)
            setMixTransition(MixTransitionSpec.NONE)
        }
        val cleanInput = sine(rate, 2, 440.0, 0.85, rate)
        assertArrayEquals(cleanInput, run(idleEngine, cleanInput), 0.0)
    }

    @Test fun equalPowerScalarHelpersMatchEqualPowerGains() {
        val progresses = listOf(-0.5, 0.0, 0.25, 0.5, 0.75, 1.0, 1.5, Double.NaN)
        val powers = listOf(0.2, 0.85, 1.0, 1.25, 3.5, Double.NaN)
        for (p in progresses) {
            for (outP in powers) {
                for (inP in powers) {
                    val expected = equalPowerGains(p, outP, inP)
                    assertEquals(expected.out, equalPowerOutGain(p, outP), 0.0)
                    assertEquals(expected.`in`, equalPowerInGain(p, inP), 0.0)
                }
            }
        }
    }

    @Test fun processorOnFlushPreservesPreArmedIncomingAndSkipsStaleClear() {
        val processor = EffectsAudioProcessor()
        val format = androidx.media3.common.audio.AudioProcessor.AudioFormat(48000, 2, androidx.media3.common.C.ENCODING_PCM_16BIT)
        processor.configure(format)

        fun sineBuffer(frames: Int, amp: Int = 10000) =
            ByteBuffer.allocateDirect(frames * 4).order(ByteOrder.nativeOrder()).also { b ->
                for (i in 0 until frames) {
                    val v = (amp * sin(2 * PI * 1000.0 * i / 48000)).toInt().toShort()
                    b.putShort(v)
                    b.putShort(v)
                }
                b.flip()
            }

        fun drainShorts(): List<Short> {
            val out = processor.output
            val list = ArrayList<Short>()
            while (out.remaining() >= 2) list += out.short
            return list
        }

        // 1. Pre-arm Incoming BEFORE flush() (simulating standby preload seekTo): must remain armed from progress = 0.0
        processor.setMixTransition(MixTransitionSpec(MixTransitionRole.Incoming, 4.0, bassSwap = true))
        processor.flush(androidx.media3.common.audio.AudioProcessor.StreamMetadata.DEFAULT)
        processor.queueInput(sineBuffer(2400))
        val armedOut = drainShorts()
        assertTrue(armedOut.size > 1000)
        // First samples near progress = 0.0 must start muted/very quiet and grow upward
        assertTrue("Expected near-zero start, got ${abs(armedOut[0].toInt())}", abs(armedOut[0].toInt()) <= 10)
        val tailPeak = armedOut.takeLast(200).maxOf { abs(it.toInt()) }
        assertTrue("Expected growing fade-in tail > 40, got $tailPeak", tailPeak > 40)

        // 2. Clear transition BEFORE flush(): new flushed engine must start cleanly at unity (not re-run stale cancel ramp)
        processor.clearMixTransition(50.0)
        processor.flush(androidx.media3.common.audio.AudioProcessor.StreamMetadata.DEFAULT)
        processor.queueInput(sineBuffer(2400))
        val unityOut = drainShorts() + run { processor.queueEndOfStream(); drainShorts() }
        assertEquals(2400 * 2, unityOut.size)
        val earlyPeak = unityOut.take(400).maxOf { abs(it.toInt()) }
        assertTrue("Expected full unity early peak (~10000), got $earlyPeak", earlyPeak > 9500)
    }
}
