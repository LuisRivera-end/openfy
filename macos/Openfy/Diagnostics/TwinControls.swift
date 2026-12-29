import AppKit
import SwiftUI
import WebKit

/// The system controls that a stress group creates, to repeat the same ones in a plain window and learn how much
/// memory AppKit and SwiftUI keep by themselves.
enum TwinKind: String, CaseIterable, Codable {
    case field, scroll, popUp, button, toggle, slider, progress, segmented, web

    @MainActor
    static func of(_ view: NSView) -> TwinKind? {
        if view is WKWebView { return .web }
        // A pop-up is a button too, so it goes first.
        if view is NSPopUpButton { return .popUp }
        if view is NSButton { return .button }
        if view is NSSwitch { return .toggle }
        if view is NSSlider { return .slider }
        if view is NSProgressIndicator { return .progress }
        if view is NSSegmentedControl { return .segmented }
        if view is NSScrollView { return .scroll }
        if let field = view as? NSTextField, field.isEditable { return .field }
        return nil
    }
}

/// Counts the controls that appear between one pause of the real trip and the next.
@MainActor
final class TwinCensus {
    private(set) var steps: [[TwinKind: Int]] = []
    // Kept while counting: a freed view would give its address, and its identity, to another one.
    private var seen: [ObjectIdentifier: NSView] = [:]

    /// Everything on screen before the trip belongs to nobody.
    func start() {
        look()
        steps = []
    }

    func look() {
        var found: [TwinKind: Int] = [:]
        func visit(_ view: NSView) {
            if let kind = TwinKind.of(view), seen.updateValue(view, forKey: ObjectIdentifier(view)) == nil {
                found[kind, default: 0] += 1
            }
            // What WebKit puts inside comes with the page.
            if view is WKWebView { return }
            for child in view.subviews { visit(child) }
        }
        for window in NSApplication.shared.windows { if let content = window.contentView { visit(content) } }
        if !found.isEmpty { steps.append(found) }
    }

    func finish() -> [[TwinKind: Int]] {
        seen = [:]
        return steps
    }
}

@MainActor
final class TwinModel: ObservableObject {
    @Published private(set) var page = 0
    private(set) var counts: [TwinKind: Int] = [:]
    private(set) var programs: String?

    /// `programs` are the shaders that the web page of this step compiles, if any.
    func show(_ counts: [TwinKind: Int], programs: String? = nil) {
        self.counts = counts
        self.programs = programs
        page += 1
    }
}

struct TwinRoot: View {
    @ObservedObject var model: TwinModel

    var body: some View {
        TwinPage(counts: model.counts, programs: model.programs)
            .id(model.page)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Stock controls with nothing of Openfy: no theme, no fonts and no data.
private struct TwinPage: View {
    let counts: [TwinKind: Int]
    let programs: String?

    var body: some View {
        ZStack {
            ForEach(TwinKind.allCases, id: \.self) { kind in
                ForEach(0..<(counts[kind] ?? 0), id: \.self) { _ in
                    control(kind).frame(width: 160, height: kind == .scroll ? 120 : 24)
                }
            }
        }
    }

    @ViewBuilder
    private func control(_ kind: TwinKind) -> some View {
        switch kind {
        case .field: TextField("", text: .constant("")).textFieldStyle(.plain)
        case .scroll: ScrollView { Color.clear.frame(height: 900) }
        case .popUp: Menu { Button { } label: { Text(verbatim: "A") } } label: { Text(verbatim: "A") }
        case .button: Button { } label: { Text(verbatim: "A") }.buttonStyle(.bordered)
        case .toggle: Toggle(isOn: .constant(true)) { EmptyView() }.toggleStyle(.switch)
        case .slider: Slider(value: .constant(0.5))
        case .progress: ProgressView()
        case .web: TwinWebPage(programs: programs)
        case .segmented:
            Picker(selection: .constant(0)) {
                Text(verbatim: "A").tag(0)
                Text(verbatim: "B").tag(1)
            } label: { EmptyView() }.pickerStyle(.segmented)
        }
    }
}

/// A blank page of WebKit with its own session, as Scenes and Recap open theirs.
private struct TwinWebPage: NSViewRepresentable {
    let programs: String?

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: configuration)
        let blank = "<!doctype html><title>Control</title><p>Control</p>"
        web.loadHTMLString(programs.map(TwinShaders.page) ?? blank, baseURL: nil)
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {}

    static func dismantleNSView(_ web: WKWebView, coordinator: ()) { web.stopLoading() }
}
