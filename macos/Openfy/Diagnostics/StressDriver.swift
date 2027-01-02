import AppKit
import QuartzCore
import SwiftUI

/// Repetitions on the real app (`-openfyStress <group>`, fixtures only). It drives the same navigation,
/// window and playback entry points as the interface. `leaks.sh` inspects the process at each checkpoint:
/// the driver writes `checkpoint-<name>` and waits for `ack-<name>`.
@MainActor
final class StressDriver {
    private struct WeakWindow {
        weak var window: NSWindow?
        let kind: String
    }

    private struct Checkpoint: Codable {
        let name: String
        let memory: MemorySample
    }

    private struct Done: Codable {
        let group: String
        let iterations: Int
        let audioErrors: Int
        let aliveWindows: [String: Int]
        let notes: [String]
    }

    private let group: String
    private let output: URL?
    private let iterations: Int
    private let warmup: Int
    private let minutes: Int
    private let provoke: String?
    private var task: Task<Void, Never>?
    private var closedWindows: [WeakWindow] = []
    private var notes: [String] = []
    private var audioErrors = 0
    private var syncs = 0
    private var failedBefore = false
    private var census: TwinCensus?
    private var twinSteps: [[TwinKind: Int]] = []
    private var twinWindow: NSWindow?
    private let twinModel = TwinModel()
    private var twinPrograms: [String] = []
    private static let twinPrefix = "gemelo-"

    private var mac: MacServices { .shared }
    private var services: AppServices { .shared }

    init(group: String, output: URL?) {
        self.group = group
        self.output = output
        func number(_ key: String, _ fallback: Int) -> Int {
            ScreenshotFixtures.argument(key).flatMap(Int.init) ?? fallback
        }
        iterations = max(1, number("-openfyIterations", 50))
        warmup = max(0, number("-openfyWarmup", 5))
        minutes = max(1, number("-openfyMinutes", 10))
        provoke = ScreenshotFixtures.argument("-openfyProvoke")
    }

    func start() {
        task = Task { [weak self] in
            do { try await self?.run() } catch {}
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    // MARK: - Run

    private func run() async throws {
        try await waitForMainWindow()
        mark("ready")
        switch group {
        case "acelerada": try await accelerated()
        case "larga": try await longSession()
        case "reposo": try await idle()
        default:
            // The first inspection of leaks and heap adds memory of its own to the process: it happens before the
            // reference is taken.
            for index in 0..<(warmup / 2) { try await iterate(index) }
            try await checkpoint("previo")
            for index in (warmup / 2)..<warmup { try await iterate(index) }
            try await checkpoint("warm")
            try await provokeFailure()
            for index in 0..<(iterations / 2) { try await iterate(index) }
            try await checkpoint("mid")
            if provoke == "cierre" { fatalError("Openfy provoked crash") }
            for index in (iterations / 2)..<iterations { try await iterate(index) }
            try await checkpoint("end")
            // One more stretch tells a buffer that grew once from memory that keeps growing.
            if !["bloqueos", "corto", "control"].contains(group) {
                for index in 0..<(iterations / 2) { try await iterate(index) }
                try await checkpoint("extra")
            }
        }
        try await finish()
    }

    private func iterate(_ index: Int) async throws {
        if group.hasPrefix(Self.twinPrefix) {
            if twinWindow == nil { try await recordTwin(of: String(group.dropFirst(Self.twinPrefix.count))) }
            try await twin(index)
            try Task.checkCancellation()
        } else {
            try await perform(group, index)
        }
    }

    private func perform(_ group: String, _ index: Int) async throws {
        switch group {
        case "paginas": try await pages()
        case "expandido": try await expandedPlayer()
        case "paneles": try await sidePanels()
        case "mini": try await miniPlayer()
        case "barra": try await menuBarPlayer()
        case "bigpicture": try await bigPicture(index)
        case "recap": try await recap()
        case "mezcla": try await mix()
        case "amigos": try await friends()
        case "enlace": try await link()
        case "biblioteca": try await importAndDelete(index)
        case "bloqueos":
            try await blocks(index)
            try await control()
        case "control":
            try await systemFullScreen()
            try await control()
        case "corto":
            try await pages()
            try await expandedPlayer()
            try await sidePanels()
            try await miniPlayer()
            try await menuBarPlayer()
            try await bigPicture(index)
        default:
            notes.append("unknown group")
        }
        countAudioErrors()
        try Task.checkCancellation()
    }

    private func finish() async throws {
        // Windows are released a moment after closing.
        try await pause(3_000)
        var alive: [String: Int] = [:]
        for entry in closedWindows where entry.window != nil {
            alive[entry.kind, default: 0] += 1
        }
        write(Done(group: group, iterations: iterations, audioErrors: audioErrors, aliveWindows: alive,
                   notes: notes), to: "done.json")
        // Quitting waits for a main actor task. From inside another one that task could never run.
        RunLoop.main.perform { MainActor.assumeIsolated { NSApplication.shared.terminate(nil) } }
    }

    // MARK: - Groups

    private func pages() async throws {
        let navigation = mac.navigation
        for item: SidebarItem in [.home, .search, .library, .downloads, .favorites, .mostPlayed,
                                  .playlist("screenshot-gym")] {
            navigation.select(item)
            try await pause(150)
        }
        navigation.select(.library)
        navigation.openHistory()
        try await pause(150)
        navigation.back()
        if let song = services.library.songs.first {
            navigation.open(.localAlbum(artist: song.artist, title: song.album ?? ""))
            try await pause(200)
            navigation.open(.localArtist(song.artist))
            try await pause(200)
            navigation.popToRoot()
        }
        navigation.select(.home)
        // A block is filed under the screen seen before it: without this, opening Settings counts as the artist page.
        try await pause(200)
        let baseline = windowSet()
        for page in SettingsPage.allCases {
            mac.windows?.openSettings(page)
            try await pause(200)
        }
        try await closeWindows(since: baseline, kind: "settings")
    }

    private func expandedPlayer() async throws {
        let navigation = mac.navigation
        navigation.expanded = true
        try await pause(400)
        for panel in [PlayerPanel.queue, .lyrics] {
            navigation.togglePanel(panel)
            try await pause(300)
            navigation.closePanel()
        }
        navigation.expanded = false
        try await pause(400)
    }

    private func sidePanels() async throws {
        for panel in [PlayerPanel.queue, .lyrics] {
            mac.navigation.togglePanel(panel)
            try await pause(300)
            mac.navigation.closePanel()
            try await pause(200)
        }
    }

    private func miniPlayer() async throws {
        let baseline = windowSet()
        mac.windows?.toggleMiniPlayer()
        try await pause(300)
        let mini = opened(since: baseline)
        mac.windows?.toggleMiniPlayer()
        remember(mini, kind: "miniPlayer")
        try await pause(200)
    }

    private func menuBarPlayer() async throws {
        if let button = statusButton() {
            button.performClick(nil)
            try await pause(400)
            button.performClick(nil)
            try await pause(200)
        } else if !notes.contains("menu bar item not found") {
            notes.append("menu bar item not found")
        }
    }

    private func bigPicture(_ index: Int) async throws {
        services.preferencesDefaults.set(BigPictureStyle.classic.rawValue, forKey: "openfy.bigPictureStyle")
        var baseline = windowSet()
        mac.windows?.openBigPicture()
        try await pause(800)
        try await closeBigPicture(since: baseline)
        // Three of the nine scenes each time, alternating 2D and 3D.
        baseline = windowSet()
        for offset in 0..<3 {
            let scene = index * 3 + offset
            Self.setSpatialScenes((scene / SceneSelection.backgrounds.count) % 2 == 1)
            _ = mac.local.perform(.bigPictureScene(SceneSelection.backgrounds[scene % SceneSelection.backgrounds.count]))
            try await pause(900)
        }
        if SceneStudio.probe != nil, let programs = await TwinShaders.collect(in: opened(since: baseline)) {
            twinPrograms.append(programs)
        }
        try await closeBigPicture(since: baseline)
    }

    private func closeBigPicture(since baseline: Set<ObjectIdentifier>) async throws {
        let windows = opened(since: baseline)
        mac.windows?.closeBigPicture()
        remember(windows, kind: "bigPicture")
        // Leaving full screen is animated.
        try await pause(2_500)
        countTransitions("bigPicture")
    }

    /// AppKit windows that animate full screen. They must go with their transition.
    private func countTransitions(_ step: String) {
        let left = NSApplication.shared.windows.filter { NSStringFromClass(type(of: $0)).contains("FullScreenTransition") }
        FileHandle.standardError.write(Data("transiciones \(step): \(left.count)\n".utf8))
    }

    static func setSpatialScenes(_ spatial: Bool) {
        let defaults = AppServices.shared.preferencesDefaults
        let key = "openfy.sceneStudio.v1"
        var values: [String: String] = [:]
        if let data = defaults.string(forKey: key)?.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            values = decoded
        }
        values["openfy-scenes-3d"] = spatial ? "on" : "off"
        guard let data = try? JSONEncoder().encode(values) else { return }
        defaults.set(String(decoding: data, as: UTF8.self), forKey: key)
    }

    private func recap() async throws {
        let calendar = Recap.calendar
        let now = Date()
        let year = calendar.component(.year, from: now) - (calendar.component(.month, from: now) == 12 ? 0 : 1)
        let baseline = windowSet()
        mac.windows?.openRecap(String(year))
        try await pause(2_000)
        try await closeWindows(since: baseline, kind: "recap")
    }

    /// Needs `scripts/social-local.mjs` running. The first round creates the account.
    private func friends() async throws {
        let social = mac.social
        let rehearsal = SocialRehearsal(model: social)
        do {
            if !social.signed {
                try await rehearsal.signUp(handle: "ensayo_\(Int.random(in: 1000...999_999))", name: "Aurora Ríos")
                try await rehearsal.addBanner()
                social.close()
            }
            social.open()
            try await rehearsal.route("friends")
            for target in ["followers", "friends", "search"] {
                social.command(target)
                try await rehearsal.route(target)
            }
            social.command("mine")
            try await rehearsal.wait("Falta el banner") { social.view?.route == "mine" && social.banner != nil }
            try await pause(700)
            for (target, text) in [("edit", "Guardar perfil"), ("privacy", "Guardar privacidad")] {
                social.command(target)
                if target == "edit" { try await rehearsal.node(target, "submit") } else { try await rehearsal.page("button('\(text)')") }
                social.command("back")
                try await rehearsal.route("mine")
            }
            social.command("share")
            try await rehearsal.wait("No se abrió la hoja") { social.panelForm?.height != nil }
            try await pause(300)
            social.command("back")
            try await rehearsal.route("mine")
            social.command("friends")
            try await rehearsal.route("friends")
            try await pause(300)
        } catch let error as SocialRehearsal.Failure { notes.append(error.description) }
        social.close()
        try await pause(300)
    }

    private func mix() async throws {
        let playback = services.playback
        services.mixSettings.setTransitionMode(.crossfade)
        // Each round moves two songs ahead: without repeating, the queue ends and there is nothing left to mix.
        playback.setRepeatMode(.all)
        playback.play()
        try await pause(800)
        playback.next()
        try await pause(800)
        // A complete transition.
        playback.seek(to: max(0, Double(ScreenshotFixtures.trackSeconds) - 7))
        try await pause(8_000)
        expectPlaying()
        // A cancelled one.
        playback.seek(to: max(0, Double(ScreenshotFixtures.trackSeconds) - 5))
        try await pause(1_500)
        playback.previous()
        try await pause(500)
        playback.pause()
    }

    private func link() async throws {
        mac.link.start()
        try await pause(1_500)
        mac.link.stop()
        try await pause(500)
    }

    private func importAndDelete(_ index: Int) async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("openfy-stress-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("import-\(index).m4a")
        try ScreenshotFixtures.writeTone(to: file, seconds: 2, frequency: 300 + Double(index * 7))
        let library = services.library
        let before = Set(library.songs.map(\.id))
        _ = await library.importFiles([file])
        try await pause(300)
        let added = library.songs.map(\.id).filter { !before.contains($0) }
        if added.isEmpty && !notes.contains("import added nothing") { notes.append("import added nothing") }
        for id in added { _ = try library.deleteLocalSong(id: id) }
        try await pause(200)
    }

    /// The scripted part of the blocking check: scrolling, typing, resizing, themes, a mix and a large sync.
    private func blocks(_ index: Int) async throws {
        let navigation = mac.navigation
        defer { MacDiagnostics.step = nil }
        for item: SidebarItem in [.library, .favorites, .mostPlayed, .playlist("screenshot-manejar")] {
            try await begin("open")
            navigation.select(item)
            try await pause(700)
            try await begin("scroll")
            try await scrollThrough()
        }
        try await begin("search")
        navigation.focusSearch()
        var query = ""
        for character in "marea del norte" {
            query.append(character)
            services.search.query = query
            try await pause(40)
        }
        services.search.query = ""
        navigation.select(.library)
        if let window = MacDiagnostics.mainWindow {
            try await begin("resize")
            let original = window.frame
            for step in 0..<40 {
                let delta = CGFloat(step < 20 ? step : 40 - step) * 16
                window.setFrame(NSRect(x: original.minX, y: original.minY, width: original.width - delta,
                                       height: original.height - delta / 2), display: true)
                try await pause(16)
            }
            window.setFrame(original, display: true)
        }
        try await begin("theme")
        for style in ["glass", "clay", "minimal", "classic"] {
            if let style = ThemeStyle(rawValue: style) { services.themeStore.select(style: style) }
            try await pause(400)
        }
        for mode in ["light", "dark"] {
            if let mode = ThemeMode(rawValue: mode) { services.themeStore.select(mode: mode) }
            try await pause(400)
        }
        try await begin("mix")
        navigation.expanded = true
        try await mix()
        navigation.expanded = false
        try await pause(600)
        if index == 0 {
            try await begin("sync")
            syncs += 1
            try await largeSync(syncs)
        }
    }

    /// Runs the real group twice and keeps the system controls that the second trip created: the first one also
    /// creates what is reused later.
    private func recordTwin(of group: String) async throws {
        try await perform(group, 0)
        let census = TwinCensus()
        census.start()
        self.census = census
        try await perform(group, 1)
        self.census = nil
        twinSteps = census.finish()
        if twinSteps.isEmpty { notes.append("the twin found no controls") }
        write(twinSteps.map { step in Dictionary(uniqueKeysWithValues: step.map { ($0.key.rawValue, $0.value) }) },
              to: "controles.json")
        if group == "bigpicture" {
            SceneStudio.probe = TwinShaders.probe
            for index in 0..<TwinShaders.trips { try await perform(group, index) }
            SceneStudio.probe = nil
            if twinPrograms.count != TwinShaders.trips || twinPrograms.contains("[]") {
                notes.append("the twin found no shaders in some trips")
            }
            // More than one page each trip would compile them twice and discount too much.
            let pages = twinSteps.reduce(0) { $0 + ($1[.web] ?? 0) }
            if pages != 1 { notes.append("the twin opens \(pages) web pages instead of one") }
            write(twinPrograms, to: "sombreadores.json")
        }
        MacDiagnostics.mainWindow?.orderOut(nil)
        let window = NSWindow(contentRect: PlaybackWindowHost.frame(on: NSScreen.main?.visibleFrame ?? .zero),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: TwinRoot(model: twinModel))
        window.makeKeyAndOrderFront(nil)
        twinWindow = window
    }

    private func twin(_ index: Int) async throws {
        for step in twinSteps {
            let programs = twinPrograms.isEmpty ? nil : twinPrograms[index % twinPrograms.count]
            twinModel.show(step, programs: step[.web] == nil ? nil : programs)
            // A page needs its process and its first load.
            try await pause(step[.web] == nil ? 120 : 900)
            if step[.web] != nil, programs != nil, !(try await TwinShaders.finished(in: twinWindow)) {
                notes.append("the twin page did not compile its shaders in round \(index)")
            }
        }
        twinModel.show([:])
        // A checkpoint can follow: the process of a closed page takes a moment to go, as after the real trip.
        try await pause(twinPrograms.isEmpty ? 120 : 2_500)
    }

    private let controlHost = PlaybackWindowHost()

    /// What the machine itself costs: an empty full screen window, a plain grid and a plain list, with the app
    /// hidden. Runs judged by their blocks do it too, and `bloqueos.mjs` compares each action with its twin here.
    private func control() async throws {
        try await controlSteps()
        // The app draws its window again during the next turns: that work belongs to «show», not to an idle app.
        try await pause(1_000)
        MacDiagnostics.step = nil
    }

    private func controlSteps() async throws {
        mark("control")
        let main = MacDiagnostics.mainWindow
        try await begin("control-over-app")
        controlHost.present(title: "Control", fullScreen: true, content: NSView(), handle: { _ in false }, cleanup: {})
        try await pause(2_500)
        // Escape goes back to a window; the second one closes it.
        controlHost.escape()
        try await pause(2_500)
        if controlHost.inFullScreen { notes.append("control window stayed in full screen") }
        controlHost.close()
        try await pause(1_000)
        countTransitions("sobre la app")
        main?.orderOut(nil)
        defer { main?.makeKeyAndOrderFront(nil) }
        try await begin("control-fullscreen")
        controlHost.present(title: "Control", fullScreen: true, content: NSView(), handle: { _ in false }, cleanup: {})
        try await pause(2_500)
        controlHost.close()
        try await pause(2_500)
        countTransitions("sola")
        try await begin("control-resize")
        let grid = VStack(spacing: 0) {
            ForEach(0..<36, id: \.self) { row in
                HStack { ForEach(0..<9, id: \.self) { column in
                    Text(verbatim: "\(row) · \(column)").lineLimit(1).frame(maxWidth: .infinity)
                } }.frame(height: 20)
            }
        }
        let frame = PlaybackWindowHost.frame(on: NSScreen.main?.visibleFrame ?? .zero)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: grid)
        window.makeKeyAndOrderFront(nil)
        for step in 0..<40 {
            let delta = CGFloat(step < 20 ? step : 40 - step) * 16
            window.setFrame(NSRect(x: frame.minX, y: frame.minY, width: frame.width - delta,
                                   height: frame.height - delta / 2), display: true)
            try await pause(16)
        }
        try await begin("control-theme")
        for name in [NSAppearance.Name.aqua, .darkAqua, .aqua, .darkAqua] {
            window.appearance = NSAppearance(named: name)
            try await pause(400)
        }
        try await begin("control-open")
        for _ in 0..<4 {
            window.contentView = NSHostingView(rootView: grid)
            try await pause(400)
        }
        try await begin("control-scroll")
        window.contentView = NSHostingView(rootView: ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(0..<5_000, id: \.self) { row in
                    HStack { ForEach(0..<6, id: \.self) { column in
                        Text(verbatim: "\(row) · \(column)").lineLimit(1).frame(maxWidth: .infinity)
                    } }.frame(height: 44)
                }
            }
        })
        try await pause(700)
        try await scrollThrough(window)
        // Closing the list is still the control's work, not the app's.
        window.close()
        try await pause(500)
        // Showing the app again is not.
        try await begin("show")
    }

    /// The same trip with nothing of ours in between, to tell what AppKit keeps by itself.
    private func systemFullScreen() async throws {
        let window = NSWindow(contentRect: PlaybackWindowHost.frame(on: NSScreen.main?.visibleFrame ?? .zero),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.fullScreenPrimary]
        window.makeKeyAndOrderFront(nil)
        window.toggleFullScreen(nil)
        try await pause(2_500)
        window.toggleFullScreen(nil)
        try await pause(2_500)
        countTransitions("del sistema, antes de cerrar")
        window.close()
        try await pause(500)
        countTransitions("del sistema")
        for left in NSApplication.shared.windows
        where NSStringFromClass(type(of: left)).contains("FullScreenTransition") && !left.isVisible { left.close() }
        try await pause(500)
        countTransitions("tras cerrarlas")
    }

    private func scrollThrough(_ window: NSWindow? = nil) async throws {
        guard let content = (window ?? MacDiagnostics.mainWindow)?.contentView,
              let scroll = Self.scrollViews(in: content)
                .max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }),
              let document = scroll.documentView else { return }
        let end = max(0, document.frame.height - scroll.contentView.bounds.height)
        // A long list is crossed in at most 200 jumps.
        let step = max(400, end / 200)
        var offset: CGFloat = 0
        while offset < end {
            offset = min(end, offset + step)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
            scroll.reflectScrolledClipView(scroll.contentView)
            try await pause(16)
        }
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private static func scrollViews(in view: NSView) -> [NSScrollView] {
        var found = view.subviews.flatMap { scrollViews(in: $0) }
        if let scroll = view as? NSScrollView { found.append(scroll) }
        return found
    }

    /// 5000 remote favorites arriving while the library is on screen.
    private func largeSync(_ round: Int) async throws {
        let service = UUID().uuidString.lowercased()
        let store = services.syncStore
        await store.saveLink(SyncLink(serviceId: service, kind: .mac, pin: SpkiPin.compute(spkiDer: Data([1])), host: "127.0.0.1", port: 9,
                                      name: "Stress", deviceId: UUID().uuidString.lowercased(),
                                      token: String(repeating: "A", count: 43)))
        if await store.link(service)?.syncLibrary != true { notes.append("stress link not saved") }
        let changes = (0..<5_000).map { index -> SyncChange in
            let video = String(format: "strs%d%06d", round, index)
            let song = YouTubeSong(videoId: video, title: "Sincronizada \(index + 1)", artists: ["Ensamble"],
                                   album: nil, artwork: nil, duration: 180)
            return SyncChange(cursor: Int64(index + 1), kind: .favorite, entityId: "youtube:\(video)",
                              revision: 1, deleted: false,
                              payload: .favorite(SyncFavoritePayload(song: song, favorite: true)))
        }
        let before = services.library.songs.count
        await store.apply(changes, from: service)
        for _ in 0..<20 where services.library.songs.count <= before { try await pause(500) }
        if services.library.songs.count <= before { notes.append("sync applied nothing") }
        await store.removeLink(service)
    }

    /// Short songs with crossfades, lyrics and scenes, for `-openfyMinutes`.
    private func accelerated() async throws {
        services.mixSettings.setTransitionMode(.crossfade)
        services.playback.setRepeatMode(.all)
        services.playback.play()
        // Artwork, scenes and WebKit load during the first rounds.
        let start = Date()
        let end = start.addingTimeInterval(Double(minutes) * 60)
        var warm = false
        var round = 0
        while Date() < end {
            if !warm, Date().timeIntervalSince(start) >= Double(minutes) * 12 {
                try await checkpoint("warm")
                warm = true
            }
            try await begin("open")
            mac.navigation.expanded = true
            try await pause(5_000)
            mac.navigation.expanded = false
            mac.navigation.togglePanel(.lyrics)
            try await pause(3_000)
            mac.navigation.closePanel()
            try await begin("fullscreen")
            try await bigPicture(round)
            MacDiagnostics.step = nil
            if round % 6 == 0 { try await control() }
            countAudioErrors()
            expectPlaying()
            round += 1
        }
        try await checkpoint("end")
    }

    /// Normal speed with a navigation every minute.
    private func longSession() async throws {
        services.playback.setRepeatMode(.all)
        services.playback.play()
        // At this speed the artwork cache takes more than an hour to reach its limit, which would look like growth.
        mac.navigation.expanded = true
        for _ in 0..<120 {
            services.playback.next()
            try await pause(1_500)
        }
        mac.navigation.expanded = false
        try await pause(3_000)
        try await checkpoint("warm")
        let pages: [SidebarItem] = [.home, .library, .favorites, .mostPlayed, .downloads, .search]
        // Without visits, what grows comes from playing or from time.
        let visits = ScreenshotFixtures.argument("-openfyVisits") != "0"
        for minute in 0..<minutes {
            if minute == minutes / 2 { try await checkpoint("mid") }
            if visits {
                mac.navigation.select(pages[minute % pages.count])
                mac.navigation.expanded = minute % 5 == 4
            }
            try await pause(60_000)
            countAudioErrors()
        }
        try await checkpoint("end")
        try await control()
    }

    /// Paused with the window closed. The script measures the processor between both marks.
    private func idle() async throws {
        services.playback.pause()
        MacDiagnostics.mainWindow?.close()
        try await pause(5_000)
        try await checkpoint("warm")
        // The watchdog only runs with the app active in real use; here it would count as work at rest.
        MacDiagnostics.shared.pauseWatchdog()
        // New songs are measured once (loudness and beat). Rest starts when that ends. If it never does, it is
        // measured anyway and fails.
        var quiet = 0
        for _ in 0..<60 where quiet < 3 {
            let before = Self.processorSeconds()
            try await pause(5_000)
            quiet = Self.processorSeconds() - before < 0.05 ? quiet + 1 : 0
        }
        if quiet < 3 { notes.append("the app never settled before measuring rest") }
        mark("idle-start")
        try await pause(minutes * 60_000)
        mark("idle-end")
        MacDiagnostics.shared.resumeWatchdog()
        try await checkpoint("end")
        try await control()
    }

    private static func processorSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }

    // MARK: - Provoked failures (they prove that each job can fail)

    private final class ProvokedLeakNode {
        var next: ProvokedLeakNode?
    }

    private func provokeFailure() async throws {
        switch provoke {
        case "fuga":
            for _ in 0..<100 {
                let first = ProvokedLeakNode()
                let second = ProvokedLeakNode()
                first.next = second
                second.next = first
            }
        case "bloqueo":
            // The two things that bloqueos.mjs must reject: five seconds without an answer, even waiting, and an
            // action that usually works for longer than the control window on the slowest machine.
            Thread.sleep(forTimeInterval: 7)
            for _ in 0..<12 {
                try await begin("provoked")
                let end = ContinuousClock.now + .seconds(2)
                while ContinuousClock.now < end {}
                try await pause(150)
            }
            MacDiagnostics.step = nil
        default:
            break
        }
    }

    // MARK: - Helpers

    /// The watchdog files a block under the label of its last answer, so the new one must be seen before the action.
    private func begin(_ step: String) async throws {
        MacDiagnostics.step = step
        try await pause(150)
    }

    private func pause(_ milliseconds: Int) async throws {
        try await Task.sleep(for: .milliseconds(milliseconds))
        census?.look()
    }

    private func waitForMainWindow() async throws {
        for _ in 0..<200 where MacDiagnostics.mainWindow?.isVisible != true { try await pause(100) }
        if MacDiagnostics.mainWindow?.isVisible != true { notes.append("main window never appeared") }
    }

    /// Nothing paused: a song that stopped by itself after a mix is an error too.
    private func expectPlaying() {
        guard services.playback.status == .paused else { return }
        audioErrors += 1
        if !notes.contains("stopped after a mix") { notes.append("stopped after a mix") }
        services.playback.play()
    }

    private func countAudioErrors() {
        var failed = false
        if case .failed = services.playback.status { failed = true }
        if failed && !failedBefore { audioErrors += 1 }
        failedBefore = failed
    }

    private func windowSet() -> Set<ObjectIdentifier> {
        Set(NSApplication.shared.windows.filter(\.isVisible).map(ObjectIdentifier.init))
    }

    /// New windows of the app. AppKit's popover, menu and status helpers are not ours to track.
    private func opened(since baseline: Set<ObjectIdentifier>) -> [NSWindow] {
        NSApplication.shared.windows.filter { window in
            guard window.isVisible, !baseline.contains(ObjectIdentifier(window)) else { return false }
            let kind = NSStringFromClass(type(of: window))
            return window.styleMask.contains(.titled) || !(kind.hasPrefix("NS") || kind.hasPrefix("_"))
        }
    }

    private func remember(_ windows: [NSWindow], kind: String) {
        closedWindows.append(contentsOf: windows.map { WeakWindow(window: $0, kind: kind) })
    }

    private func closeWindows(since baseline: Set<ObjectIdentifier>, kind: String) async throws {
        let windows = opened(since: baseline)
        if windows.isEmpty && !notes.contains("\(kind) window not found") { notes.append("\(kind) window not found") }
        for window in windows { window.close() }
        remember(windows, kind: kind)
        try await pause(300)
    }

    private func statusButton() -> NSButton? {
        func find(_ view: NSView?) -> NSButton? {
            guard let view else { return nil }
            if let button = view as? NSButton { return button }
            for child in view.subviews {
                if let button = find(child) { return button }
            }
            return nil
        }
        return NSApplication.shared.windows
            .filter { String(describing: type(of: $0)).contains("StatusBar") }
            .compactMap { find($0.contentView) }
            .first
    }

    private func checkpoint(_ name: String) async throws {
        try await pause(3_000)
        guard let output else { return }
        let sample = await Task.detached(priority: .utility) {
            // Freed pages that the allocator still holds are not growth, and their amount varies between runs.
            malloc_zone_pressure_relief(nil, 0)
            return MemorySampler.sample()
        }.value
        MacDiagnostics.shared.pauseWatchdog()
        defer { MacDiagnostics.shared.resumeWatchdog() }
        write(Checkpoint(name: name, memory: sample), to: "checkpoint-\(name)")
        let ack = output.appendingPathComponent("ack-\(name)").path
        for _ in 0..<600 where !FileManager.default.fileExists(atPath: ack) { try await pause(500) }
    }

    private func mark(_ name: String) {
        write(["atMs": MainThreadWatchdog.epochMs], to: name)
    }

    private func write<T: Encodable>(_ value: T, to name: String) {
        guard let output, let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: output.appendingPathComponent(name), options: .atomic)
    }
}
