import AVFoundation
import GRDB
import XCTest
@testable import Openfy

final class AudioEffectsTests: XCTestCase {
    private func cases(_ name: String) throws -> [[String: Any]] {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "audio-effects-contract",
                                                          withExtension: "json", subdirectory: "fixtures"))
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let rows = try XCTUnwrap(root[name] as? [[String: Any]])
        XCTAssertFalse(rows.isEmpty)
        return rows
    }

    @MainActor
    func testAutomixKeepsSameAudioMixAfterBassReset() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4410))
            buffer.frameLength = buffer.frameCapacity
            buffer.floatChannelData?[0].update(repeating: 0, count: Int(buffer.frameLength))
            try file.write(from: buffer)
        }
        let item = AVPlayerItem(url: url)
        let track = Track(videoId: "test", title: "Song", artists: [], album: nil, artwork: nil,
                          duration: 0.1, source: "local")
        let effects = AudioEffects.shared
        effects.attach(to: item, track: track, mixes: true)
        await effects.preparation(for: item)?.value
        let mix = try XCTUnwrap(item.audioMix)
        effects.setBass(-12, on: item)
        XCTAssertTrue(item.audioMix === mix)
        effects.setBass(nil, on: item)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(item.audioMix === mix)
    }

    func testNormalizationContract() throws {
        for row in try cases("normalization") {
            let fields = row["input"] as? [String: Any]
            let measurement = Loudness(loudnessLufs: fields?["integrated"] as? Double,
                                       truePeakDb: fields?["truePeak"] as? Double)
            XCTAssertEqual(measurement.gain(), try XCTUnwrap(row["expected"] as? Double), accuracy: 1e-12)
        }
        for row in try cases("youtube") {
            let measurement = Loudness.youtube(try XCTUnwrap(row["loudnessDb"] as? Double))
            XCTAssertEqual(measurement.loudnessLufs, row["expectedLufs"] as? Double)
            XCTAssertEqual(measurement.gain(), try XCTUnwrap(row["expectedGain"] as? Double))
        }
        XCTAssertEqual(Loudness(loudnessLufs: .nan, truePeakDb: -5).gain(), 0)
        XCTAssertEqual(Loudness(loudnessLufs: -24, truePeakDb: -.infinity).gain(), 0)
    }

    func testStoredMeasurement() async throws {
        let database = try LibraryDatabase.inMemory()
        try await database.writer.write { db in
            try db.execute(sql: """
                INSERT INTO songs(id, title, source, loudnessLufs, truePeakDb)
                VALUES ('local:1', 'Test', 'local', -20, -4)
                """)
        }
        let local = try await Loudness.local(songId: "local:1", database: database)
        XCTAssertEqual(local?.gain(), 3)
        let missing = try await Loudness.local(songId: "local:2", database: database)
        XCTAssertNil(missing)
    }

    func testDownloadedMeasurementSurvivesOfflineRead() async throws {
        let database = try LibraryDatabase.inMemory()
        try await database.writer.write { db in
            try db.execute(sql: "INSERT INTO songs(id, title, truePeakDb) VALUES ('youtube:x', 'Test', -7)")
        }
        try await Loudness.youtube(4).save(songId: "youtube:x", database: database)
        let stale = Loudness(loudnessLufs: -24, truePeakDb: nil)
        let overwritten = try await stale.save(songId: "youtube:x", database: database, localPath: "")
        XCTAssertFalse(overwritten)
        let offline = try await Loudness.local(songId: "youtube:x", database: database)
        XCTAssertEqual(offline?.loudnessLufs, -10)
        XCTAssertNil(offline?.truePeakDb)
        XCTAssertEqual(offline?.gain(), -6)
    }

    func testReplayGainContainers() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        func box(_ type: String, _ body: [UInt8]) -> [UInt8] {
            [0, 0, 0, UInt8(body.count + 8)] + Array(type.utf8) + body
        }
        func freeform(_ key: String, _ value: String) -> [UInt8] {
            let name = box("name", [0, 0, 0, 0] + Array(key.utf8))
            let data = box("data", Array(repeating: UInt8(0), count: 8) + Array(value.utf8))
            return box("----", name + data)
        }
        let entries = [("replaygain_track_gain", "-6,0 dB"), ("REPLAYGAIN_TRACK_PEAK", "0.5")]
        var frames: [UInt8] = []
        var comments: [UInt8] = [0, 0, 0, 0, 2, 0, 0, 0]
        var atoms: [UInt8] = []
        for (key, value) in entries {
            let body = Array("\u{3}\(key)\0\(value)".utf8)
            frames += Array("TXXX".utf8) + [0, 0, 0, UInt8(body.count), 0, 0] + body
            let entry = Array("\(key)=\(value)".utf8)
            comments += [UInt8(entry.count), 0, 0, 0] + entry
            atoms += freeform(key, value)
        }
        let id3 = Array("ID3".utf8) + [3, 0, 0, 0, 0, 0, UInt8(frames.count)] + frames
        let flac = Array("fLaC".utf8) + [132, 0, 0, UInt8(comments.count)] + comments
        let meta = box("meta", [0, 0, 0, 0] + box("ilst", atoms))
        let mp4 = box("moov", box("udta", meta))
        for bytes in [id3, flac, mp4] {
            try Data(bytes).write(to: url)
            let result = try XCTUnwrap(ReplayGain.read(url))
            XCTAssertEqual(result.loudnessLufs, -12)
            XCTAssertEqual(try XCTUnwrap(result.truePeakDb), -6.0206, accuracy: 0.001)
            try Data(bytes.dropLast()).write(to: url)
            XCTAssertNil(ReplayGain.read(url))
        }
    }

    func testIntegratedLoudnessAndPeakAcrossBuffers() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2400))
        buffer.frameLength = 2400
        let samples = try XCTUnwrap(buffer.floatChannelData)[0]
        var meter = LoudnessMeter(rate: 48000, channels: 1)
        for i in 0..<2400 { samples[i] = 0 }
        for _ in 0..<10 { meter.add(buffer) }
        XCTAssertNil(meter.result)
        meter = LoudnessMeter(rate: 48000, channels: 1)
        for i in 0..<2400 { samples[i] = Float(0.1 * sin(Double(i) * .pi / 24)) }
        for _ in 0..<20 { meter.add(buffer) }
        let result = try XCTUnwrap(meter.result)
        XCTAssertEqual(try XCTUnwrap(result.loudnessLufs), -23.0, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(result.truePeakDb), -20, accuracy: 0.1)
    }

    func testAllPresets() throws {
        let rows = try cases("presets")
        XCTAssertEqual(rows.count, 23)
        XCTAssertEqual(EqualizerPreset.builtIns.count, rows.count)
        for (preset, row) in zip(EqualizerPreset.builtIns, rows) {
            XCTAssertEqual(preset.id, row["id"] as? String)
            XCTAssertEqual(preset.name, row["name"] as? String)
            XCTAssertEqual(preset.gains, row["bands"] as? [Double])
            XCTAssertEqual(preset.preamp, 0)
        }
    }

    func testFloatCoefficients() throws {
        for row in try cases("coefficients") {
            let hz = try XCTUnwrap(row["frequency"] as? Int)
            let type = try XCTUnwrap(row["type"] as? String)
            let filter = try XCTUnwrap(Equalizer.Filter(rawValue: type))
            let db = try XCTUnwrap(row["gain"] as? Double)
            let rate = try XCTUnwrap(row["sampleRate"] as? Double)
            let b = Equalizer.coefficients(filter: filter, hz: hz, db: db, rate: rate)
            let expected = try XCTUnwrap(row["expected"] as? [String: Double])
            for (i, key) in ["b0", "b1", "b2", "a1", "a2"].enumerated() {
                XCTAssertEqual(b[i], Float(try XCTUnwrap(expected[key])), accuracy: 0.000001)
            }
        }
    }

    func testBandResponse() {
        for (i, hz) in Equalizer.frequencies.enumerated() {
            let w = 2 * Double.pi * Double(hz) / 48000
            func power(_ a: Double, _ b: Double, _ c: Double) -> Double {
                let re = a + b * cos(w) + c * cos(2 * w)
                let im = b * sin(w) + c * sin(2 * w)
                return re * re + im * im
            }
            for gain in [-12.0, -3.5, 0, 6, 12] {
                let b = Equalizer.coefficients(band: i, db: gain, rate: 48000)
                let n = power(Double(b[0]), Double(b[1]), Double(b[2]))
                let d = power(1, Double(b[3]), Double(b[4]))
                let expected = i == 0 || i == 9 ? gain / 2 : gain
                XCTAssertEqual(10 * log10(n / d), expected, accuracy: 0.1, "Band \(hz)")
            }
        }
    }

    @MainActor
    func testEditsAndPersistence() async throws {
        let suite = "eq-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let eq = EqualizerSettings(defaults: defaults)
        XCTAssertFalse(eq.enabled)
        eq.normalizeVolume = true
        eq.select(EqualizerPreset.builtIns[17])
        XCTAssertEqual(eq.presetName, "Rock")
        eq.setBand(1, db: 15)
        eq.setPreamp(-2.25)
        XCTAssertEqual(eq.presetId, "manual")
        XCTAssertEqual(eq.gains[1], 12)
        XCTAssertEqual(eq.preamp, -2)
        XCTAssertThrowsError(try eq.save("  "))
        XCTAssertThrowsError(try eq.save(" ACUSTICO "))
        try eq.save(" Prueba ")
        let id = eq.presetId
        try eq.save("Mi sonido", replacing: id)
        let restored = EqualizerSettings(defaults: defaults)
        XCTAssertTrue(restored.enabled && restored.normalizeVolume)
        XCTAssertEqual(restored.presetName, "Mi sonido")
        XCTAssertEqual(restored.presetId, id)
        restored.delete(id)
        XCTAssertEqual(restored.presetId, "manual")
        XCTAssertEqual(restored.gains, eq.gains)
        XCTAssertEqual(restored.preamp, -2)
        XCTAssertEqual(EqualizerSettings(defaults: defaults).gains, eq.gains)
        for i in 1...12 { try restored.save("Test \(i)") }
        XCTAssertThrowsError(try restored.save("Test 13"))
        restored.enabled = false
        restored.reset()
        XCTAssertFalse(restored.enabled)
        XCTAssertTrue(restored.normalizeVolume)
        XCTAssertEqual(restored.customPresets.count, 12)
        XCTAssertEqual(restored.presetName, "Plano")
        XCTAssertEqual(restored.preamp, 0)
    }

    func testIncomingSignalSurvivesBassResetAndEightSecondsOfRecovery() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800))
        buffer.frameLength = 4800
        let samples = try XCTUnwrap(buffer.floatChannelData)[0]
        let tap = AudioEffectsTap()
        tap.prepare(format.streamDescription.pointee)
        let tone = (0..<4800).map { Float(0.2 * sin(Double($0) * .pi / 24)) }
        for block in 0..<170 {
            var parameters = SIMD16<Float>.zero
            if block < 80 {
                parameters[13] = MixTransitionEvaluator.bassGains(progress: Double(block) / 80).incoming
            }
            tap.publish(parameters)
            tone.withUnsafeBufferPointer { samples.update(from: $0.baseAddress!, count: 4800) }
            tap.process(buffer.mutableAudioBufferList, frames: 4800)
            let peak = (0..<4800).reduce(Float.zero) { max($0, abs(samples[$1])) }
            XCTAssertGreaterThan(peak, 0.1, "Silent incoming block \(block)")
        }
    }

    /// The system prepares again while the last buffer of the previous format is still being rendered.
    func testPreparingWhileRenderingKeepsTheEffects() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512))
        buffer.frameLength = 512
        var values = SIMD16<Float>.zero
        values[10] = -6
        let tap = AudioEffectsTap(initial: values)
        tap.prepare(format.streamDescription.pointee)
        DispatchQueue.concurrentPerform(iterations: 2) { side in
            for _ in 0..<400 {
                if side == 0 {
                    tap.unprepare()
                    tap.prepare(format.streamDescription.pointee)
                } else {
                    tap.process(buffer.mutableAudioBufferList, frames: 512)
                }
            }
        }
        let samples = try XCTUnwrap(buffer.floatChannelData)
        for channel in 0..<2 { samples[channel].update(repeating: 0.25, count: 512) }
        tap.process(buffer.mutableAudioBufferList, frames: 512)
        XCTAssertEqual(samples[0][511], 0.25 * powf(10, -6.0 / 20), accuracy: 0.0001)
        XCTAssertEqual(samples[1][511], 0.25 * powf(10, -6.0 / 20), accuracy: 0.0001)
    }

    func testBassShelfWithUserEffectsDisabledAndReturnToBypass() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800))
        buffer.frameLength = 4800
        let samples = try XCTUnwrap(buffer.floatChannelData)[0]
        var values = SIMD16<Float>.zero
        values[13] = -18
        let tap = AudioEffectsTap(initial: values)
        tap.prepare(format.streamDescription.pointee)
        for i in 0..<4800 { samples[i] = 0.25 }
        tap.process(buffer.mutableAudioBufferList, frames: 4800)
        XCTAssertEqual(samples[4799], 0.25 * powf(10, -18.0 / 20), accuracy: 0.001)

        tap.publish(.zero)
        for i in 0..<4800 { samples[i] = 0.25 }
        tap.process(buffer.mutableAudioBufferList, frames: 4800)
        XCTAssertEqual(samples[4799], 0.25, accuracy: 0.00001)
    }

    func testFlatTapLeavesTheSongUntouchedAndEffectsStillReturn() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800))
        buffer.frameLength = 4800
        let samples = try XCTUnwrap(buffer.floatChannelData)[0]
        let tone = (0..<4800).map { Float(0.9 * sin(Double($0) * .pi / 24)) }
        let tap = AudioEffectsTap()
        tap.prepare(format.streamDescription.pointee)
        func play() {
            for i in 0..<4800 { samples[i] = tone[i] }
            tap.process(buffer.mutableAudioBufferList, frames: 4800)
        }
        play()
        XCTAssertEqual((0..<4800).map { samples[$0] }, tone)
        var values = SIMD16<Float>.zero
        values[5] = 6
        values[12] = 1
        tap.publish(values)
        play()
        XCTAssertNotEqual(samples[4700], tone[4700])
        tap.publish(.zero)
        for _ in 0..<20 { play() }
        XCTAssertEqual((0..<4800).map { samples[$0] }, tone)
        values[5] = 0
        values[11] = 6
        tap.publish(values)
        for _ in 0..<3 {
            play()
            XCTAssertLessThanOrEqual((2400..<4800).map { abs(samples[$0]) }.max() ?? 2, 0.9)
        }
    }

    func testRenderLayoutsAndRamp() throws {
        for planar in [false, true] {
            let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000,
                                                     channels: 2, interleaved: !planar))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800))
            buffer.frameLength = 4800
            let samples = try XCTUnwrap(buffer.floatChannelData)
            let stride = buffer.stride
            for i in 0..<4800 {
                samples[0][i * stride] = i < 2400 ? 0.2 : 3
                samples[1][i * stride] = 0
            }
            let tap = AudioEffectsTap()
            tap.prepare(format.streamDescription.pointee)
            var values = SIMD16<Float>.zero
            values[11] = -6
            values[12] = 1
            tap.publish(values)
            tap.process(buffer.mutableAudioBufferList, frames: 4800)
            XCTAssertEqual(samples[0][0], 0.10024, accuracy: 0.001)
            XCTAssertEqual(samples[0][1199 * stride], 0.10024, accuracy: 0.001)
            XCTAssertLessThanOrEqual(samples[0][4799 * stride], 0.89126)
            XCTAssertGreaterThan(samples[0][4799 * stride], 0.7)
            XCTAssertEqual(samples[1][4799 * stride], 0)

            tap.publish(.zero)
            for i in 0..<4800 { samples[0][i * stride] = 0.25 }
            tap.process(buffer.mutableAudioBufferList, frames: 4800)
            // At 1200/2400 frames, dry = 0.25 * (10^(-6/20) + 1) / 2 = 0.1876484.
            // After the 3.0 peak and FIR tail, the 100 ms release leaves the envelope
            // at ~0.63717. Halfway to bypass, output = dry * (1 + (0.63717 - 1) * 0.5).
            XCTAssertEqual(samples[0][1199 * stride], 0.153606, accuracy: 0.001)
            XCTAssertEqual(samples[0][2399 * stride], 0.25, accuracy: 0.00001)

            values[10] = -6
            values[5] = 6
            tap.publish(values)
            tap.prepare(format.streamDescription.pointee)
            samples[0][0] = 0.25
            tap.process(buffer.mutableAudioBufferList, frames: 1)
            let first = Equalizer.coefficients(band: 5, db: 6, rate: 48000)[0]
            XCTAssertEqual(samples[0][0], 0.25 * powf(10, -12.0 / 20) * first, accuracy: 0.00001)

            var unsupported = format.streamDescription.pointee
            unsupported.mBitsPerChannel = 16
            tap.prepare(unsupported)
            tap.publish(values)
            tap.process(buffer.mutableAudioBufferList, frames: 4800)
            XCTAssertEqual(samples[0][4799 * stride], 0.25)
        }
    }
}
