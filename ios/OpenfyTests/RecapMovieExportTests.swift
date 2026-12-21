import AVFoundation
import XCTest
@testable import Openfy

final class RecapMovieExportTests: XCTestCase {
    @MainActor
    func testStagingRejectsStaleIncompleteAndReusedSoundtracks() async throws {
        let queue = RecapSoundtrack()
        try await queue.stage(id: "1", index: 0, count: 2, ms: 5000) { Data([1]) }
        XCTAssertThrowsError(try queue.take(requestId: "1-0"))
        try await queue.stage(id: "12", index: 0, count: 1, ms: 6500) { Data([2]) }
        XCTAssertThrowsError(try queue.take(requestId: "1-0"))
        let clips = try queue.take(requestId: "12-393216")
        XCTAssertEqual(clips.map(\.milliseconds), [6500])
        XCTAssertEqual(clips.first?.data, Data([2]))
        XCTAssertThrowsError(try queue.take(requestId: "12-393216"))
    }

    func testSingleAndMultiStoryMP4ContainAudibleAAC() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = try await tone(in: dir, hertz: 440, rate: 44100)
        let b = try await tone(in: dir, hertz: 660, rate: 48000)
        for clips in [[a], [a, b]] {
            let file = try await video(in: dir, seconds: clips.count)
            try await RecapMovieExport.addSoundtrack(to: file, clips: clips)
            let asset = AVURLAsset(url: file)
            let videos = try await asset.loadTracks(withMediaType: .video)
            let sounds = try await asset.loadTracks(withMediaType: .audio)
            XCTAssertEqual(videos.count, 1)
            XCTAssertEqual(sounds.count, 1)
            let audio = try XCTUnwrap(sounds.first)
            let range = try await audio.load(.timeRange)
            XCTAssertEqual(range.duration.seconds, Double(clips.count), accuracy: 0.06)
            let formats = try await audio.load(.formatDescriptions)
            XCTAssertEqual(CMFormatDescriptionGetMediaSubType(try XCTUnwrap(formats.first)), kAudioFormatMPEG4AAC)
        }
        let reason = Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryAddUsageDescription") as? String
        XCTAssertFalse(reason?.isEmpty ?? true)
    }

    func testSilentChapterIsRejectedBeforeSharing() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = try await video(in: dir, seconds: 2)
        let a = try await tone(in: dir, hertz: 440, rate: 48000)
        let silence = try await tone(in: dir, hertz: 0, rate: 48000)
        do {
            try await RecapMovieExport.addSoundtrack(to: file, clips: [a, silence])
            XCTFail("A silent second story must never reach Photos")
        } catch RecapMovieExport.Failure.silentAudio {}
        let unchanged = try await AVURLAsset(url: file).loadTracks(withMediaType: .audio)
        XCTAssertTrue(unchanged.isEmpty)
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func tone(in dir: URL, hertz: Int, rate: Int) async throws -> RecapMovieExport.Clip {
        let wav = dir.appendingPathComponent("\(hertz).wav")
        let m4a = dir.appendingPathComponent("\(hertz).m4a")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1))
        let frames = AVAudioFrameCount(rate)
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        pcm.frameLength = frames
        let samples = try XCTUnwrap(pcm.floatChannelData)[0]
        for i in 0..<rate {
            samples[i] = 0.35 * Float(sin(2 * Double.pi * Double(hertz * i) / Double(rate)))
        }
        try AVAudioFile(forWriting: wav, settings: format.settings).write(from: pcm)
        try await RecapMovieExport.export(AVURLAsset(url: wav), to: m4a, type: .m4a, preset: AVAssetExportPresetAppleM4A)
        return RecapMovieExport.Clip(data: try Data(contentsOf: m4a), milliseconds: 1000)
    }

    private func video(in dir: URL, seconds: Int) async throws -> URL {
        let url = dir.appendingPathComponent(UUID().uuidString + ".mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 192, AVVideoHeightKey: 256
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 192, kCVPixelBufferHeightKey as String: 256
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let pool = try XCTUnwrap(adaptor.pixelBufferPool)
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer), kCVReturnSuccess)
        let frame = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(frame, [])
        memset(try XCTUnwrap(CVPixelBufferGetBaseAddress(frame)), 255, CVPixelBufferGetDataSize(frame))
        CVPixelBufferUnlockBaseAddress(frame, [])
        XCTAssertTrue(adaptor.append(frame, withPresentationTime: .zero))
        writer.endSession(atSourceTime: CMTime(value: Int64(seconds), timescale: 1))
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return url
    }
}
