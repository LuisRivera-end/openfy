import AVFoundation
import Foundation

/// A WebView may abandon an export. Bind the ordered cuts to the same token as
/// its video chunks so a retry can never use an earlier story's soundtrack.
@MainActor
final class RecapSoundtrack {
    private var token = ""
    private var expected = 0
    private var clips: [RecapMovieExport.Clip] = []

    func stage(id: String, index: Int, count: Int, ms: Int, load: () async throws -> Data) async throws {
        guard UInt64(id) != nil, (1...14).contains(count), (0..<count).contains(index),
              (1...12000).contains(ms) else { throw URLError(.badURL) }
        if index == 0 {
            token = id
            expected = count
            clips.removeAll()
        }
        guard id == token, index == clips.count, expected == count else { throw URLError(.badURL) }
        let data = try await load()
        guard id == token, index == clips.count, !data.isEmpty, data.count <= 2 * 1024 * 1024 else {
            throw URLError(.cannotDecodeContentData)
        }
        clips.append(.init(data: data, milliseconds: ms))
    }

    func take(requestId: String) throws -> [RecapMovieExport.Clip] {
        guard expected > 0, clips.count == expected, requestId.hasPrefix(token + "-") else {
            throw URLError(.cannotDecodeContentData)
        }
        defer { reset() }
        return clips
    }

    func reset() {
        token = ""
        expected = 0
        clips.removeAll()
    }
}

enum RecapMovieExport {
    struct Clip: Sendable {
        let data: Data
        let milliseconds: Int
    }

    enum Failure: Error {
        case invalidVideo, missingAudio, exportFailed, silentAudio
    }

    /// Keep the H.264 frames WebKit rendered. Only the soundtrack is mixed,
    /// so cuts from different source sample rates become one continuous AAC track.
    static func addSoundtrack(to file: URL, clips: [Clip]) async throws {
        guard !clips.isEmpty else { throw Failure.missingAudio }
        let files = FileManager.default
        let work = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }

        let source = AVURLAsset(url: file)
        let movie = AVMutableComposition()
        guard let video = try await source.loadTracks(withMediaType: .video).first,
              let image = movie.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let sound = movie.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw Failure.invalidVideo }
        let range = try await video.load(.timeRange)
        let expected = Double(clips.reduce(0) { $0 + $1.milliseconds }) / 1000
        guard range.duration.isNumeric, abs(range.duration.seconds - expected) < 0.75 else {
            throw Failure.invalidVideo
        }
        try image.insertTimeRange(range, of: video, at: .zero)
        image.preferredTransform = try await video.load(.preferredTransform)

        let audio = AVMutableComposition()
        guard let track = audio.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw Failure.missingAudio }
        let levels = AVMutableAudioMixInputParameters(track: track)
        var cursor = CMTime.zero
        var chapters: [CMTimeRange] = []
        for (index, clip) in clips.enumerated() {
            try Task.checkCancellation()
            let url = work.appendingPathComponent("\(index).m4a")
            try clip.data.write(to: url)
            let asset = AVURLAsset(url: url)
            guard let cut = try await asset.loadTracks(withMediaType: .audio).first else { throw Failure.missingAudio }
            let available = try await cut.load(.timeRange)
            guard available.duration.isNumeric, available.duration.seconds >= 0.05 else { throw Failure.missingAudio }
            let start = cursor
            let end = index == clips.count - 1 ? range.duration : start + CMTime(value: Int64(clip.milliseconds), timescale: 1000)
            guard end > start else { throw Failure.invalidVideo }
            // Match the player when a song is shorter than its chapter.
            while cursor < end {
                let length = min(available.duration, end - cursor)
                try track.insertTimeRange(CMTimeRange(start: available.start, duration: length), of: cut, at: cursor)
                cursor = cursor + length
            }
            chapters.append(CMTimeRange(start: start, end: end))
            let fadeIn = min(CMTime(value: 100, timescale: 1000), CMTimeMultiplyByFloat64(end - start, multiplier: 0.4))
            let fadeOut = min(CMTime(value: 150, timescale: 1000), CMTimeMultiplyByFloat64(end - start, multiplier: 0.4))
            levels.setVolumeRamp(fromStartVolume: 0, toEndVolume: 1, timeRange: CMTimeRange(start: start, duration: fadeIn))
            levels.setVolumeRamp(fromStartVolume: 1, toEndVolume: 0, timeRange: CMTimeRange(start: end - fadeOut, duration: fadeOut))
        }

        let mix = AVMutableAudioMix()
        mix.inputParameters = [levels]
        let musicURL = work.appendingPathComponent("music.m4a")
        try await export(audio, to: musicURL, type: .m4a, preset: AVAssetExportPresetAppleM4A, mix: mix)
        let music = AVURLAsset(url: musicURL)
        guard let aac = try await music.loadTracks(withMediaType: .audio).first else { throw Failure.missingAudio }
        let musicRange = try await aac.load(.timeRange)
        let overlap = CMTimeRange(start: musicRange.start, duration: min(musicRange.duration, range.duration))
        try sound.insertTimeRange(overlap, of: aac, at: .zero)
        let result = work.appendingPathComponent("complete.mp4")
        try await export(movie, to: result, type: .mp4, preset: AVAssetExportPresetPassthrough)
        try await verify(result, chapters: chapters)
        try Task.checkCancellation()
        _ = try files.replaceItemAt(file, withItemAt: result)
    }

    static func export(_ asset: AVAsset, to url: URL, type: AVFileType, preset: String, mix: AVAudioMix? = nil, range: CMTimeRange? = nil) async throws {
        try Task.checkCancellation()
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else { throw Failure.exportFailed }
        if let range { session.timeRange = range }
        session.audioMix = mix
        if #available(iOS 18.0, macOS 15.0, *) {
            try await session.export(to: url, as: type)
        } else {
            session.outputURL = url
            session.outputFileType = type
            #if os(macOS)
            await withTaskCancellationHandler {
                await session.export()
            } onCancel: {
                session.cancelExport()
            }
            #else
            await session.export()
            #endif
            guard session.status == .completed else { throw session.error ?? Failure.exportFailed }
        }
        try Task.checkCancellation()
    }

    /// Metadata alone cannot distinguish a silent AAC stream from music.
    /// Require signal in the interior of every chapter, away from codec padding.
    static func verify(_ url: URL, chapters: [CMTimeRange]) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first,
              let end = chapters.last?.end else { throw Failure.missingAudio }
        let range = try await track.load(.timeRange)
        guard abs(range.duration.seconds - end.seconds) < 0.1 else { throw Failure.missingAudio }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Failure.missingAudio }
        reader.add(output)
        guard reader.startReading() else { throw Failure.missingAudio }
        defer { reader.cancelReading() }
        var index = 0
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let timestamp = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            #if os(macOS)
            guard chapters.indices.contains(index) else { throw Failure.missingAudio }
            #endif
            let chapter = chapters[index]
            guard timestamp > chapter.start.seconds + 0.05 else { continue }
            guard timestamp < chapter.end.seconds - 0.05 else { throw Failure.silentAudio }
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            guard length > 0, length.isMultiple(of: 2) else { continue }
            var values = [Int16](repeating: 0, count: length / 2)
            let status = values.withUnsafeMutableBytes { bytes in
                #if os(macOS)
                guard let address = bytes.baseAddress else { return OSStatus(-1) }
                return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: address)
                #else
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: bytes.baseAddress!)
                #endif
            }
            if status == kCMBlockBufferNoErr && values.contains(where: { $0.magnitude > 16 }) {
                index += 1
                if index == chapters.count { return }
            }
        }
        throw Failure.silentAudio
    }
}
