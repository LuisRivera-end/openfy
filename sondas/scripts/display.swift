import CoreGraphics
import Metal

let id = CGMainDisplayID()
let current = CGDisplayCopyDisplayMode(id)!
print("SONDA DISPLAY current=\(current.width)x\(current.height) metal=\(MTLCreateSystemDefaultDevice()?.name ?? "none")")
let modes = CGDisplayCopyAllDisplayModes(id, nil) as! [CGDisplayMode]
print("SONDA DISPLAY modes=" + modes.map { "\($0.width)x\($0.height)" }.joined(separator: " "))
if current.width < 1600 || current.height < 1000 {
    if let mode = modes.filter({ $0.width >= 1600 && $0.height >= 1000 }).min(by: { $0.width * $0.height < $1.width * $1.height }) {
        var config: CGDisplayConfigRef?
        CGBeginDisplayConfiguration(&config)
        CGConfigureDisplayWithDisplayMode(config, id, mode, nil)
        let result = CGCompleteDisplayConfiguration(config, .forSession)
        print("SONDA DISPLAY changed to \(mode.width)x\(mode.height) result=\(result.rawValue)")
    }
}
