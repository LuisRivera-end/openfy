import QuartzCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
enum DisplayLink {
    static func make(from view: PlatformView? = nil, target: Any, selector: Selector) -> CADisplayLink? {
        #if os(macOS)
        return (view ?? NSApp.keyWindow?.contentView ?? NSApp.mainWindow?.contentView)?
            .displayLink(target: target, selector: selector)
        #else
        return CADisplayLink(target: target, selector: selector)
        #endif
    }
}
