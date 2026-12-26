import Foundation
#if os(macOS)
import AppKit
import SystemConfiguration
#else
import UIKit
#endif

enum PlatformActions {
    @MainActor static func open(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }

    @MainActor static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }

    @MainActor static func share(_ items: [Any], from view: PlatformView? = nil) {
        guard !items.isEmpty else { return }
        #if os(macOS)
        guard let anchor = view ?? NSApp.keyWindow?.contentView ?? NSApp.mainWindow?.contentView else { return }
        let point = anchor.convert(anchor.window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
        let rect = NSRect(origin: anchor.bounds.contains(point) ? point : NSPoint(x: anchor.bounds.midX, y: anchor.bounds.midY),
                          size: .zero)
        NSSharingServicePicker(items: items).show(relativeTo: rect, of: anchor, preferredEdge: .minY)
        #else
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?.keyWindow
        guard var controller = (view?.window ?? window)?.rootViewController else { return }
        while let next = controller.presentedViewController { controller = next }
        let picker = UIActivityViewController(activityItems: items, applicationActivities: nil)
        let source: UIView? = view ?? controller.view
        picker.popoverPresentationController?.sourceView = source
        if let source { picker.popoverPresentationController?.sourceRect = source.bounds }
        controller.present(picker, animated: true)
        #endif
    }

    static var deviceName: String {
        #if os(macOS)
        return (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? ProcessInfo.processInfo.hostName
        #else
        return ProcessInfo.processInfo.hostName
        #endif
    }

    @MainActor static var isActive: Bool {
        #if os(macOS)
        return NSApp.isActive
        #else
        return UIApplication.shared.applicationState == .active
        #endif
    }
}
