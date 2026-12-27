import AVFoundation
import Foundation

/// Reads embedded lyrics from local audio files using AVFoundation metadata (ID3 USLT/SYLT,
/// iTunes `©lyr`, common lyrics) and a bounded Vorbis comment reader for FLAC.
enum EmbeddedLyrics {
    private static let maxFlacBlockLength = 4 * 1024 * 1024
    private static let maxVorbisComments = 10_000

    static func read(from url: URL) async -> String? {
        guard url.isFileURL else { return nil }
        let ext = url.pathExtension.lowercased()
        if ext == "flac" {
            return readFlac(from: url)
        }
        return await readWithAVFoundation(from: url)
    }

    private static func readWithAVFoundation(from url: URL) async -> String? {
        let asset = AVURLAsset(url: url)
        var plainFallback: String?

        if let formats = try? await asset.load(.availableMetadataFormats) {
            if formats.contains(.id3Metadata),
               let items = try? await asset.loadMetadata(for: .id3Metadata) {
                for item in items {
                    let keyString = item.key as? String
                    if item.identifier == .id3MetadataSynchronizedLyric
                        || keyString == AVMetadataKey.id3MetadataKeySynchronizedLyric.rawValue {
                        if let rawData = (try? await item.load(.dataValue)) ?? nil,
                           let synced = decodeSynchronizedId3(rawData)?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !synced.isEmpty {
                            return synced
                        }
                        if let rawText = (try? await item.load(.stringValue)) ?? nil {
                            let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !text.isEmpty {
                                return text
                            }
                        }
                    } else if item.identifier == .id3MetadataUnsynchronizedLyric
                        || keyString == AVMetadataKey.id3MetadataKeyUnsynchronizedLyric.rawValue {
                        if let rawText = (try? await item.load(.stringValue)) ?? nil {
                            let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !text.isEmpty {
                                plainFallback = text
                            }
                        }
                    }
                }
            }

            if plainFallback == nil,
               formats.contains(.iTunesMetadata),
               let items = try? await asset.loadMetadata(for: .iTunesMetadata) {
                for item in items {
                    let keyString = item.key as? String
                    if item.identifier == .iTunesMetadataLyrics
                        || keyString == AVMetadataKey.iTunesMetadataKeyLyrics.rawValue {
                        if let rawText = (try? await item.load(.stringValue)) ?? nil {
                            let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !text.isEmpty {
                                plainFallback = text
                                break
                            }
                        }
                    }
                }
            }
        }

        if plainFallback == nil,
           let commonItems = try? await asset.load(.commonMetadata) {
            for item in commonItems {
                let commonRaw = item.commonKey?.rawValue.lowercased()
                let keyRaw = (item.key as? String)?.lowercased()
                if commonRaw == "lyrics" || keyRaw == "lyrics" {
                    if let rawText = (try? await item.load(.stringValue)) ?? nil {
                        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !text.isEmpty {
                            plainFallback = text
                            break
                        }
                    }
                }
            }
        }

        return plainFallback
    }

    /// Decodes an ID3v2 SYLT frame payload (millisecond timestamp format `0x02`) into standard or enhanced LRC.
    internal static func decodeSynchronizedId3(_ data: Data) -> String? {
        let bytes = [UInt8](data)
        guard bytes.count >= 8, bytes[4] == 2 else { return nil }
        let encodingCode = bytes[0]
        let stringEncoding: String.Encoding
        switch encodingCode {
        case 1: stringEncoding = .utf16
        case 2: stringEncoding = .utf16BigEndian
        case 3: stringEncoding = .utf8
        default: stringEncoding = .isoLatin1
        }
        let terminator = (encodingCode == 1 || encodingCode == 2) ? 2 : 1
        var offset = 6

        func readNullTerminatedText() -> String {
            let start = offset
            while offset + terminator <= bytes.count {
                if bytes[offset] == 0 && (terminator == 1 || bytes[offset + 1] == 0) {
                    break
                }
                offset += terminator
            }
            let slice = Data(bytes[start..<offset])
            offset = min(bytes.count, offset + terminator)
            return String(data: slice, encoding: stringEncoding) ?? ""
        }

        _ = readNullTerminatedText() // content descriptor
        var entries: [(timeMs: UInt64, text: String)] = []
        while offset < bytes.count {
            let value = readNullTerminatedText()
            guard offset + 4 <= bytes.count else { break }
            let time = (UInt64(bytes[offset]) << 24)
                | (UInt64(bytes[offset + 1]) << 16)
                | (UInt64(bytes[offset + 2]) << 8)
                | UInt64(bytes[offset + 3])
            offset += 4
            entries.append((time, value))
        }
        guard !entries.isEmpty else { return nil }

        func formatStamp(_ ms: UInt64) -> String {
            let minutes = ms / 60_000
            let seconds = (ms / 1000) % 60
            let millis = ms % 1000
            return String(format: "%02llu:%02llu.%03llu", minutes, seconds, millis)
        }

        let breaks = entries.filter { $0.text.contains("\n") }.count
        let isFragments = breaks > 0
            && Double(breaks) < Double(entries.count) * 0.7
            && entries.contains { !$0.text.contains("\n") && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

        if !isFragments {
            return entries.map { "[\(formatStamp($0.timeMs))]\($0.text)" }.joined(separator: "\n")
        }

        var lines: [String] = []
        var currentLine = ""
        var currentStart: UInt64 = 0
        func flush() {
            if !currentLine.isEmpty {
                lines.append("[\(formatStamp(currentStart))]\(currentLine)")
                currentLine = ""
            }
        }
        for (time, value) in entries {
            let parts = value.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            for (index, part) in parts.enumerated() {
                if index > 0 { flush() }
                if !part.isEmpty || value.isEmpty {
                    if currentLine.isEmpty { currentStart = time }
                    currentLine += "<\(formatStamp(time))>\(part)"
                }
            }
        }
        flush()
        return lines.joined(separator: "\n")
    }

    /// Bounded FLAC Vorbis comment reader for `LYRICS` / `UNSYNCEDLYRICS`, matching Android `EmbeddedLyrics.flac`.
    internal static func readFlac(from url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        guard let sig = try? handle.read(upToCount: 4),
              sig.count == 4,
              String(data: sig, encoding: .ascii) == "fLaC"
        else { return nil }

        while true {
            guard let header = try? handle.read(upToCount: 4), header.count == 4 else { break }
            let flag = header[0]
            let length = (Int(header[1]) << 16) | (Int(header[2]) << 8) | Int(header[3])
            if length < 0 || length > maxFlacBlockLength { return nil }

            if (flag & 0x7F) == 4 {
                guard let block = try? handle.read(upToCount: length), block.count == length else { return nil }
                if let lyrics = parseVorbisCommentBlock(block) {
                    return lyrics
                }
            } else {
                guard let currentOffset = try? handle.offset() else { return nil }
                do {
                    try handle.seek(toOffset: currentOffset + UInt64(length))
                } catch {
                    return nil
                }
            }

            if (flag & 0x80) != 0 { break }
        }
        return nil
    }

    private static func readLittleEndianUInt32(_ bytes: [UInt8], at offset: inout Int) -> UInt32? {
        guard offset + 4 <= bytes.count else { return nil }
        let value = UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
        offset += 4
        return value
    }

    private static func parseVorbisCommentBlock(_ data: Data) -> String? {
        let bytes = [UInt8](data)
        var offset = 0
        guard let vendorLen = readLittleEndianUInt32(bytes, at: &offset) else { return nil }
        let vendorCount = Int(vendorLen)
        guard vendorCount >= 0, offset + vendorCount <= bytes.count else { return nil }
        offset += vendorCount

        guard let rawCount = readLittleEndianUInt32(bytes, at: &offset) else { return nil }
        let count = min(Int(rawCount), maxVorbisComments)
        for _ in 0..<count {
            guard let len = readLittleEndianUInt32(bytes, at: &offset) else { return nil }
            let byteCount = Int(len)
            guard byteCount >= 0, offset + byteCount <= bytes.count else { return nil }
            let slice = Data(bytes[offset..<(offset + byteCount)])
            offset += byteCount
            guard let tag = String(data: slice, encoding: .utf8),
                  let eqIndex = tag.firstIndex(of: "=")
            else { continue }
            let key = tag[..<eqIndex].uppercased()
            if key == "LYRICS" || key == "UNSYNCEDLYRICS" {
                let value = String(tag[tag.index(after: eqIndex)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty {
                    return value
                }
            }
        }
        return nil
    }
}
