// The runner display starts at 1024×768; the walkthroughs need room for a 1440×900 window.
import CoreGraphics

let id = CGMainDisplayID()
if let current = CGDisplayCopyDisplayMode(id), current.width < 1600 || current.height < 1000,
   let modes = CGDisplayCopyAllDisplayModes(id, nil) as? [CGDisplayMode],
   let mode = modes.filter({ $0.width >= 1600 && $0.height >= 1000 })
     .min(by: { $0.width * $0.height < $1.width * $1.height }) {
    var config: CGDisplayConfigRef?
    CGBeginDisplayConfiguration(&config)
    CGConfigureDisplayWithDisplayMode(config, id, mode, nil)
    let result = CGCompleteDisplayConfiguration(config, .forSession)
    print("display \(mode.width)x\(mode.height) result=\(result.rawValue)")
}
