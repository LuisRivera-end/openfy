import AVFoundation
import MediaToolbox
import XCTest
@testable import Openfy

final class AudioTapSignalTests: XCTestCase {
    /// Gate the first macOS build on actual callbacks, including the processed samples.
    @MainActor
    func testProcessedSignalAndCrossfade() async throws {
        let url = try await PlaybackTestTone.write()
        defer { try? FileManager.default.removeItem(at: url) }
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(tracks.first)
        var report: [String] = []
        for (name, slot) in [("EQ 1 kHz", 5), ("Normalization", 11)] {
            var controls = SIMD16<Float>.zero
            controls[slot] = -6
            controls[12] = 1
            let output = LevelMeter()
            let tap = AudioEffectsTap(initial: controls, outputLevels: output)
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.audioTapProcessor = try XCTUnwrap(tap.makeProcessor(), "STOP B1: MTAudioProcessingTap creation failed")
            let mix = AVMutableAudioMix()
            mix.inputParameters = [parameters]
            let item = AVPlayerItem(asset: asset)
            item.audioMix = mix
            let player = AVPlayer(playerItem: item)
            defer {
                player.pause()
                item.audioMix = nil
                player.replaceCurrentItem(with: nil)
            }
            player.play()
            let limit = ContinuousClock.now.advanced(by: .seconds(15))
            var result: (input: Double, output: Double)?
            while result == nil, ContinuousClock.now < limit, item.status != .failed {
                try await Task.sleep(for: .milliseconds(25))
                while let dry = tap.levels.peek(), let wet = output.peek() {
                    tap.levels.drop()
                    output.drop()
                    if dry.time >= 0.25, dry.value > 0.001 {
                        result = (dry.value, wet.value)
                        break
                    }
                }
            }
            let rms = try XCTUnwrap(result, "STOP B1: no PCM from MTAudioProcessingTap on macOS")
            guard rms.output.isFinite, rms.output > 0 else {
                XCTFail("STOP B1: silent or invalid output from MTAudioProcessingTap")
                return
            }
            let db = 20 * log10(rms.output / rms.input)
            XCTAssertEqual(db, -6, accuracy: 0.4, name)
            report.append("\(name) RMS \(rms.input) -> \(rms.output), \(db) dB")
        }

        // Measure the sum of two phase-aligned copies with the same equal-power
        // envelope as the decks. Reading PCM avoids relying on the speaker level.
        let gains = MixAnalysis.equalPowerGains(progress: 0.5)
        let baseline = try await Self.mixRMS(track, gains: [1, 0])
        let mixed = try await Self.mixRMS(track, gains: [Float(gains.outGain), Float(gains.inGain)])
        XCTAssertGreaterThan(baseline, 0.001)
        XCTAssertEqual(mixed / baseline, gains.outGain + gains.inGain, accuracy: 0.03)
        report.append("Crossfade 50% RMS \(baseline) -> \(mixed)")
        let attachment = XCTAttachment(string: report.joined(separator: "\n"))
        attachment.name = "B1 PCM RMS"
        attachment.lifetime = .keepAlways
        add(attachment)
        for line in report { print("B1 \(line)") }
    }

    private static func mixRMS(_ track: AVAssetTrack, gains: [Float]) async throws -> Double {
        let composition = AVMutableComposition()
        let range = CMTimeRange(start: .zero, duration: CMTime(seconds: 1, preferredTimescale: 48_000))
        var tracks: [AVAssetTrack] = []
        var parameters: [AVAudioMixInputParameters] = []
        for gain in gains {
            let lane = try XCTUnwrap(composition.addMutableTrack(withMediaType: .audio,
                                                                preferredTrackID: kCMPersistentTrackID_Invalid))
            try lane.insertTimeRange(range, of: track, at: .zero)
            tracks.append(lane)
            let input = AVMutableAudioMixInputParameters(track: lane)
            input.setVolume(gain, at: .zero)
            parameters.append(input)
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = parameters
        let reader = try AVAssetReader(asset: composition)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false
        ])
        output.audioMix = mix
        guard reader.canAdd(output) else { throw URLError(.cannotDecodeRawData) }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? URLError(.cannotDecodeRawData) }
        defer { reader.cancelReading() }
        var energy = 0.0
        var count = 0
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let data = try XCTUnwrap(CMSampleBufferGetDataBuffer(sample))
            let length = CMBlockBufferGetDataLength(data)
            guard length > 0, length.isMultiple(of: MemoryLayout<Float>.size) else { continue }
            var values = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
            let status = values.withUnsafeMutableBytes { buffer -> OSStatus in
                guard let base = buffer.baseAddress else { return -1 }
                return CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: length, destination: base)
            }
            guard status == noErr else { throw URLError(.cannotDecodeRawData) }
            for value in values { energy += Double(value) * Double(value) }
            count += values.count
        }
        guard count > 0, reader.status == .completed else { throw reader.error ?? URLError(.cannotDecodeRawData) }
        return sqrt(energy / Double(count))
    }
}
