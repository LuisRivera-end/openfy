import AVFoundation
import AppKit

let url = URL(fileURLWithPath: CommandLine.arguments[1])
let asset = AVURLAsset(url: url)
guard let track = try await asset.loadTracks(withMediaType: .video).first else { print("SONDA VIDEO no track \(url.lastPathComponent)"); exit(1) }
let (size, formats) = try await track.load(.naturalSize, .formatDescriptions)
let duration = try await asset.load(.duration).seconds
let code = formats.first.map { CMFormatDescriptionGetMediaSubType($0) } ?? 0
let codec = String(bytes: [24, 16, 8, 0].map { UInt8((code >> $0) & 255) }, encoding: .ascii) ?? "?"
let reader = try AVAssetReader(asset: asset)
let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
reader.add(output)
reader.startReading()
var frames = 0
var perSecond: [Int: Int] = [:]
while let sample = output.copyNextSampleBuffer() {
    let n = CMSampleBufferGetNumSamples(sample)
    if n == 0 { continue }
    frames += n
    perSecond[Int(sample.presentationTimeStamp.seconds), default: 0] += n
}
let generator = AVAssetImageGenerator(asset: asset)
let image = try await generator.image(at: CMTime(seconds: duration / 2, preferredTimescale: 600)).image
let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
try png.write(to: url.deletingPathExtension().appendingPathExtension("png"))
print(String(format: "SONDA VIDEO %@ codec=%@ size=%.0fx%.0f duration=%.2f frames=%d fps=%.1f perSecond=%@", url.lastPathComponent, codec, size.width, size.height, duration, frames, Double(frames) / max(duration, 0.01), perSecond.keys.sorted().map { "\(perSecond[$0]!)" }.joined(separator: ",")))
