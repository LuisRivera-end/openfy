import SwiftUI
import WebKit

#if os(macOS)
import AppKit
typealias PlatformView = NSView

@MainActor
protocol PlatformViewRepresentable: NSViewRepresentable {
    func makePlatformView(context: Context) -> NSViewType
    func updatePlatformView(_ view: NSViewType, context: Context)
    static func dismantlePlatformView(_ view: NSViewType, coordinator: Coordinator)
}

extension PlatformViewRepresentable {
    func makeNSView(context: Context) -> NSViewType { makePlatformView(context: context) }
    func updateNSView(_ view: NSViewType, context: Context) { updatePlatformView(view, context: context) }
    static func dismantleNSView(_ view: NSViewType, coordinator: Coordinator) {
        dismantlePlatformView(view, coordinator: coordinator)
    }
}
#else
import UIKit
typealias PlatformView = UIView

@MainActor
protocol PlatformViewRepresentable: UIViewRepresentable {
    func makePlatformView(context: Context) -> UIViewType
    func updatePlatformView(_ view: UIViewType, context: Context)
    static func dismantlePlatformView(_ view: UIViewType, coordinator: Coordinator)
}

extension PlatformViewRepresentable {
    func makeUIView(context: Context) -> UIViewType { makePlatformView(context: context) }
    func updateUIView(_ view: UIViewType, context: Context) { updatePlatformView(view, context: context) }
    static func dismantleUIView(_ view: UIViewType, coordinator: Coordinator) {
        dismantlePlatformView(view, coordinator: coordinator)
    }
}
#endif

@MainActor
final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    private weak var target: (any WKScriptMessageHandler)?
    init(_ target: any WKScriptMessageHandler) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
