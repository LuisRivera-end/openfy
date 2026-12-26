// Records one application window with ScreenCaptureKit into an H.264 MP4.
// usage: recorder <output.mp4> <seconds> <bundle id>
import AppKit
import ScreenCaptureKit
import AVFoundation

final class Sink: NSObject, SCStreamOutput {
    let writer: AVAssetWriter
    let input: AVAssetWriterInput
    var started = false
    var frames = 0

    init(url: URL, width: Int, height: Int) throws {
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        input.expectsMediaDataInRealTime = true
        writer.add(input)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid,
              let list = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = list.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
        if !started {
            started = true
            writer.startWriting()
            writer.startSession(atSourceTime: sample.presentationTimeStamp)
        }
        if input.isReadyForMoreMediaData, input.append(sample) { frames += 1 }
    }
}

@main
struct Recorder {
    static func main() async throws {
        _ = NSApplication.shared
        let args = CommandLine.arguments
        let url = URL(fileURLWithPath: args[1])
        let seconds = Double(args[2])!
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let window = content.windows.filter({ $0.owningApplication?.bundleIdentifier == args[3] })
            .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else {
            print("SONDA SCK no window"); exit(1)
        }
        let width = Int(window.frame.width) / 2 * 2, height = Int(window.frame.height) / 2 * 2
        let configuration = SCStreamConfiguration()
        configuration.width = width
        configuration.height = height
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        configuration.queueDepth = 8
        let sink = try Sink(url: url, width: width, height: height)
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: window), configuration: configuration, delegate: nil)
        try stream.addStreamOutput(sink, type: .screen, sampleHandlerQueue: DispatchQueue(label: "record"))
        try await stream.startCapture()
        try await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
        try await stream.stopCapture()
        sink.input.markAsFinished()
        await sink.writer.finishWriting()
        print("SONDA SCK window=\(window.frame) size=\(width)x\(height) frames=\(sink.frames) status=\(sink.writer.status.rawValue)")
    }
}
