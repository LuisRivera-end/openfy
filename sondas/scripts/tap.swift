// Does MTAudioProcessingTap deliver samples on a Mac? Synthetic audio only.
import AVFoundation
import CoreAudio
import MediaToolbox

setbuf(stdout, nil)

final class Meter {
    var prepared = ""
    var calls = 0
    var frames = 0
    var energy = 0.0
    var samples = 0
    var first: Date?
    let gain: Float
    init(gain: Float = 1) { self.gain = gain }
    var rms: Double { samples > 0 ? (energy / Double(samples)).squareRoot() : 0 }

    func makeTap() -> MTAudioProcessingTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: 0, clientInfo: Unmanaged.passUnretained(self).toOpaque(),
            init: { _, info, storage in storage.pointee = info },
            finalize: nil,
            prepare: { tap, _, format in
                let meter = Unmanaged<Meter>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                let f = format.pointee
                meter.prepared = "rate=\(f.mSampleRate) ch=\(f.mChannelsPerFrame) bits=\(f.mBitsPerChannel) flags=\(f.mFormatFlags)"
            },
            unprepare: nil,
            process: { tap, requested, _, buffers, count, flags in
                count.pointee = 0
                guard MTAudioProcessingTapGetSourceAudio(tap, requested, buffers, flags, nil, count) == noErr else { return }
                let meter = Unmanaged<Meter>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                meter.calls += 1
                meter.frames += count.pointee
                if meter.first == nil { meter.first = Date() }
                for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
                    guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                    for i in 0..<Int(buffer.mDataByteSize) / 4 {
                        meter.energy += Double(data[i] * data[i])
                        meter.samples += 1
                        data[i] *= meter.gain
                    }
                }
            })
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(nil, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
        if status != noErr { print("SONDA TAP create failed \(status)") }
        return tap
    }
}

func device() -> String {
    var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                             mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var id = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
    if status != noErr || id == kAudioObjectUnknown { return "none (status \(status))" }
    var name: Unmanaged<CFString>?
    var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    address.mSelector = kAudioObjectPropertyName
    AudioObjectGetPropertyData(id, &address, 0, nil, &nameSize, &name)
    return "\(name?.takeRetainedValue() as String? ?? "?") id=\(id)"
}

let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("tap-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let m4a = folder.appendingPathComponent("tone.m4a")

func writeTone() throws {
    let file = try AVAudioFile(forWriting: m4a, settings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2])
    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 44100 * 6)!
    buffer.frameLength = buffer.frameCapacity
    for c in 0..<2 {
        for i in 0..<Int(buffer.frameLength) { buffer.floatChannelData![c][i] = 0.5 * sin(Float(i) * 2 * .pi * 440 / 44100) }
    }
    try file.write(from: buffer)
}

/// The same tone as fragmented MP4, the shape of the streamed audio.
final class Segments: NSObject, AVAssetWriterDelegate {
    var data = Data()
    func assetWriter(_ writer: AVAssetWriter, didOutputSegmentData segment: Data, segmentType: AVAssetSegmentType) { data.append(segment) }
}

func fragmented() async throws -> Data {
    let asset = AVURLAsset(url: m4a)
    let track = try await asset.loadTracks(withMediaType: .audio)[0]
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
    reader.add(output)
    let sink = Segments()
    let writer = AVAssetWriter(contentType: .mpeg4Movie)
    writer.outputFileTypeProfile = .mpeg4AppleHLS
    writer.preferredOutputSegmentInterval = CMTime(value: 1, timescale: 1)
    writer.initialSegmentStartTime = .zero
    writer.delegate = sink
    let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128000])
    writer.add(input)
    reader.startReading()
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    while let sample = output.copyNextSampleBuffer() {
        while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
        input.append(sample)
    }
    input.markAsFinished()
    await writer.finishWriting()
    return sink.data
}

final class Loader: NSObject, AVAssetResourceLoaderDelegate {
    let data: Data
    var requests = 0
    init(_ data: Data) { self.data = data }
    func resourceLoader(_ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        requests += 1
        if let info = request.contentInformationRequest {
            info.contentType = AVFileType.m4a.rawValue
            info.contentLength = Int64(data.count)
            info.isByteRangeAccessSupported = true
        }
        if let wanted = request.dataRequest {
            let from = Int(wanted.currentOffset)
            let to = wanted.requestsAllDataToEndOfResource ? data.count : min(data.count, Int(wanted.requestedOffset) + wanted.requestedLength)
            if from < to { wanted.respond(with: data.subdata(in: from..<to)) }
        }
        request.finishLoading()
        return true
    }
}

var keep: [Any] = []
func makeItem(_ source: Data?, meter: Meter) async -> AVPlayerItem {
    keep.append(meter) // the tap holds an unretained pointer until the item is gone
    let asset: AVURLAsset
    if let source {
        asset = AVURLAsset(url: URL(string: "sonda-yt://track/\(UUID().uuidString)")!)
        let loader = Loader(source)
        asset.resourceLoader.setDelegate(loader, queue: DispatchQueue(label: "loader"))
        keep.append(loader)
    } else {
        asset = AVURLAsset(url: m4a)
    }
    let item = AVPlayerItem(asset: asset)
    do {
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        print("SONDA TAP tracks=\(tracks.count)")
        if let track = tracks.first {
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.audioTapProcessor = meter.makeTap()
            let mix = AVMutableAudioMix()
            mix.inputParameters = [parameters]
            item.audioMix = mix
        }
    } catch { print("SONDA TAP loadTracks error \(error)") }
    return item
}

func report(_ name: String, _ meter: Meter, _ player: AVPlayer?, started: Date) {
    let latency = meter.first.map { "\(Int($0.timeIntervalSince(started) * 1000)) ms" } ?? "never"
    let time = player?.currentTime().seconds ?? -1
    let status = player?.currentItem?.status.rawValue ?? -1
    let error = player?.currentItem?.error.map { $0.localizedDescription } ?? "none"
    print("SONDA TAP \(name) calls=\(meter.calls) frames=\(meter.frames) rms=\(Float(meter.rms)) first=\(latency) time=\(time) status=\(status) error=\(error) format=[\(meter.prepared)]")
}

@MainActor
func play(_ name: String, _ source: Data?, volume: Float = 1) async {
    let meter = Meter()
    let player = AVPlayer()
    let item = await makeItem(source, meter: meter)
    player.volume = volume
    player.replaceCurrentItem(with: item)
    let started = Date()
    player.play()
    try? await Task.sleep(nanoseconds: 4_000_000_000)
    report(name, meter, player, started: started)
    player.replaceCurrentItem(with: nil)
}

print("SONDA TAP device=\(device())")
try writeTone()
let plain = try Data(contentsOf: m4a)
let frag = try await fragmented()
print("SONDA TAP m4a=\(plain.count) bytes fmp4=\(frag.count) bytes")
await play("avplayer-file", nil)
await play("avplayer-resourceloader-m4a", plain)
await play("avplayer-resourceloader-fmp4", frag)
await play("avplayer-volume0", nil, volume: 0)

// Two decks at once, as in a crossfade.
let a = Meter(), b = Meter()
let first = AVPlayer(playerItem: await makeItem(plain, meter: a))
let second = AVPlayer(playerItem: await makeItem(frag, meter: b))
let started = Date()
first.play(); second.play()
try await Task.sleep(nanoseconds: 4_000_000_000)
report("two-decks-a", a, first, started: started)
report("two-decks-b", b, second, started: started)

// Offline path: AVAssetReader with the same tap, halving the signal.
let offline = Meter(gain: 0.5)
let asset = AVURLAsset(url: m4a)
let track = try await asset.loadTracks(withMediaType: .audio)[0]
let reader = try AVAssetReader(asset: asset)
let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
    AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32])
let parameters = AVMutableAudioMixInputParameters(track: track)
parameters.audioTapProcessor = offline.makeTap()
let mix = AVMutableAudioMix()
mix.inputParameters = [parameters]
output.audioMix = mix
reader.add(output)
let readStart = Date()
reader.startReading()
var energy = 0.0, total = 0
while let sample = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(sample) {
    var length = 0
    var pointer: UnsafeMutablePointer<CChar>?
    CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer)
    pointer!.withMemoryRebound(to: Float.self, capacity: length / 4) { values in
        for i in 0..<length / 4 { energy += Double(values[i] * values[i]); total += 1 }
    }
}
report("assetreader-tap-half", offline, nil, started: readStart)
print("SONDA TAP assetreader output rms=\((energy / Double(max(total, 1))).squareRoot()) (input 0.354, half expected)")
exit(0)
