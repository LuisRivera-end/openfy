import AppKit
import QuartzCore
import WebKit

/// Recorded walkthroughs (`-openfyTour`, fixtures only). The UI test posts one command per step;
/// this draws the corner label, writes `pasos.json` and does what a click cannot.
/// The test runner is sandboxed, so a command travels as the string object of a distributed notification.
@MainActor
final class TourOverlay: NSObject {
    static let notification = Notification.Name("app.openfy.tour")

    private struct Command: Decodable {
        let cmd: String
        var video: String?
        var step: Int?
        var action: String?
        var expect: String?
        var rows: String?
        var value: String?
    }

    private struct Step: Encodable {
        let step: Int
        let action: String
        let expect: String
        let rows: String
        let seconds: Double
        var failed = false
    }

    private struct Area: Encodable {
        let x, y, w, h: Double
    }

    private struct Report: Encodable {
        var video = ""
        var startedAtMs: Int64 = 0
        var endedAtMs: Int64?
        var screen = Area(x: 0, y: 0, w: 0, h: 0)
        var window = Area(x: 0, y: 0, w: 0, h: 0)
        var steps: [Step] = []
    }

    private let output: URL?
    private var report = Report()
    private var panel: NSPanel?
    private var label: NSTextField?
    private var timer: Timer?
    private var snapshots: Task<Void, Never>?

    init(output: URL?) {
        self.output = output
        super.init()
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(received(_:)), name: Self.notification, object: nil,
            suspensionBehavior: .deliverImmediately)
    }

    func close() {
        DistributedNotificationCenter.default().removeObserver(self)
        timer?.invalidate()
        timer = nil
        snapshots?.cancel()
        snapshots = nil
        panel?.contentView = nil
        panel?.close()
        panel = nil
    }

    @objc nonisolated private func received(_ notification: Notification) {
        guard let text = notification.object as? String else { return }
        Task { @MainActor [weak self] in self?.handle(text) }
    }

    private func handle(_ text: String) {
        guard let command = try? JSONDecoder().decode(Command.self, from: Data(text.utf8)) else { return }
        switch command.cmd {
        case "step": step(command)
        case "fail":
            if let index = report.steps.lastIndex(where: { $0.step == command.step }) {
                report.steps[index].failed = true
            }
        case "end":
            report.endedAtMs = MainThreadWatchdog.epochMs
            // Typed counters only, from a library of generated data.
            if let output, let root = try? LibraryDatabase.filesRoot() {
                try? FileManager.default.copyItem(at: root.appendingPathComponent("diagnostics/events.log"),
                                                  to: output.appendingPathComponent("events.log"))
            }
        case "scene": scene(command.value ?? "")
        case "layout":
            if let layout = command.value.flatMap(MixScene.Arrangement.init(rawValue:)) {
                MacServices.shared.services.mixSettings.setLayout(layout)
            }
        case "resize": resize(command.value ?? "")
        case "fullscreen": MacDiagnostics.mainWindow?.toggleFullScreen(nil)
        case "theme": theme(command.value ?? "")
        case "snapshot": snapshot(command.value ?? "scene")
        default: return
        }
        write()
    }

    /// "style mode color", as choosing them one after another in Settings. A dash leaves that part as it is.
    private func theme(_ value: String) {
        let store = MacServices.shared.services.themeStore
        let parts = value.split(separator: " ").map(String.init)
        guard parts.count == 3 else { return }
        if let style = ThemeStyle(rawValue: parts[0]) { store.select(style: style) }
        if let mode = ThemeMode(rawValue: parts[1]) { store.select(mode: mode) }
        if parts[2] != "-" { store.select(preset: parts[2], for: store.style) }
    }

    private func step(_ command: Command) {
        if report.startedAtMs == 0 { begin(command.video ?? "V00") }
        report.steps.append(Step(step: command.step ?? report.steps.count + 1, action: command.action ?? "",
                                 expect: command.expect ?? "", rows: command.rows ?? "",
                                 seconds: Double(MainThreadWatchdog.epochMs - report.startedAtMs) / 1_000))
        refresh()
    }

    private func begin(_ video: String) {
        report.video = video
        report.startedAtMs = MainThreadWatchdog.epochMs
        resize("1440x900")
        if let screen = NSScreen.main?.frame {
            report.screen = Area(x: 0, y: 0, w: screen.width, h: screen.height)
            if let frame = MacDiagnostics.mainWindow?.frame {
                // Top-left origin, as video tools expect.
                report.window = Area(x: frame.minX, y: screen.height - frame.maxY,
                                     w: frame.width, h: frame.height)
            }
        }
        makePanel()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func makePanel() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 240, height: 28),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.level = .screenSaver
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 28))
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.75).cgColor
        root.layer?.cornerRadius = 6
        let label = NSTextField(labelWithString: "")
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        label.textColor = .white
        label.frame = NSRect(x: 28, y: 5, width: 206, height: 18)
        root.addSubview(label)
        // Core Animation keeps turning while the main thread is blocked, so a freeze is visible.
        let hand = CALayer()
        hand.frame = CGRect(x: 8, y: 8, width: 12, height: 12)
        let mark = CALayer()
        mark.frame = CGRect(x: 5, y: 6, width: 2, height: 6)
        mark.backgroundColor = NSColor.white.cgColor
        hand.addSublayer(mark)
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = -2 * Double.pi
        turn.duration = 1
        turn.repeatCount = .infinity
        turn.isRemovedOnCompletion = false
        hand.add(turn, forKey: "turn")
        root.layer?.addSublayer(hand)
        panel.contentView = root
        panel.orderFrontRegardless()
        self.panel = panel
        self.label = label
    }

    private func refresh() {
        guard let panel, let label, let step = report.steps.last else { return }
        let elapsed = Int((MainThreadWatchdog.epochMs - report.startedAtMs) / 1_000)
        label.stringValue = String(format: "%@ · paso %02d · %02d:%02d", report.video, step.step,
                                   elapsed / 60, elapsed % 60)
        guard let screen = NSScreen.main?.frame else { return }
        let area = MacServices.shared.local.isBigPictureOpen ? screen : (MacDiagnostics.mainWindow?.frame ?? screen)
        panel.setFrameOrigin(NSPoint(x: area.maxX - panel.frame.width - 12, y: area.maxY - panel.frame.height - 12))
        panel.orderFrontRegardless()
    }

    private func resize(_ value: String) {
        let parts = value.split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2, let window = MacDiagnostics.mainWindow,
              let screen = window.screen ?? NSScreen.main else { return }
        let width = min(CGFloat(parts[0]), screen.frame.width)
        let height = min(CGFloat(parts[1]), screen.visibleFrame.height)
        window.setFrame(NSRect(x: screen.frame.midX - width / 2, y: screen.visibleFrame.maxY - height,
                               width: width, height: height), display: true, animate: false)
    }

    /// `scene` or `scene:3d`, through the same command that the phone's remote control sends.
    private func scene(_ value: String) {
        let parts = value.split(separator: ":").map(String.init)
        guard let id = parts.first else { return }
        StressDriver.setSpatialScenes(parts.count > 1 && parts[1] == "3d")
        _ = MacServices.shared.local.perform(.bigPictureScene(id))
    }

    /// Screen capture leaves WebGL canvases black on the runner; WebKit's own snapshot has them.
    private func snapshot(_ name: String) {
        guard let output,
              let web = NSApplication.shared.windows.filter(\.isVisible)
                .compactMap({ Self.webView(in: $0.contentView) }).first else { return }
        let folder = output.appendingPathComponent("snapshots", isDirectory: true)
        let safe = String(name.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "-" })
        snapshots = Task { @MainActor in
            guard let image = try? await web.takeSnapshot(configuration: nil),
                  let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? png.write(to: folder.appendingPathComponent("\(safe).png"), options: .atomic)
        }
    }

    private static func webView(in view: NSView?) -> WKWebView? {
        guard let view else { return nil }
        if let web = view as? WKWebView { return web }
        for child in view.subviews {
            if let web = webView(in: child) { return web }
        }
        return nil
    }

    private func write() {
        guard let output, let data = try? JSONEncoder().encode(report) else { return }
        try? data.write(to: output.appendingPathComponent("pasos.json"), options: .atomic)
    }
}
