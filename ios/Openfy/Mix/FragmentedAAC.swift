import AudioToolbox
import AVFoundation
import Foundation

/// Byte range and timing metadata for a single media segment described by an ISO BMFF `sidx` box.
struct ByteRange: Equatable, Hashable, Sendable {
    /// Inclusive starting byte offset from the beginning of the stream.
    let start: Int64
    /// Inclusive ending byte offset from the beginning of the stream.
    let end: Int64
    /// Presentation start time of this segment in seconds.
    let startTimeSec: Double
    /// Duration of this segment in seconds.
    let durationSec: Double

    var length: Int64 {
        max(0, end - start + 1)
    }

    var closedRange: ClosedRange<Int64> {
        start...end
    }
}

/// Spanish localized errors for in-memory fragmented MP4 / AAC parsing and decoding.
enum FragmentedAACError: LocalizedError, Equatable, Sendable {
    case emptyData
    case truncatedBox(String)
    case invalidBoxSize(String)
    case missingMoov
    case missingAudioTrack
    case missingEsds
    case invalidEsds
    case unsupportedAudioFormat
    case invalidFragment(String)
    case decoderSetupFailed(String)
    case decodeFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyData:
            return "El segmento de audio MP4 está vacío."
        case let .truncatedBox(type):
            return "La caja MP4 «\(type)» está truncada o incompleta."
        case let .invalidBoxSize(type):
            return "La caja MP4 «\(type)» declara un tamaño inválido."
        case .missingMoov:
            return "No se encontró la caja de metadatos «moov» en el segmento de inicialización."
        case .missingAudioTrack:
            return "No se encontró ninguna pista de audio AAC compatible («mp4a») en «moov»."
        case .missingEsds:
            return "Falta la caja «esds» con la configuración del flujo AAC."
        case .invalidEsds:
            return "La configuración «esds» / AudioSpecificConfig no es válida."
        case .unsupportedAudioFormat:
            return "El flujo de audio no utiliza un perfil AAC compatible."
        case let .invalidFragment(detail):
            return "El fragmento MP4 no es válido: \(detail)"
        case let .decoderSetupFailed(detail):
            return "No se pudo inicializar el decodificador AAC en memoria: \(detail)"
        case let .decodeFailed(detail):
            return "Error al decodificar los paquetes AAC a PCM: \(detail)"
        }
    }
}

/// In-memory fragmented MP4 (ISO BMFF) reader and AAC-to-PCM decoder.
/// Parses `moov` (`mdhd`, `mp4a`/`esds`, `trex`) and optional `sidx` from the init segment,
/// extracts raw AAC packets from `moof`/`traf`/`trun` + `mdat` fragments, and decodes them
/// to 22 050 Hz mono Float32 PCM using `AVAudioConverter` without ever touching disk.
struct FragmentedAACReader: Sendable {
    let timescale: UInt32
    let sampleRate: Int
    let channelCount: Int
    let audioObjectType: Int
    let durationSec: Double?
    let esdsMagicCookie: Data
    let audioSpecificConfig: Data
    let defaultSampleSize: UInt32
    private let sidxSegments: [ByteRange]

    init(initSegment: Data) throws {
        guard !initSegment.isEmpty else {
            throw FragmentedAACError.emptyData
        }
        let initData = initSegment.startIndex == 0 ? initSegment : Data(initSegment)

        let topBoxes = try Self.parseInitTopLevelBoxes(in: initData)
        guard let moov = topBoxes.first(where: { $0.type == "moov" }) else {
            throw FragmentedAACError.missingMoov
        }

        let moovChildren = try Self.parseBoxes(in: initData, range: moov.payloadRange)
        let mvhdDurationSec = Self.parseMvhdDurationSec(in: initData, moovChildren: moovChildren)
        let trexDefaultSampleSize = Self.parseTrexDefaultSampleSize(in: initData, moovChildren: moovChildren)

        var parsedAudio: ParsedAudioTrack?
        for trak in moovChildren where trak.type == "trak" {
            if let candidate = try Self.parseAudioTrack(in: initData, trak: trak) {
                parsedAudio = candidate
                break
            }
        }
        guard let audio = parsedAudio else {
            throw FragmentedAACError.missingAudioTrack
        }

        var parsedSegments: [ByteRange] = []
        for sidx in topBoxes where sidx.type == "sidx" {
            let entries = try Self.parseSidx(in: initData, box: sidx)
            parsedSegments.append(contentsOf: entries)
        }

        self.timescale = audio.timescale
        self.sampleRate = audio.sampleRate
        self.channelCount = audio.channelCount
        self.audioObjectType = audio.audioObjectType
        self.esdsMagicCookie = audio.esdsMagicCookie
        self.audioSpecificConfig = audio.audioSpecificConfig
        self.defaultSampleSize = trexDefaultSampleSize
        self.sidxSegments = parsedSegments

        if !parsedSegments.isEmpty {
            let sidxTotal = parsedSegments.reduce(0.0) { $0 + $1.durationSec }
            self.durationSec = sidxTotal > 0.0 ? sidxTotal : (audio.durationSec ?? mvhdDurationSec)
        } else {
            self.durationSec = audio.durationSec ?? mvhdDurationSec
        }
    }

    /// Returns the media segment byte ranges discovered in `sidx` (empty if no `sidx` box was present).
    func segments() -> [ByteRange] {
        sidxSegments
    }

    /// Extracts raw AAC access units from a fragmented MP4 chunk (`moof` + `mdat`) without decoding.
    func extractPackets(from fragment: Data) throws -> [Range<Int>] {
        guard !fragment.isEmpty else {
            throw FragmentedAACError.emptyData
        }
        let fragData = fragment.startIndex == 0 ? fragment : Data(fragment)

        let boxes = try Self.parseBoxes(in: fragData, range: 0..<fragData.count)
        var packetRanges: [Range<Int>] = []

        var i = 0
        while i < boxes.count {
            let box = boxes[i]
            if box.type == "moof" {
                let nextMdat = boxes[(i + 1)...].first(where: { $0.type == "mdat" })
                let moofPackets = try Self.parseMoofPackets(
                    in: fragData,
                    moof: box,
                    mdat: nextMdat,
                    fallbackSampleSize: defaultSampleSize
                )
                packetRanges.append(contentsOf: moofPackets)
            }
            i += 1
        }

        if packetRanges.isEmpty {
            throw FragmentedAACError.invalidFragment("No se encontraron paquetes AAC en «moof»/«mdat».")
        }
        return packetRanges
    }

    /// Extracts AAC packets from `fragment` (`moof` + `mdat`) and decodes them in memory
    /// to mono Float32 PCM at 22 050 Hz (`MixScan.sampleRate`).
    func decode(fragment: Data) throws -> [Float] {
        let fragData = fragment.startIndex == 0 ? fragment : Data(fragment)
        let packetRanges = try extractPackets(from: fragData)
        return try decodeRawAACPackets(in: fragData, packetRanges: packetRanges)
    }

    /// Decodes an array of raw AAC access units in memory using `AVAudioConverter`.
    func decodeRawAACPackets(_ packets: [Data]) throws -> [Float] {
        guard !packets.isEmpty else { return [] }
        var combined = Data()
        var ranges: [Range<Int>] = []
        ranges.reserveCapacity(packets.count)
        for packet in packets where !packet.isEmpty {
            let start = combined.count
            combined.append(packet)
            ranges.append(start..<combined.count)
        }
        guard !ranges.isEmpty else { return [] }
        return try decodeRawAACPackets(in: combined, packetRanges: ranges)
    }

    private final class PacketCursor: @unchecked Sendable {
        var index = 0
    }

    private func decodeRawAACPackets(in buffer: Data, packetRanges: [Range<Int>]) throws -> [Float] {
        var inDesc = AudioStreamBasicDescription(
            mSampleRate: Double(sampleRate),
            mFormatID: kAudioFormatMPEG4AAC,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: 1024,
            mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(channelCount),
            mBitsPerChannel: 0,
            mReserved: 0
        )
        guard let inputFormat = AVAudioFormat(streamDescription: &inDesc) else {
            throw FragmentedAACError.decoderSetupFailed("Formato de entrada AAC inválido.")
        }
        if !esdsMagicCookie.isEmpty {
            inputFormat.magicCookie = esdsMagicCookie
        }

        guard let outputFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Double(MixScan.sampleRate),
            channels: 1,
            interleaved: false
        ) else {
            throw FragmentedAACError.decoderSetupFailed("Formato de salida PCM 22 050 Hz inválido.")
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            throw FragmentedAACError.decoderSetupFailed("AVAudioConverter no pudo abrir el códec AAC.")
        }
        if !esdsMagicCookie.isEmpty {
            converter.magicCookie = esdsMagicCookie
        }

        let maxPacketSize = max(1, packetRanges.map(\.count).max() ?? 1)
        let compressedBuffer = AVAudioCompressedBuffer(
            format: inputFormat,
            packetCapacity: 1,
            maximumPacketSize: maxPacketSize
        )

        let outFrameCapacity: AVAudioFrameCount = 4096
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: outFrameCapacity) else {
            throw FragmentedAACError.decoderSetupFailed("No se pudo reservar el búfer PCM de salida.")
        }

        let estimatedOutSamples = Int(
            ceil(Double(packetRanges.count) * 1024.0 * (Double(MixScan.sampleRate) / Double(max(1, sampleRate))))
        )
        var pcm: [Float] = []
        pcm.reserveCapacity(max(0, estimatedOutSamples))

        let cursor = PacketCursor()
        var emptyReads = 0

        while true {
            outputBuffer.frameLength = 0
            var convertError: NSError?

            let status = converter.convert(to: outputBuffer, error: &convertError) { _, outStatus in
                guard cursor.index < packetRanges.count else {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                let slice = packetRanges[cursor.index]
                cursor.index += 1
                let packetSize = slice.count
                compressedBuffer.packetCount = 1
                compressedBuffer.byteLength = UInt32(packetSize)
                buffer.withUnsafeBytes { rawBuf in
                    if let base = rawBuf.baseAddress {
                        memcpy(compressedBuffer.data, base.advanced(by: slice.lowerBound), packetSize)
                    }
                }
                if let desc = compressedBuffer.packetDescriptions {
                    desc[0] = AudioStreamPacketDescription(
                        mStartOffset: 0,
                        mVariableFramesInPacket: 0,
                        mDataByteSize: UInt32(packetSize)
                    )
                }
                outStatus.pointee = .haveData
                return compressedBuffer
            }

            let frameCount = Int(outputBuffer.frameLength)
            if frameCount > 0, let channelData = outputBuffer.floatChannelData {
                let channelPtr = channelData[0]
                pcm.append(contentsOf: UnsafeBufferPointer(start: channelPtr, count: frameCount))
                emptyReads = 0
            } else {
                emptyReads += 1
            }

            switch status {
            case .haveData:
                if emptyReads > 16 && cursor.index >= packetRanges.count {
                    return pcm
                }
            case .inputRanDry:
                if cursor.index >= packetRanges.count {
                    return pcm
                }
            case .endOfStream:
                return pcm
            case .error:
                throw FragmentedAACError.decodeFailed(
                    convertError?.localizedDescription ?? "Error desconocido del decodificador."
                )
            @unknown default:
                return pcm
            }
        }
    }

    // MARK: - ISO BMFF Box Structures & Parsing

    private struct Box {
        let type: String
        let start: Int
        let payloadStart: Int
        let end: Int

        var payloadRange: Range<Int> { payloadStart..<end }
    }

    private struct ParsedAudioTrack {
        let timescale: UInt32
        let durationSec: Double?
        let sampleRate: Int
        let channelCount: Int
        let audioObjectType: Int
        let esdsMagicCookie: Data
        let audioSpecificConfig: Data
    }

    private static let aacSamplingFrequencies: [Int] = [
        96_000, 88_200, 64_000, 48_000, 44_100, 32_000,
        24_000, 22_050, 16_000, 12_000, 11_025, 8_000, 7_350
    ]

    private static func parseInitTopLevelBoxes(in data: Data) throws -> [Box] {
        var boxes: [Box] = []
        var offset = 0
        let limit = data.count
        var foundMoov = false

        while offset < limit {
            guard limit - offset >= 8 else {
                if foundMoov { break }
                throw FragmentedAACError.truncatedBox("header")
            }
            let size32 = readUInt32BE(data, at: offset)
            let type = readFourCC(data, at: offset + 4)

            // Stop once media fragments begin after `moov` (e.g. a 16 KiB prefix fetch).
            if foundMoov && (type == "moof" || type == "mdat" || type == "styp") {
                break
            }

            let boxSize: Int
            let headerSize: Int
            if size32 == 1 {
                guard limit - offset >= 16 else {
                    throw FragmentedAACError.truncatedBox(type)
                }
                let size64 = readUInt64BE(data, at: offset + 8)
                guard size64 >= 16, size64 <= UInt64(limit - offset) else {
                    throw FragmentedAACError.truncatedBox(type)
                }
                boxSize = Int(size64)
                headerSize = 16
            } else if size32 == 0 {
                boxSize = limit - offset
                headerSize = 8
            } else {
                guard size32 >= 8 else {
                    throw FragmentedAACError.invalidBoxSize(type)
                }
                guard Int(size32) <= limit - offset else {
                    throw FragmentedAACError.truncatedBox(type)
                }
                boxSize = Int(size32)
                headerSize = 8
            }

            let boxEnd = offset + boxSize
            boxes.append(Box(type: type, start: offset, payloadStart: offset + headerSize, end: boxEnd))
            if type == "moov" { foundMoov = true }
            offset = boxEnd
        }

        return boxes
    }

    private static func parseBoxes(in data: Data, range: Range<Int>) throws -> [Box] {
        var boxes: [Box] = []
        var offset = range.lowerBound
        let limit = range.upperBound

        while offset < limit {
            guard limit - offset >= 8 else {
                throw FragmentedAACError.truncatedBox("header")
            }
            let size32 = readUInt32BE(data, at: offset)
            let type = readFourCC(data, at: offset + 4)

            let boxSize: Int
            let headerSize: Int
            if size32 == 1 {
                guard limit - offset >= 16 else {
                    throw FragmentedAACError.truncatedBox(type)
                }
                let size64 = readUInt64BE(data, at: offset + 8)
                guard size64 >= 16, size64 <= UInt64(limit - offset) else {
                    throw FragmentedAACError.truncatedBox(type)
                }
                boxSize = Int(size64)
                headerSize = 16
            } else if size32 == 0 {
                boxSize = limit - offset
                headerSize = 8
            } else {
                guard size32 >= 8 else {
                    throw FragmentedAACError.invalidBoxSize(type)
                }
                guard Int(size32) <= limit - offset else {
                    throw FragmentedAACError.truncatedBox(type)
                }
                boxSize = Int(size32)
                headerSize = 8
            }

            let boxEnd = offset + boxSize
            boxes.append(Box(type: type, start: offset, payloadStart: offset + headerSize, end: boxEnd))
            offset = boxEnd
        }

        return boxes
    }

    private static func parseMvhdDurationSec(in data: Data, moovChildren: [Box]) -> Double? {
        guard let mvhd = moovChildren.first(where: { $0.type == "mvhd" }) else { return nil }
        let p = mvhd.payloadStart
        guard mvhd.end - p >= 20 else { return nil }
        let version = data[p]
        if version == 1 {
            guard mvhd.end - p >= 32 else { return nil }
            let timescale = readUInt32BE(data, at: p + 20)
            let duration = readUInt64BE(data, at: p + 24)
            guard timescale > 0, duration > 0, duration != UInt64.max else { return nil }
            return Double(duration) / Double(timescale)
        } else {
            let timescale = readUInt32BE(data, at: p + 12)
            let duration = readUInt32BE(data, at: p + 16)
            guard timescale > 0, duration > 0, duration != UInt32.max else { return nil }
            return Double(duration) / Double(timescale)
        }
    }

    private static func parseTrexDefaultSampleSize(in data: Data, moovChildren: [Box]) -> UInt32 {
        guard let mvex = moovChildren.first(where: { $0.type == "mvex" }),
              let mvexChildren = try? parseBoxes(in: data, range: mvex.payloadRange),
              let trex = mvexChildren.first(where: { $0.type == "trex" }) else {
            return 0
        }
        let p = trex.payloadStart
        // version/flags(4) + trackId(4) + defaultSampleDescIdx(4) + defaultSampleDuration(4) + defaultSampleSize(4)
        guard trex.end - p >= 20 else { return 0 }
        return readUInt32BE(data, at: p + 16)
    }

    private static func parseAudioTrack(in data: Data, trak: Box) throws -> ParsedAudioTrack? {
        let trakChildren = try parseBoxes(in: data, range: trak.payloadRange)
        guard let mdia = trakChildren.first(where: { $0.type == "mdia" }) else { return nil }
        let mdiaChildren = try parseBoxes(in: data, range: mdia.payloadRange)

        var timescale: UInt32 = 0
        var durationSec: Double?
        if let mdhd = mdiaChildren.first(where: { $0.type == "mdhd" }) {
            let p = mdhd.payloadStart
            guard mdhd.end - p >= 20 else {
                throw FragmentedAACError.truncatedBox("mdhd")
            }
            let version = data[p]
            if version == 1 {
                guard mdhd.end - p >= 32 else {
                    throw FragmentedAACError.truncatedBox("mdhd")
                }
                timescale = readUInt32BE(data, at: p + 20)
                let dur = readUInt64BE(data, at: p + 24)
                if timescale > 0 && dur > 0 && dur != UInt64.max {
                    durationSec = Double(dur) / Double(timescale)
                }
            } else {
                timescale = readUInt32BE(data, at: p + 12)
                let dur = readUInt32BE(data, at: p + 16)
                if timescale > 0 && dur > 0 && dur != UInt32.max {
                    durationSec = Double(dur) / Double(timescale)
                }
            }
        }

        guard let minf = mdiaChildren.first(where: { $0.type == "minf" }) else { return nil }
        let minfChildren = try parseBoxes(in: data, range: minf.payloadRange)
        guard let stbl = minfChildren.first(where: { $0.type == "stbl" }) else { return nil }
        let stblChildren = try parseBoxes(in: data, range: stbl.payloadRange)
        guard let stsd = stblChildren.first(where: { $0.type == "stsd" }) else { return nil }

        // stsd is a full box: 4 bytes version/flags + 4 bytes entry_count
        guard stsd.end - stsd.payloadStart >= 8 else {
            throw FragmentedAACError.truncatedBox("stsd")
        }
        let entries = try parseBoxes(in: data, range: (stsd.payloadStart + 8)..<stsd.end)
        guard let mp4a = entries.first(where: { $0.type == "mp4a" }) else {
            return nil
        }

        let p = mp4a.payloadStart
        guard mp4a.end - p >= 28 else {
            throw FragmentedAACError.truncatedBox("mp4a")
        }
        let audioEntryVersion = readUInt16BE(data, at: p + 8)
        let entryHeaderLen: Int
        switch audioEntryVersion {
        case 1: entryHeaderLen = 44
        case 2: entryHeaderLen = 64
        default: entryHeaderLen = 28
        }
        guard mp4a.end - p >= entryHeaderLen else {
            throw FragmentedAACError.truncatedBox("mp4a")
        }

        let headerChannels = Int(readUInt16BE(data, at: p + 16))
        let headerSampleRate = Int(readUInt32BE(data, at: p + 24) >> 16)

        let mp4aChildren = try parseBoxes(in: data, range: (p + entryHeaderLen)..<mp4a.end)
        guard let esds = mp4aChildren.first(where: { $0.type == "esds" }) else {
            throw FragmentedAACError.missingEsds
        }
        guard esds.end - esds.payloadStart >= 4 else {
            throw FragmentedAACError.truncatedBox("esds")
        }

        let esdsDescriptorData = data.subdata(in: (esds.payloadStart + 4)..<esds.end)
        let asc = try extractAudioSpecificConfig(fromEsdsPayload: esdsDescriptorData)
        let parsedAsc = try parseAudioSpecificConfig(asc)

        let finalSampleRate = parsedAsc.sampleRate > 0 ? parsedAsc.sampleRate : headerSampleRate
        let finalChannels = parsedAsc.channelCount > 0 ? parsedAsc.channelCount : max(1, headerChannels)
        guard finalSampleRate > 0, finalChannels > 0 else {
            throw FragmentedAACError.unsupportedAudioFormat
        }
        let finalTimescale = timescale > 0 ? timescale : UInt32(finalSampleRate)

        return ParsedAudioTrack(
            timescale: finalTimescale,
            durationSec: durationSec,
            sampleRate: finalSampleRate,
            channelCount: finalChannels,
            audioObjectType: parsedAsc.audioObjectType,
            esdsMagicCookie: esdsDescriptorData,
            audioSpecificConfig: asc
        )
    }

    /// Parses an ISO 14496-1 ES_Descriptor (`0x03`) -> DecoderConfigDescriptor (`0x04`) -> DecoderSpecificInfo (`0x05`).
    private static func extractAudioSpecificConfig(fromEsdsPayload payload: Data) throws -> Data {
        var offset = 0
        let count = payload.count

        func readDescriptorLength() throws -> Int {
            var length = 0
            for _ in 0..<4 {
                guard offset < count else { throw FragmentedAACError.invalidEsds }
                let byte = payload[offset]
                offset += 1
                length = (length << 7) | Int(byte & 0x7F)
                if (byte & 0x80) == 0 {
                    return length
                }
            }
            return length
        }

        while offset < count {
            let tag = payload[offset]
            offset += 1
            let descLen = try readDescriptorLength()
            guard offset + descLen <= count else {
                throw FragmentedAACError.invalidEsds
            }
            let descEnd = offset + descLen

            if tag == 0x03 {
                // ES_Descriptor: ES_ID (2 bytes) + flags (1 byte)
                guard descEnd - offset >= 3 else { throw FragmentedAACError.invalidEsds }
                let flags = payload[offset + 2]
                offset += 3
                if (flags & 0x80) != 0 { offset += 2 } // streamDependenceFlag -> dependsOn_ES_ID
                if (flags & 0x40) != 0 { // URL_Flag -> URLlength + URLstring
                    guard offset < descEnd else { throw FragmentedAACError.invalidEsds }
                    let urlLen = Int(payload[offset])
                    offset += 1 + urlLen
                }
                if (flags & 0x20) != 0 { offset += 2 } // OCRstreamFlag -> OCR_ES_Id
                guard offset <= descEnd else { throw FragmentedAACError.invalidEsds }
                // Continue into child descriptors inside ES_Descriptor.
            } else if tag == 0x04 {
                // DecoderConfigDescriptor: objectTypeIndication(1) + streamType(1) + bufferSizeDB(3) + maxBitrate(4) + avgBitrate(4) = 13 bytes
                guard descEnd - offset >= 13 else { throw FragmentedAACError.invalidEsds }
                offset += 13
                // Continue into child DecoderSpecificInfo descriptor.
            } else if tag == 0x05 {
                guard descLen >= 2 else { throw FragmentedAACError.invalidEsds }
                return payload.subdata(in: offset..<descEnd)
            } else {
                offset = descEnd
            }
        }

        throw FragmentedAACError.invalidEsds
    }

    private struct ParsedASC {
        let audioObjectType: Int
        let sampleRate: Int
        let channelCount: Int
    }

    /// Parses ISO 14496-3 AudioSpecificConfig (minimum 2 bytes).
    private static func parseAudioSpecificConfig(_ asc: Data) throws -> ParsedASC {
        guard asc.count >= 2 else {
            throw FragmentedAACError.invalidEsds
        }
        let b0 = UInt32(asc[0])
        let b1 = UInt32(asc[1])
        let audioObjectType = Int((b0 >> 3) & 0x1F)
        let freqIndex = Int(((b0 & 0x07) << 1) | ((b1 >> 7) & 0x01))

        let sampleRate: Int
        let channelConfig: Int
        if freqIndex == 15 {
            guard asc.count >= 5 else { throw FragmentedAACError.invalidEsds }
            let b2 = UInt32(asc[2])
            let b3 = UInt32(asc[3])
            let b4 = UInt32(asc[4])
            let high: UInt32 = (b1 & 0x7F) << 17
            let middle: UInt32 = (b2 << 9) | (b3 << 1)
            let low: UInt32 = (b4 >> 7) & 0x01
            sampleRate = Int(high | middle | low)
            channelConfig = Int((b4 >> 3) & 0x0F)
        } else if freqIndex < aacSamplingFrequencies.count {
            sampleRate = aacSamplingFrequencies[freqIndex]
            channelConfig = Int((b1 >> 3) & 0x0F)
        } else {
            throw FragmentedAACError.invalidEsds
        }

        let channelCount = channelConfig == 7 ? 8 : channelConfig
        return ParsedASC(
            audioObjectType: audioObjectType,
            sampleRate: sampleRate,
            channelCount: channelCount
        )
    }

    private static func parseSidx(in data: Data, box: Box) throws -> [ByteRange] {
        var offset = box.payloadStart
        guard box.end - offset >= 12 else {
            throw FragmentedAACError.truncatedBox("sidx")
        }
        let version = data[offset]
        offset += 4 // version(1) + flags(3)
        offset += 4 // reference_ID(4)
        let timescale = readUInt32BE(data, at: offset)
        offset += 4
        guard timescale > 0 else {
            throw FragmentedAACError.invalidBoxSize("sidx")
        }

        let firstOffset: Int64
        if version == 0 {
            guard box.end - offset >= 12 else {
                throw FragmentedAACError.truncatedBox("sidx")
            }
            offset += 4 // earliest_presentation_time
            firstOffset = Int64(readUInt32BE(data, at: offset))
            offset += 4
        } else {
            guard box.end - offset >= 20 else {
                throw FragmentedAACError.truncatedBox("sidx")
            }
            offset += 8 // earliest_presentation_time
            let value = readUInt64BE(data, at: offset)
            guard value <= UInt64(Int64.max - Int64(box.end)) else { throw FragmentedAACError.invalidBoxSize("sidx") }
            firstOffset = Int64(value)
            offset += 8
        }

        offset += 2 // reserved
        let refCount = Int(readUInt16BE(data, at: offset))
        offset += 2

        guard box.end - offset >= refCount * 12 else {
            throw FragmentedAACError.truncatedBox("sidx")
        }

        var segments: [ByteRange] = []
        segments.reserveCapacity(refCount)
        var currentByteOffset = Int64(box.end) + firstOffset
        var currentTimeSec = 0.0

        for _ in 0..<refCount {
            let word0 = readUInt32BE(data, at: offset)
            let subsegmentDuration = readUInt32BE(data, at: offset + 4)
            offset += 12

            let referenceType = (word0 >> 31) & 1
            let referencedSize = Int64(word0 & 0x7FFF_FFFF)
            let durationSec = Double(subsegmentDuration) / Double(timescale)

            guard currentByteOffset <= Int64.max - referencedSize else { throw FragmentedAACError.invalidBoxSize("sidx") }
            if referenceType == 0 && referencedSize > 0 {
                segments.append(
                    ByteRange(
                        start: currentByteOffset,
                        end: currentByteOffset + referencedSize - 1,
                        startTimeSec: currentTimeSec,
                        durationSec: durationSec
                    )
                )
            }
            currentByteOffset += referencedSize
            currentTimeSec += durationSec
        }

        return segments
    }

    private static func parseMoofPackets(
        in data: Data,
        moof: Box,
        mdat: Box?,
        fallbackSampleSize: UInt32
    ) throws -> [Range<Int>] {
        let moofChildren = try parseBoxes(in: data, range: moof.payloadRange)
        var result: [Range<Int>] = []

        for traf in moofChildren where traf.type == "traf" {
            let trafChildren = try parseBoxes(in: data, range: traf.payloadRange)

            var defaultSampleSize = fallbackSampleSize
            var baseDataOffset: Int64?
            var defaultBaseIsMoof = false

            if let tfhd = trafChildren.first(where: { $0.type == "tfhd" }) {
                var p = tfhd.payloadStart
                guard tfhd.end - p >= 8 else {
                    throw FragmentedAACError.truncatedBox("tfhd")
                }
                let flags = (UInt32(data[p + 1]) << 16) | (UInt32(data[p + 2]) << 8) | UInt32(data[p + 3])
                p += 8 // version/flags(4) + track_ID(4)
                defaultBaseIsMoof = (flags & 0x020000) != 0

                if (flags & 0x000001) != 0 {
                    guard tfhd.end - p >= 8 else { throw FragmentedAACError.truncatedBox("tfhd") }
                    baseDataOffset = Int64(readUInt64BE(data, at: p))
                    p += 8
                }
                if (flags & 0x000002) != 0 {
                    guard tfhd.end - p >= 4 else { throw FragmentedAACError.truncatedBox("tfhd") }
                    p += 4 // sample_description_index
                }
                if (flags & 0x000008) != 0 {
                    guard tfhd.end - p >= 4 else { throw FragmentedAACError.truncatedBox("tfhd") }
                    p += 4 // default_sample_duration
                }
                if (flags & 0x000010) != 0 {
                    guard tfhd.end - p >= 4 else { throw FragmentedAACError.truncatedBox("tfhd") }
                    defaultSampleSize = readUInt32BE(data, at: p)
                    p += 4
                }
                if (flags & 0x000020) != 0 {
                    guard tfhd.end - p >= 4 else { throw FragmentedAACError.truncatedBox("tfhd") }
                    p += 4 // default_sample_flags
                }
            }

            var cursorOffset = mdat?.payloadStart ?? moof.end

            for trun in trafChildren where trun.type == "trun" {
                var p = trun.payloadStart
                guard trun.end - p >= 8 else {
                    throw FragmentedAACError.truncatedBox("trun")
                }
                let flags = (UInt32(data[p + 1]) << 16) | (UInt32(data[p + 2]) << 8) | UInt32(data[p + 3])
                let sampleCount = Int(readUInt32BE(data, at: p + 4))
                p += 8

                var dataOffset: Int32?
                if (flags & 0x000001) != 0 {
                    guard trun.end - p >= 4 else { throw FragmentedAACError.truncatedBox("trun") }
                    dataOffset = Int32(bitPattern: readUInt32BE(data, at: p))
                    p += 4
                }
                if (flags & 0x000004) != 0 {
                    guard trun.end - p >= 4 else { throw FragmentedAACError.truncatedBox("trun") }
                    p += 4 // first_sample_flags
                }

                let hasDuration = (flags & 0x000100) != 0
                let hasSize = (flags & 0x000200) != 0
                let hasFlags = (flags & 0x000400) != 0
                let hasCto = (flags & 0x000800) != 0
                let perSampleBytes = (hasDuration ? 4 : 0) + (hasSize ? 4 : 0) + (hasFlags ? 4 : 0) + (hasCto ? 4 : 0)
                guard trun.end - p >= sampleCount * perSampleBytes else {
                    throw FragmentedAACError.truncatedBox("trun")
                }

                var sampleOffset: Int
                if let dataOffset {
                    let base: Int
                    if let baseDataOffset, !defaultBaseIsMoof, baseDataOffset >= 0, baseDataOffset <= Int64(data.count) {
                        base = Int(baseDataOffset)
                    } else {
                        base = moof.start
                    }
                    let candidate = base + Int(dataOffset)
                    if candidate >= 0 && candidate <= data.count {
                        sampleOffset = candidate
                    } else if let mdat {
                        sampleOffset = mdat.payloadStart
                    } else {
                        throw FragmentedAACError.invalidFragment("El desplazamiento «data_offset» sale de los límites.")
                    }
                } else {
                    sampleOffset = cursorOffset
                }

                for _ in 0..<sampleCount {
                    if hasDuration { p += 4 }
                    let size: Int
                    if hasSize {
                        size = Int(readUInt32BE(data, at: p))
                        p += 4
                    } else {
                        size = Int(defaultSampleSize)
                    }
                    if hasFlags { p += 4 }
                    if hasCto { p += 4 }

                    guard size > 0, sampleOffset >= 0, sampleOffset + size <= data.count else {
                        throw FragmentedAACError.invalidFragment("Un paquete AAC excede el tamaño de «mdat».")
                    }
                    result.append(sampleOffset..<(sampleOffset + size))
                    sampleOffset += size
                }
                cursorOffset = sampleOffset
            }
        }

        return result
    }

    // MARK: - Big-Endian Readers

    @inline(__always)
    private static func readUInt16BE(_ data: Data, at offset: Int) -> UInt16 {
        (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
    }

    @inline(__always)
    private static func readUInt32BE(_ data: Data, at offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24) |
        (UInt32(data[offset + 1]) << 16) |
        (UInt32(data[offset + 2]) << 8) |
        UInt32(data[offset + 3])
    }

    @inline(__always)
    private static func readUInt64BE(_ data: Data, at offset: Int) -> UInt64 {
        (UInt64(readUInt32BE(data, at: offset)) << 32) | UInt64(readUInt32BE(data, at: offset + 4))
    }

    private static func readFourCC(_ data: Data, at offset: Int) -> String {
        let bytes = [data[offset], data[offset + 1], data[offset + 2], data[offset + 3]]
        return String(bytes: bytes, encoding: .isoLatin1) ?? "????"
    }
}
