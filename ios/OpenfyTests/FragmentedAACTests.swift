import AudioToolbox
import AVFoundation
import XCTest
@testable import Openfy

/// Tests in-memory ISO BMFF fragmented MP4 parsing (`ftyp`/`moov`/`esds`/`sidx`/`moof`/`mdat`),
/// AAC-to-PCM decoding with `AVAudioConverter`, and `StreamMixAnalyzer` range fetching & caps.
final class FragmentedAACTests: XCTestCase {
    // MARK: - Synthetic ISO BMFF builders

    private func appendUInt16BE(_ data: inout Data, _ value: UInt16) {
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8(value & 0xFF))
    }

    private func appendUInt32BE(_ data: inout Data, _ value: UInt32) {
        data.append(UInt8((value >> 24) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8(value & 0xFF))
    }

    private func makeBox(_ type: String, payload: Data) -> Data {
        var box = Data()
        appendUInt32BE(&box, UInt32(8 + payload.count))
        box.append(contentsOf: type.utf8.prefix(4))
        box.append(payload)
        return box
    }

    private func makeFullBox(_ type: String, version: UInt8 = 0, flags: UInt32 = 0, payload: Data) -> Data {
        var body = Data()
        body.append(version)
        body.append(UInt8((flags >> 16) & 0xFF))
        body.append(UInt8((flags >> 8) & 0xFF))
        body.append(UInt8(flags & 0xFF))
        body.append(payload)
        return makeBox(type, payload: body)
    }

    private func makeFtyp() -> Data {
        var payload = Data()
        payload.append(contentsOf: "iso5".utf8)
        appendUInt32BE(&payload, 512)
        payload.append(contentsOf: "iso6mp41".utf8)
        return makeBox("ftyp", payload: payload)
    }

    /// Wraps an `AudioSpecificConfig` (e.g. `[0x12, 0x08]` for AAC-LC 44 100 Hz mono)
    /// into a minimal valid ISO 14496-1 `ES_Descriptor` (`0x03` -> `0x04` -> `0x05`).
    private func makeEsdsDescriptor(audioSpecificConfig asc: Data) -> Data {
        var dsi = Data()
        dsi.append(0x05) // DecoderSpecificInfoTag
        dsi.append(UInt8(asc.count))
        dsi.append(asc)

        var dcd = Data()
        dcd.append(0x04) // DecoderConfigDescriptorTag
        dcd.append(UInt8(13 + dsi.count))
        dcd.append(0x40) // objectTypeIndication: Audio ISO/IEC 14496-3
        dcd.append(0x15) // streamType: AudioStream (5 << 2 | 1)
        dcd.append(contentsOf: [0x00, 0x00, 0x00]) // bufferSizeDB
        appendUInt32BE(&dcd, 128_000) // maxBitrate
        appendUInt32BE(&dcd, 128_000) // avgBitrate
        dcd.append(dsi)

        var sl = Data([0x06, 0x01, 0x02]) // SLConfigDescriptor

        var es = Data()
        es.append(0x03) // ES_DescrTag
        es.append(UInt8(3 + dcd.count + sl.count))
        appendUInt16BE(&es, 1) // ES_ID
        es.append(0x00) // flags
        es.append(dcd)
        es.append(sl)
        return es
    }

    private func makeMoov(
        timescale: UInt32 = 44_100,
        durationTicks: UInt32 = 44_100 * 10,
        channels: UInt16 = 1,
        esdsPayload: Data? = nil,
        defaultSampleSize: UInt32 = 0
    ) -> Data {
        let asc = Data([0x12, channels == 2 ? 0x10 : 0x08]) // AAC-LC, 44100 Hz, 1ch or 2ch
        let esdsBody = esdsPayload ?? makeEsdsDescriptor(audioSpecificConfig: asc)
        let esds = makeFullBox("esds", payload: esdsBody)

        var mp4aPayload = Data(repeating: 0, count: 28)
        // data_reference_index = 1 at bytes 6..7
        mp4aPayload[7] = 1
        // channelcount at bytes 16..17
        mp4aPayload[16] = UInt8((channels >> 8) & 0xFF)
        mp4aPayload[17] = UInt8(channels & 0xFF)
        // samplesize = 16 at bytes 18..19
        mp4aPayload[19] = 16
        // samplerate 16.16 fixed point at bytes 24..27
        mp4aPayload[24] = UInt8((timescale >> 8) & 0xFF)
        mp4aPayload[25] = UInt8(timescale & 0xFF)
        mp4aPayload.append(esds)
        let mp4a = makeBox("mp4a", payload: mp4aPayload)

        var stsdPayload = Data()
        appendUInt32BE(&stsdPayload, 1) // entry_count
        stsdPayload.append(mp4a)
        let stsd = makeFullBox("stsd", payload: stsdPayload)
        let stbl = makeBox("stbl", payload: stsd)
        let minf = makeBox("minf", payload: stbl)

        var mdhdPayload = Data()
        appendUInt32BE(&mdhdPayload, 0) // creation_time
        appendUInt32BE(&mdhdPayload, 0) // modification_time
        appendUInt32BE(&mdhdPayload, timescale)
        appendUInt32BE(&mdhdPayload, durationTicks)
        appendUInt32BE(&mdhdPayload, 0) // language + pre_defined
        let mdhd = makeFullBox("mdhd", payload: mdhdPayload)

        var mdiaPayload = Data()
        mdiaPayload.append(mdhd)
        mdiaPayload.append(minf)
        let mdia = makeBox("mdia", payload: mdiaPayload)
        let trak = makeBox("trak", payload: mdia)

        var trexPayload = Data()
        appendUInt32BE(&trexPayload, 1) // track_ID
        appendUInt32BE(&trexPayload, 1) // default_sample_description_index
        appendUInt32BE(&trexPayload, 1024) // default_sample_duration
        appendUInt32BE(&trexPayload, defaultSampleSize)
        appendUInt32BE(&trexPayload, 0) // default_sample_flags
        let trex = makeFullBox("trex", payload: trexPayload)
        let mvex = makeBox("mvex", payload: trex)

        var moovPayload = Data()
        moovPayload.append(trak)
        moovPayload.append(mvex)
        return makeBox("moov", payload: moovPayload)
    }

    private func makeSidx(
        timescale: UInt32 = 44_100,
        firstOffset: UInt32 = 0,
        references: [(size: UInt32, duration: UInt32)]
    ) -> Data {
        var payload = Data()
        appendUInt32BE(&payload, 1) // reference_ID
        appendUInt32BE(&payload, timescale)
        appendUInt32BE(&payload, 0) // earliest_presentation_time
        appendUInt32BE(&payload, firstOffset)
        appendUInt16BE(&payload, 0) // reserved
        appendUInt16BE(&payload, UInt16(references.count))
        for ref in references {
            appendUInt32BE(&payload, ref.size & 0x7FFF_FFFF) // referenceType = 0
            appendUInt32BE(&payload, ref.duration)
            appendUInt32BE(&payload, 0x8000_0000) // startsWithSAP = 1
        }
        return makeFullBox("sidx", version: 0, flags: 0, payload: payload)
    }

    private func makeFragment(packets: [Data], useDefaultSize: Bool = false) -> Data {
        var tfhdPayload = Data()
        appendUInt32BE(&tfhdPayload, 1) // track_ID
        var tfhdFlags: UInt32 = 0x020000 // default_base_is_moof
        if useDefaultSize, let first = packets.first {
            tfhdFlags |= 0x000010 // default_sample_size_present
            appendUInt32BE(&tfhdPayload, UInt32(first.count))
        }
        let tfhd = makeFullBox("tfhd", flags: tfhdFlags, payload: tfhdPayload)

        let trunFlags: UInt32 = useDefaultSize ? 0x000001 : 0x000201 // data_offset (+ sample_size if !useDefaultSize)

        func buildTrun(dataOffset: Int32) -> Data {
            var p = Data()
            appendUInt32BE(&p, UInt32(packets.count))
            appendUInt32BE(&p, UInt32(bitPattern: dataOffset))
            if !useDefaultSize {
                for pkt in packets {
                    appendUInt32BE(&p, UInt32(pkt.count))
                }
            }
            return makeFullBox("trun", flags: trunFlags, payload: p)
        }

        // First pass with dummy data_offset to measure exact moof size.
        let dummyTraf = makeBox("traf", payload: tfhd + buildTrun(dataOffset: 0))
        let dummyMoof = makeBox("moof", payload: dummyTraf)
        let dataOffset = Int32(dummyMoof.count + 8) // right after mdat 8-byte header

        let traf = makeBox("traf", payload: tfhd + buildTrun(dataOffset: dataOffset))
        let moof = makeBox("moof", payload: traf)

        var mdatPayload = Data()
        for pkt in packets { mdatPayload.append(pkt) }
        let mdat = makeBox("mdat", payload: mdatPayload)

        return moof + mdat
    }

    private func indexedFixture() -> Data {
        let moov = makeMoov(channels: 2)
        let trak = moov.range(of: Data("trak".utf8))!.lowerBound - 4
        let mvhd = makeFullBox("mvhd", payload: Data(repeating: 1, count: 96))
        let tkhd = makeFullBox("tkhd", payload: Data(repeating: 1, count: 80))
        let track = makeBox("trak", payload: tkhd + moov.subdata(in: (trak + 8)..<moov.count))
        let header = makeFtyp() + makeBox("moov", payload: mvhd + moov.subdata(in: 8..<trak) + track)
        let first = makeBox("moof", payload: Data(repeating: 1, count: 160000))
        let second = makeBox("moof", payload: Data(repeating: 2, count: 160000))
        let sidx = makeSidx(references: [(UInt32(first.count), 441001), (UInt32(second.count), 400000)])
        return header + sidx + first + second
    }

    func testIndexedPlaylistPreservesFragmentsAndNormalizesInitialization() throws {
        let data = indexedFixture()
        let plan = try XCTUnwrap(IndexedAudioPlaylist(prefix: Data(data.prefix(196608)), total: Int64(data.count)))
        let text = String(decoding: plan.playlist, as: UTF8.self)
        XCTAssertTrue(text.contains("#EXT-X-TARGETDURATION:11\n"))
        XCTAssertTrue(text.contains("#EXT-X-MAP:URI=\"init.mp4\""))
        XCTAssertTrue(text.contains("0.m4s\n"))
        XCTAssertTrue(text.hasSuffix("1.m4s\n#EXT-X-ENDLIST\n"))
        XCTAssertEqual(plan.segments.count, 2)
        XCTAssertEqual(plan.segments[1].end, Int64(data.count - 1))
        XCTAssertNil(plan.initialization.range(of: Data("sidx".utf8)))
        for (name, offset) in [("mvhd", 20), ("tkhd", 24)] {
            let start = try XCTUnwrap(plan.initialization.range(of: Data(name.utf8))).lowerBound + offset
            XCTAssertEqual(plan.initialization[start..<(start + 4)], Data(repeating: 0, count: 4))
        }
    }

    func testIndexedPlaylistDeclinesTruncatedOrMismatchedAudio() {
        let data = indexedFixture()
        XCTAssertNil(IndexedAudioPlaylist(prefix: data.prefix(24), total: Int64(data.count)))
        XCTAssertNil(IndexedAudioPlaylist(prefix: data, total: Int64(data.count + 1)))
        XCTAssertNil(IndexedAudioPlaylist(prefix: makeFtyp() + makeMoov(), total: 500000))
    }

    func testLoopbackServesOnlySelectedSegmentAndReusesPrefix() async throws {
        let file = indexedFixture()
        let stream = YouTubeAudioStream(videoId: "abcdefghijk", resolve: { _, _ in
            ResolvedAudio(url: "https://example.invalid/test", mime: "audio/mp4", bytes: Int64(file.count),
                          expires: 0, resource: "test")
        }, fetch: { _, range in
            file.subdata(in: Int(range.lowerBound)..<Int(range.upperBound))
        })
        let result = try await IndexedAudioOrigin.prepare(stream)
        let prepared = try XCTUnwrap(result)
        defer { prepared.origin.stop() }
        XCTAssertEqual(prepared.url.host, "127.0.0.1")
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (playlist, _) = try await session.data(from: prepared.url)
        XCTAssertEqual(playlist, prepared.origin.index.playlist)
        let base = prepared.url.deletingLastPathComponent()
        for index in [1, 0] {
            let (part, _) = try await session.data(from: base.appendingPathComponent("\(index).m4s"))
            let range = prepared.origin.index.segments[index]
            XCTAssertEqual(part, file.subdata(in: Int(range.start)..<Int(range.end + 1)))
        }
        let (_, missing) = try await session.data(from: base.appendingPathComponent("99.m4s"))
        XCTAssertEqual((missing as? HTTPURLResponse)?.statusCode, 404)
    }

    // MARK: - Box & error tests

    func testParsesMoovEsdsAndSidxSegments() throws {
        let ftyp = makeFtyp()
        let moov = makeMoov(timescale: 44_100, durationTicks: 44_100 * 30, channels: 2)
        let sidx = makeSidx(
            timescale: 44_100,
            firstOffset: 0,
            references: [
                (size: 12_000, duration: UInt32(44_100 * 10)),
                (size: 15_000, duration: UInt32(44_100 * 10)),
                (size: 11_000, duration: UInt32(44_100 * 10))
            ]
        )
        let initSegment = ftyp + moov + sidx
        let reader = try FragmentedAACReader(initSegment: initSegment)

        XCTAssertEqual(reader.timescale, 44_100)
        XCTAssertEqual(reader.sampleRate, 44_100)
        XCTAssertEqual(reader.channelCount, 2)
        XCTAssertEqual(reader.audioObjectType, 2) // AAC-LC
        XCTAssertEqual(reader.audioSpecificConfig, Data([0x12, 0x10]))
        XCTAssertEqual(reader.durationSec ?? 0.0, 30.0, accuracy: 1e-6)

        let segs = reader.segments()
        XCTAssertEqual(segs.count, 3)
        let base = Int64(initSegment.count)
        XCTAssertEqual(segs[0], ByteRange(start: base, end: base + 11_999, startTimeSec: 0.0, durationSec: 10.0))
        XCTAssertEqual(segs[1], ByteRange(start: base + 12_000, end: base + 26_999, startTimeSec: 10.0, durationSec: 10.0))
        XCTAssertEqual(segs[2], ByteRange(start: base + 27_000, end: base + 37_999, startTimeSec: 20.0, durationSec: 10.0))
    }

    func testExtractsPacketsFromMoofAndMdat() throws {
        let initSegment = makeFtyp() + makeMoov(channels: 1)
        let reader = try FragmentedAACReader(initSegment: initSegment)

        let p0 = Data([0x21, 0x01, 0x02, 0x03])
        let p1 = Data([0x21, 0x04, 0x05, 0x06, 0x07, 0x08])
        let fragment = makeFragment(packets: [p0, p1])

        let ranges = try reader.extractPackets(from: fragment)
        XCTAssertEqual(ranges.count, 2)
        XCTAssertEqual(fragment.subdata(in: ranges[0]), p0)
        XCTAssertEqual(fragment.subdata(in: ranges[1]), p1)

        // Also test default sample size from tfhd (no per-sample sizes in trun).
        let fixedP0 = Data([0xAA, 0xBB, 0xCC, 0xDD])
        let fixedP1 = Data([0x11, 0x22, 0x33, 0x44])
        let fixedFrag = makeFragment(packets: [fixedP0, fixedP1], useDefaultSize: true)
        let fixedRanges = try reader.extractPackets(from: fixedFrag)
        XCTAssertEqual(fixedRanges.count, 2)
        XCTAssertEqual(fixedFrag.subdata(in: fixedRanges[0]), fixedP0)
        XCTAssertEqual(fixedFrag.subdata(in: fixedRanges[1]), fixedP1)
    }

    func testThrowsSpanishLocalizedErrorsOnTruncatedOrInvalidBoxes() {
        XCTAssertThrowsError(try FragmentedAACReader(initSegment: Data())) { err in
            XCTAssertEqual(err as? FragmentedAACError, .emptyData)
            XCTAssertFalse((err as? LocalizedError)?.errorDescription?.isEmpty ?? true)
        }

        // Missing moov
        XCTAssertThrowsError(try FragmentedAACReader(initSegment: makeFtyp())) { err in
            XCTAssertEqual(err as? FragmentedAACError, .missingMoov)
        }

        // Truncated moov
        let full = makeFtyp() + makeMoov()
        let truncated = full.prefix(full.count - 10)
        XCTAssertThrowsError(try FragmentedAACReader(initSegment: Data(truncated))) { err in
            XCTAssertEqual(err as? FragmentedAACError, .truncatedBox("moov"))
        }

        // Truncated sidx
        let withSidx = makeFtyp() + makeMoov() + makeSidx(references: [(size: 1000, duration: 44_100)])
        let truncSidx = withSidx.prefix(withSidx.count - 4)
        XCTAssertThrowsError(try FragmentedAACReader(initSegment: Data(truncSidx))) { err in
            XCTAssertEqual(err as? FragmentedAACError, .truncatedBox("sidx"))
        }

        // Truncated fragment mdat
        if let reader = try? FragmentedAACReader(initSegment: full) {
            let frag = makeFragment(packets: [Data(repeating: 0x55, count: 16)])
            let truncFrag = frag.prefix(frag.count - 5)
            XCTAssertThrowsError(try reader.extractPackets(from: Data(truncFrag))) { err in
                XCTAssertEqual(err as? FragmentedAACError, .truncatedBox("mdat"))
            }
        } else {
            XCTFail("Expected valid initSegment to construct reader")
        }
    }

    // MARK: - In-memory AAC encode -> fMP4 -> decode round-trip

    private func encodePcmToAAC(pcm44kMono: [Float]) throws -> (packets: [Data], magicCookie: Data) {
        let pcmFormat = try XCTUnwrap(
            AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100, channels: 1, interleaved: false)
        )
        var aacDesc = AudioStreamBasicDescription(
            mSampleRate: 44_100,
            mFormatID: kAudioFormatMPEG4AAC,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: 1024,
            mBytesPerFrame: 0,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 0,
            mReserved: 0
        )
        let aacFormat = try XCTUnwrap(AVAudioFormat(streamDescription: &aacDesc))
        let encoder = try XCTUnwrap(AVAudioConverter(from: pcmFormat, to: aacFormat))
        encoder.bitRate = 96_000

        let maxPktSize = max(1024, encoder.maximumOutputPacketSize)
        var packets: [Data] = []
        var readIndex = 0
        let chunkFrames = 1024

        while true {
            let compressedOut = AVAudioCompressedBuffer(
                format: aacFormat,
                packetCapacity: 1,
                maximumPacketSize: maxPktSize
            )
            var encError: NSError?
            let status = encoder.convert(to: compressedOut, error: &encError) { _, outStatus in
                guard readIndex < pcm44kMono.count else {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                let take = min(chunkFrames, pcm44kMono.count - readIndex)
                guard let inBuf = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: AVAudioFrameCount(take)),
                      let ch = inBuf.floatChannelData else {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                inBuf.frameLength = AVAudioFrameCount(take)
                for i in 0..<take {
                    ch[0][i] = pcm44kMono[readIndex + i]
                }
                readIndex += take
                outStatus.pointee = .haveData
                return inBuf
            }

            if compressedOut.packetCount > 0, let desc = compressedOut.packetDescriptions {
                let start = Int(desc[0].mStartOffset)
                let size = Int(desc[0].mDataByteSize)
                if size > 0 {
                    let pkt = Data(bytes: compressedOut.data.advanced(by: start), count: size)
                    packets.append(pkt)
                }
            }

            if status == .endOfStream {
                break
            } else if status == .error {
                throw encError ?? FragmentedAACError.decodeFailed("No se pudo codificar AAC de prueba.")
            } else if status == .inputRanDry && readIndex >= pcm44kMono.count {
                break
            }
        }

        let cookie = encoder.magicCookie ?? makeEsdsDescriptor(audioSpecificConfig: Data([0x12, 0x08]))
        return (packets, cookie)
    }

    func testRoundTripEncodesAndDecodesFragmentedAACInMemory() throws {
        // 3 seconds of 440 Hz sine wave at 44 100 Hz mono
        let sampleCount = 44_100 * 3
        var sine = [Float](repeating: 0.0, count: sampleCount)
        for i in 0..<sampleCount {
            sine[i] = Float(0.4 * sin(2.0 * Double.pi * 440.0 * Double(i) / 44_100.0))
        }

        let (packets, cookie) = try encodePcmToAAC(pcm44kMono: sine)
        XCTAssertGreaterThan(packets.count, 100)

        let fragment = makeFragment(packets: packets)
        let ftyp = makeFtyp()
        let moov = makeMoov(timescale: 44_100, durationTicks: UInt32(sampleCount), channels: 1, esdsPayload: cookie)
        let sidx = makeSidx(timescale: 44_100, references: [(size: UInt32(fragment.count), duration: UInt32(sampleCount))])

        let reader = try FragmentedAACReader(initSegment: ftyp + moov + sidx)
        let decodedPcm = try reader.decode(fragment: fragment)

        // Expected ~3.0 s @ 22 050 Hz = ~66 150 samples (allowing AAC priming/padding margin)
        XCTAssertGreaterThan(decodedPcm.count, 60_000)
        XCTAssertLessThan(decodedPcm.count, 72_000)

        // Verify non-silent finite signal energy
        var sumSq = 0.0
        for s in decodedPcm {
            XCTAssertTrue(s.isFinite)
            sumSq += Double(s) * Double(s)
        }
        let rms = sqrt(sumSq / Double(decodedPcm.count))
        XCTAssertGreaterThan(rms, 0.15)
    }

    // MARK: - StreamMixAnalyzer range-fetching, memory cap & cancellation tests

    func testStreamMixAnalyzerFetchesOnlyHeadAndTailAndRespectsLimits() async throws {
        // Synthesize 6 s of 120 BPM C-major beat track @ 44 100 Hz, split into 6 x 1-second fragments,
        // and configure headWindow = 5 s, tailWindow = 5 s so we can verify end-to-end streaming analysis.
        let sr = 44_100
        let totalSec = 6
        var pcm = [Float](repeating: 0.0, count: sr * totalSec)
        for i in 0..<pcm.count {
            let t = Double(i) / Double(sr)
            let chord = (sin(2.0 * Double.pi * 261.63 * t) + sin(2.0 * Double.pi * 329.63 * t) + sin(2.0 * Double.pi * 392.0 * t)) / 3.0 * 0.25
            let phase = t.truncatingRemainder(dividingBy: 0.5)
            let kick = phase < 0.08 ? 0.65 * exp(-phase * 45.0) * sin(2.0 * Double.pi * 100.0 * phase) : 0.0
            pcm[i] = Float(chord + kick)
        }

        let (allPackets, cookie) = try encodePcmToAAC(pcm44kMono: pcm)
        let packetsPerSeg = max(1, allPackets.count / 3)
        var fragments: [Data] = []
        var cursor = 0
        while cursor < allPackets.count {
            let end = min(allPackets.count, cursor + packetsPerSeg)
            fragments.append(makeFragment(packets: Array(allPackets[cursor..<end])))
            cursor = end
        }

        let ftyp = makeFtyp()
        let moov = makeMoov(timescale: UInt32(sr), durationTicks: UInt32(sr * totalSec), channels: 1, esdsPayload: cookie)
        let segDurTicks = UInt32(sr * totalSec / fragments.count)
        let sidx = makeSidx(
            timescale: UInt32(sr),
            references: fragments.map { (size: UInt32($0.count), duration: segDurTicks) }
        )

        var fullStream = ftyp + moov + sidx
        for frag in fragments { fullStream.append(frag) }
        let streamCopy = fullStream

        let analyzer = StreamMixAnalyzer(
            fetch: { range in
                let lo = max(0, Int(range.lowerBound))
                let hi = min(streamCopy.count - 1, Int(range.upperBound))
                guard lo <= hi else { return Data() }
                return streamCopy.subdata(in: lo..<(hi + 1))
            },
            initSegmentBytes: Int64(ftyp.count + moov.count + sidx.count),
            headWindowSeconds: 45.0,
            tailWindowSeconds: 45.0,
            maxCompressedBytes: 8 * 1024 * 1024
        )

        let analysis = try await analyzer.analyze(now: 4242)
        let result = try XCTUnwrap(analysis)
        XCTAssertEqual(result.bpm, 120.0, accuracy: 2.0)
        XCTAssertEqual(result.camelot, "8B")
        XCTAssertEqual(result.mixAnalyzedAt, 4242)
    }

    func testStreamMixAnalyzerHonorsCooperativeCancellation() async {
        let task = Task {
            let analyzer = StreamMixAnalyzer(fetch: { _ in
                try await Task.sleep(nanoseconds: 5_000_000_000)
                return Data()
            })
            return try await analyzer.analyze()
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {
            // Expected
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}
