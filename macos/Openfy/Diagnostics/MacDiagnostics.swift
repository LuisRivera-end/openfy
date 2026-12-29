import AppKit

/// Appends JSON lines off the main thread. Entries carry only durations, sizes and screen names.
final class DiagnosticsSink: @unchecked Sendable {
    let directory: URL
    /// Outside a measurement run the file restarts past this size.
    private let limit: Int?
    private let queue = DispatchQueue(label: "app.openfy.diagnostics", qos: .utility)

    init(directory: URL, limit: Int?) {
        self.directory = directory
        self.limit = limit
    }

    func append<T: Encodable & Sendable>(_ value: T, to name: String) {
        queue.async { [directory, limit] in
            guard var data = try? JSONEncoder().encode(value) else { return }
            data.append(0x0A)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(name)
            if let limit, let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > limit {
                try? FileManager.default.removeItem(at: url)
            }
            guard let handle = try? FileHandle(forWritingTo: url) else {
                try? data.write(to: url)
                return
            }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        }
    }

    func flush() { queue.sync {} }
}

/// Owner of the watchdog and the memory sampler, and of the measurement helpers that only
/// exist with isolated fixtures. `CrashDiagnostics` starts it.
@MainActor
final class MacDiagnostics {
    static let shared = MacDiagnostics()

    private(set) var output: URL?
    private var sink: DiagnosticsSink?
    private var watchdog: MainThreadWatchdog?
    private var memoryTimer: DispatchSourceTimer?
    private var observers: [NSObjectProtocol] = []
    private var tour: TourOverlay?
    private var stress: StressDriver?
    private var started = false

    nonisolated static func start() {
        // The app is still being built; everything here begins with the first turn of the run loop.
        DispatchQueue.main.async {
            MainActor.assumeIsolated { shared.begin() }
        }
    }

    private func begin() {
        // Unit tests host the app; they drive these types directly.
        guard !started, NSClassFromString("XCTestCase") == nil else { return }
        started = true
        output = ProcessInfo.processInfo.environment["OPENFY_DIAGNOSTICS_OUT"]
            .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
        if let output {
            try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            sink = DiagnosticsSink(directory: output, limit: nil)
        } else if !ScreenshotFixtures.active, let root = try? LibraryDatabase.filesRoot() {
            sink = DiagnosticsSink(directory: root.appendingPathComponent("diagnostics", isDirectory: true),
                                   limit: 65_536)
        }
        startWatchdog()
        if output != nil { startMemorySampling() }
        if output != nil, let sink {
            observers.append(FullScreenCheck.observe { sink.append($0, to: "fullscreen.jsonl") })
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        })
        guard ScreenshotFixtures.active else { return }
        if ProcessInfo.processInfo.arguments.contains("-openfyTour") {
            tour = TourOverlay(output: output)
        }
        if let group = ScreenshotFixtures.argument("-openfyStress") {
            let driver = StressDriver(group: group, output: output)
            stress = driver
            driver.start()
        }
    }

    /// `leaks` suspends the process: without this pause the next answer would count as a block.
    func pauseWatchdog() { watchdog?.stop() }
    func resumeWatchdog() { watchdog?.start() }

    private func startWatchdog() {
        guard let sink else { return }
        let watchdog = MainThreadWatchdog(interval: output == nil ? MainThreadWatchdog.everyday : MainThreadWatchdog.measuring,
                                          readsStacks: output != nil,
                                          screen: { MacDiagnostics.screenName() },
                                          sink: { sink.append($0, to: "hangs.jsonl") })
        self.watchdog = watchdog
        // A measurement run is launched from a shell and may never become the active app.
        if output != nil || NSApplication.shared.isActive { watchdog.start() }
        guard output == nil else { return }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak watchdog] _ in watchdog?.start() })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak watchdog] _ in watchdog?.stop() })
    }

    private func startMemorySampling() {
        guard let sink else { return }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "app.openfy.memory", qos: .utility))
        timer.schedule(deadline: .now(), repeating: .seconds(5), leeway: .milliseconds(500))
        // Listing every process costs processor time that the check at rest would charge to the app.
        timer.setEventHandler { sink.append(MemorySampler.sample(), to: "memory.jsonl") }
        memoryTimer = timer
        timer.resume()
    }

    private func close() {
        watchdog?.stop()
        watchdog = nil
        memoryTimer?.cancel()
        memoryTimer = nil
        stress?.stop()
        stress = nil
        tour?.close()
        tour = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        sink?.flush()
    }

    /// Names the kind of screen only: never a title, an id or a query.
    static func screenName() -> String {
        step.map { "\(screenKind())/\($0)" } ?? screenKind()
    }

    /// Set only by the stress driver, to tell which action a block belongs to.
    static var step: String?

    private static func screenKind() -> String {
        let mac = MacServices.shared
        if mac.local.isBigPictureOpen { return "bigPicture" }
        let title = NSApplication.shared.keyWindow?.title
        if title == "Openfy Recap" { return "recap" }
        if title == String(localized: "Ajustes") { return "settings" }
        if mac.navigation.expanded { return "expanded" }
        if let route = mac.navigation.currentRoute {
            switch route {
            case .detail: return "detail"
            case .artistAllSongs: return "artistSongs"
            case .artistDiscography: return "discography"
            case .playlist: return "playlist"
            case .localAlbum: return "localAlbum"
            case .localArtist: return "localArtist"
            case .mostPlayed: return "mostPlayed"
            case .history: return "history"
            }
        }
        switch mac.navigation.section {
        case .home: return "home"
        case .search: return "search"
        case .library: return "library"
        case .downloads: return "downloads"
        case .favorites: return "favorites"
        case .mostPlayed: return "mostPlayed"
        case .playlist: return "playlist"
        }
    }

    static var mainWindow: NSWindow? {
        NSApplication.shared.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }
    }
}
