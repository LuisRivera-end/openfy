import AVFoundation
import Foundation
import GRDB

struct Loudness: Decodable, FetchableRecord, Sendable {
    let loudnessLufs: Double?
    let truePeakDb: Double?
    static let ceiling = -1.0
    static let rampSeconds = 0.05

    func gain(target: Double = -16) -> Double {
        guard let loudnessLufs, loudnessLufs.isFinite, target.isFinite else { return 0 }
        var headroom = 0.0
        if let truePeakDb, truePeakDb.isFinite {
            headroom = max(0, Self.ceiling - truePeakDb)
        }
        let db = min(target - loudnessLufs, headroom, 6)
        return floor(db * 100 + 0.5) / 100
    }

    static func youtube(_ db: Double) -> Loudness {
        Loudness(loudnessLufs: -14 + db, truePeakDb: nil)
    }

    static func local(songId: String, database: LibraryDatabase) async throws -> Loudness? {
        try await database.writer.read { db in
            try Loudness.fetchOne(db, sql: "SELECT loudnessLufs, truePeakDb FROM songs WHERE id = ?",
                                  arguments: [songId])
        }
    }
}

extension Loudness {
    @discardableResult
    func save(songId: String, database: LibraryDatabase, localPath: String? = nil) async throws -> Bool {
        try await database.writer.write { db in
            try db.execute(sql: """
                UPDATE songs SET loudnessLufs = ?, truePeakDb = ?, loudnessScanned = ?
                WHERE id = ? AND (? IS NULL OR ((path = ? OR source = 'youtube') AND loudnessLufs IS NULL))
                """, arguments: [loudnessLufs, truePeakDb, loudnessLufs == nil ? 2 : 1,
                                 songId, localPath, localPath])
            return db.changesCount > 0
        }
    }

    struct PendingFile: Decodable, FetchableRecord, Equatable, Sendable {
        let id: String
        let path: String

        private func waitForIdle() async throws {
            while await AudioEffects.shared.rendering {
                try await Task.sleep(nanoseconds: 1_000_000_000)
            }
            try Task.checkCancellation()
        }

        func scan(database: LibraryDatabase) async {
            do {
                try await waitForIdle()
                let root = try LibraryDatabase.filesRoot()
                var result = Loudness(loudnessLufs: nil, truePeakDb: nil)
                if path.isEmpty {
                    // Older downloads have no resolver metadata. Keep YouTube attenuation-only.
                    if let videoId = DownloadManager.videoId(fromSongId: id) {
                        let url = root.appendingPathComponent("downloads/\(videoId).m4a")
                        if let measured = try? await measure(url) {
                            result = Loudness(loudnessLufs: measured.loudnessLufs, truePeakDb: nil)
                        }
                    }
                } else {
                    let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : root.appendingPathComponent(path)
                    // MixAnalysisScheduler reduces head/tail excerpts to mono. Loudness needs
                    // the complete file at native rate, retaining each channel for peak detection.
                    if let tags = ReplayGain.read(url) {
                        result = tags
                    } else if let measured = try? await measure(url) {
                        result = measured
                    }
                }
                try Task.checkCancellation()
                let saved = try await result.save(songId: id, database: database, localPath: path)
                if saved, result.loudnessLufs != nil {
                    await AudioEffects.shared.measured(result, songId: id)
                }
            } catch {
                // Cancellation and storage errors leave the row eligible for a later scan.
            }
        }

        private func measure(_ url: URL) async throws -> Loudness? {
            try await waitForIdle()
            let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
            let format = file.processingFormat
            guard (8000...384000).contains(format.sampleRate), (1...6).contains(format.channelCount),
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else { return nil }
            var meter = LoudnessMeter(rate: format.sampleRate, channels: Int(format.channelCount))
            while true {
                try await waitForIdle()
                try file.read(into: buffer)
                if buffer.frameLength == 0 { break }
                meter.add(buffer)
            }
            return meter.result
        }
    }
}

struct LoudnessMeter {
    private struct Filter {
        let b0, b1, b2, a1, a2: Double
        var z1 = 0.0, z2 = 0.0

        mutating func apply(_ x: Double) -> Double {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
    }

    private struct Lane {
        var shelf: Filter
        var highPass: Filter
        let weight: Double
        var history = SIMD16<Float>.zero

        mutating func power(_ sample: Float, peak: inout Float) -> Double {
            var interpolated = SIMD4<Float>.zero
            var x = sample
            for i in 0..<12 {
                let previous = history[i]
                history[i] = x
                interpolated += AudioEffectsTap.peakKernel[i] * x
                x = previous
            }
            peak = max(peak, abs(sample))
            for phase in 0..<4 { peak = max(peak, abs(interpolated[phase])) }
            let filtered = shelf.apply(Double(sample))
            let k = highPass.apply(filtered)
            return weight * k * k
        }
    }

    private var lanes: [Lane]
    private let hop: Int
    private var frames = 0
    private var power = 0.0
    private var powers: [Double] = []
    private var peak: Float = 0

    init(rate: Double, channels: Int) {
        hop = Int((rate * 0.1).rounded())
        let k = tan(.pi * 1681.9744509555319 / rate)
        let q = k / 0.7071752369554196
        let vh = pow(10.0, 3.999843853973347 / 20)
        let vb = pow(vh, 0.4996667741545416)
        let a = 1 + q + k * k
        let shelf = Filter(b0: (vh + vb * q + k * k) / a, b1: 2 * (k * k - vh) / a,
                           b2: (vh - vb * q + k * k) / a, a1: 2 * (k * k - 1) / a, a2: (1 - q + k * k) / a)
        let h = tan(.pi * 38.13547087613982 / rate)
        let r = h / 0.5003270373253953
        let b = 1 + r + h * h
        let highPass = Filter(b0: 1, b1: -2, b2: 1, a1: 2 * (h * h - 1) / b, a2: (1 - r + h * h) / b)
        var weights = Array(repeating: 1.0, count: channels)
        if channels >= 4 {
            weights[channels - 2] = 1.41
            weights[channels - 1] = 1.41
            if channels == 6 { weights[3] = 0 }
        }
        lanes = weights.map { Lane(shelf: shelf, highPass: highPass, weight: $0) }
    }

    mutating func add(_ buffer: AVAudioPCMBuffer) {
        guard let samples = buffer.floatChannelData else { return }
        for frame in 0..<Int(buffer.frameLength) {
            for c in lanes.indices {
                power += lanes[c].power(samples[c][frame], peak: &peak)
            }
            frames += 1
            if frames == hop {
                powers.append(power / Double(hop))
                frames = 0
                power = 0
            }
        }
    }

    var result: Loudness? {
        guard powers.count >= 4, peak > 0, peak.isFinite else { return nil }
        func lufs(_ p: Double) -> Double { -0.691 + 10 * log10(p) }
        var absolute: [Double] = []
        for i in 3..<powers.count {
            let block = powers[(i - 3)...i].reduce(0, +) / 4
            if block.isFinite && lufs(block) > -70 { absolute.append(block) }
        }
        guard !absolute.isEmpty else { return nil }
        let threshold = absolute.reduce(0, +) / Double(absolute.count) / 10
        let gated = absolute.filter { $0 > threshold }
        guard !gated.isEmpty else { return nil }
        return Loudness(loudnessLufs: lufs(gated.reduce(0, +) / Double(gated.count)),
                        truePeakDb: 20 * log10(Double(peak)))
    }
}

/// Read only tag blocks. Skip artwork and media payloads by their declared sizes.
struct ReplayGain {
    private var gain: Double?
    private var peak: Double?
    private static let limit = 8 * 1024 * 1024

    private mutating func accept(_ name: String, _ text: String) {
        guard let range = text.range(of: #"[-+]?\d+(?:[.,]\d+)?"#, options: .regularExpression),
              let number = Double(text[range].replacingOccurrences(of: ",", with: ".")),
              number.isFinite else { return }
        switch name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "REPLAYGAIN_TRACK_GAIN": gain = gain ?? number
        case "REPLAYGAIN_TRACK_PEAK": if number > 0 { peak = peak ?? number }
        default: break
        }
    }

    static func read(_ url: URL) -> Loudness? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        func bytes(_ offset: UInt64, _ count: Int) throws -> [UInt8] {
            try file.seek(toOffset: offset)
            guard let data = try file.read(upToCount: count), data.count == count else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return Array(data)
        }
        var tags = ReplayGain()
        do {
            let head = try bytes(0, 10)
            if head.starts(with: "ID3".utf8) {
                let length = integer(head[6..<10], sync: true)
                guard length > 0, length <= limit else { return nil }
                tags.id3(try bytes(10, length), version: head[3], flags: head[5])
            } else if head.starts(with: "fLaC".utf8) {
                var offset: UInt64 = 4
                for _ in 0..<1024 {
                    let header = try bytes(offset, 4)
                    let size = integer(header[1...])
                    if header[0] & 127 == 4 {
                        guard size <= limit else { return nil }
                        tags.vorbis(try bytes(offset + 4, size))
                        break
                    }
                    if header[0] & 128 != 0 { break }
                    offset += UInt64(4 + size)
                }
            } else {
                let end = try file.seekToEnd()
                var offset: UInt64 = 0
                for _ in 0..<4096 {
                    guard end - offset >= 8 else { break }
                    let header = try bytes(offset, 8)
                    var size = UInt64(integer(header[0..<4]))
                    var prefix: UInt64 = 8
                    if size == 1 {
                        size = try bytes(offset + 8, 8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
                        prefix = 16
                    } else if size == 0 { size = end - offset }
                    guard size >= prefix, size <= end - offset else { break }
                    if header[4...].elementsEqual("moov".utf8) {
                        guard size - prefix <= UInt64(limit * 4) else { return nil }
                        let moov = try bytes(offset + prefix, Int(size - prefix))
                        tags.atoms(moov[...], depth: 0)
                        break
                    }
                    offset += size
                }
            }
        } catch { return nil }
        guard let gain = tags.gain else { return nil }
        return Loudness(loudnessLufs: -18 - gain, truePeakDb: tags.peak.map { 20 * log10($0) })
    }

    private static func integer(_ bytes: ArraySlice<UInt8>, sync: Bool = false) -> Int {
        bytes.reduce(0) { ($0 << (sync ? 7 : 8)) | Int(sync ? $1 & 127 : $1) }
    }

    private mutating func id3(_ data: [UInt8], version: UInt8, flags: UInt8) {
        guard (2...4).contains(version) else { return }
        var p = 0
        if version >= 3, flags & 64 != 0, data.count >= 4 {
            p = Self.integer(data[0..<4], sync: version == 4) + (version == 3 ? 4 : 0)
        }
        let header = version == 2 ? 6 : 10
        let key = version == 2 ? "TXX" : "TXXX"
        while p + header <= data.count, data[p] != 0 {
            let size = Self.integer(data[(p + key.count)..<(p + (version == 2 ? 6 : 8))], sync: version == 4)
            let start = p + header
            guard start + size <= data.count else { break }
            defer { p = start + size }
            guard data[p...].starts(with: key.utf8), size > 2 else { continue }
            let code = data[start]
            let encodings: [String.Encoding] = [.isoLatin1, .utf16, .utf16BigEndian, .utf8]
            guard code < 4,
                  let text = String(bytes: data[(start + 1)..<(start + size)], encoding: encodings[Int(code)]) else { continue }
            let fields = text.components(separatedBy: "\0")
            if fields.count >= 2 { accept(fields[0], fields[1]) }
        }
    }

    private mutating func vorbis(_ data: [UInt8]) {
        var p = 0
        func length() -> Int? {
            guard p + 4 <= data.count else { return nil }
            defer { p += 4 }
            return data[p..<(p + 4)].reversed().reduce(0) { ($0 << 8) | Int($1) }
        }
        guard let vendor = length() else { return }
        p += vendor
        guard let count = length() else { return }
        for _ in 0..<count {
            guard let size = length(), p + size <= data.count else { break }
            let entry = String(decoding: data[p..<(p + size)], as: UTF8.self)
            p += size
            if let split = entry.firstIndex(of: "=") {
                accept(String(entry[..<split]), String(entry[entry.index(after: split)...]))
            }
        }
    }

    private mutating func atoms(_ data: ArraySlice<UInt8>, depth: Int) {
        let path = ["udta", "meta", "ilst", "----"]
        var p = data.startIndex
        var name: String?, value: String?
        while p + 8 <= data.endIndex {
            let size = Self.integer(data[p..<(p + 4)])
            guard size >= 8, p + size <= data.endIndex else { break }
            let type = String(decoding: data[(p + 4)..<(p + 8)], as: UTF8.self)
            let body = data[(p + 8)..<(p + size)]
            p += size
            if depth < path.count {
                if type == path[depth] { atoms(body.dropFirst(type == "meta" ? 4 : 0), depth: depth + 1) }
            } else if type == "name" {
                name = String(decoding: body.dropFirst(4), as: UTF8.self)
            } else if type == "data" {
                value = String(decoding: body.dropFirst(8), as: UTF8.self)
            }
        }
        if let name, let value { accept(name, value) }
    }
}
