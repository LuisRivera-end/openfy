import SwiftUI

/// One WebKit call in flight and one coalesced update. A delayed reply cannot
/// accumulate clock frames, obsolete covers or intermediate pointer changes.
struct SceneOutbox {
    private(set) var sending = false
    private var pending: [String: [String: Any]] = [:]
    private static let order = ["setup", "options", "track", "cover", "menu", "clock"]

    mutating func offer(_ message: [String: Any]) -> [[String: Any]]? {
        guard let type = message["type"] as? String else { return nil }
        let key = type == "dismiss" || type == "open" ? "menu" : type
        guard Self.order.contains(key) else { return nil }
        if !sending {
            sending = true
            return [message]
        }
        if key == "track" { pending["cover"] = nil }
        pending[key] = message
        return nil
    }

    mutating func complete() -> [[String: Any]]? {
        guard !pending.isEmpty else { sending = false; return nil }
        let result = Self.order.compactMap { pending[$0] }
        pending.removeAll(keepingCapacity: true)
        return result
    }
}

struct SceneActivity: Equatable {
    let visible: Bool
    let playing: Bool
    let effects: Bool
    let local: Bool
    var clock: Bool { visible && playing }
    var analysis: Bool { clock && effects && local }
}

enum SceneSelection {
    static let backgrounds = ["aurora", "relief", "contours", "nebula", "prism", "horizon", "caustics", "orbit", "velvet"]
    static let variants = [
        "polar-crown": "aurora", "sky-lanterns": "aurora", "dune-sea": "relief",
        "ink-valley": "relief", "silver-minimal": "relief", "pulse-tunnel": "contours",
        "tidal-map": "contours", "spiral-galaxy": "nebula", "pulsar": "nebula",
        "rose-window": "prism", "glass-city": "prism", "liquid-neon": "prism",
        "solar-highway": "horizon", "midnight-beacon": "horizon", "cosmic-eclipse": "horizon",
        "jellyfish": "caustics", "lotus-pond": "caustics", "crystal-ocean": "caustics",
        "binary-suns": "orbit", "space-station": "orbit", "silk-rose": "velvet", "cinema-noir": "velvet"
    ]

    static func apply(_ id: String, to defaults: UserDefaults) -> Bool {
        let styleKey = "openfy.bigPictureStyle"
        if let style = BigPictureStyle(rawValue: id) {
            defaults.set(style.rawValue, forKey: styleKey)
            return true
        }
        let automatic = id == "auto" || id == "concert"
        let background = variants[id] ?? id
        guard automatic || backgrounds.contains(background) else { return false }
        let key = SceneStudioContract.preferences
        let saved = defaults.string(forKey: key) ?? "{}"
        var values: [String: String] = [:]
        if SceneStudioContract.validPreferences(saved),
           let decoded = try? JSONDecoder().decode([String: String].self, from: Data(saved.utf8)) {
            values = decoded
        }
        values["openfy-big-picture-scene-mode"] = automatic ? "auto" : "single"
        values["openfy-big-picture-scene"] = automatic ? "auto" : background
        if !automatic { values["openfy-big-picture-single-scene"] = background }
        values["openfy-scenes-variant"] = variants[id] == nil ? "original" : id
        guard let data = try? JSONEncoder().encode(values), data.count <= 65536 else { return false }
        defaults.set(String(decoding: data, as: UTF8.self), forKey: key)
        defaults.set(BigPictureStyle.scenes.rawValue, forKey: styleKey)
        return true
    }

    @MainActor static func track(_ mac: MacServices) -> Track? {
        if mac.link.target == nil { return mac.services.playback.current }
        guard let remote = mac.intent.state.track else { return nil }
        let artwork = remote.artwork.flatMap { value -> String? in
            guard let url = URL(string: value),
                  RecapSchemeHandler.isAllowedArtworkURL(url, allowFixtureHost: false) else { return nil }
            return value
        }
        return Track(videoId: "", title: remote.title, artists: [remote.artist], album: remote.album,
                     artwork: artwork, duration: mac.intent.state.duration, songId: remote.id)
    }

    @MainActor static func clock(_ mac: MacServices?, player: PlaybackController)
        -> (position: Double, playing: Bool, bands: WordPulse) {
        guard let mac, mac.link.target != nil else { return player.sceneClock() }
        return (mac.intent.position, mac.intent.state.status == .playing, .zero)
    }
}

struct ScenesHost: View {
    @Environment(PictureSession.self) private var session
    @EnvironmentObject private var lyrics: LyricsModel
    @Environment(\.bigPictureResting) private var resting
    @AppStorage("openfy.bigPictureStyle") private var style = BigPictureStyle.classic.rawValue
    private let mac = MacServices.shared

    private var lines: [LyricsLine]? {
        guard mac.link.target == nil, case .loaded(let result) = lyrics.state,
              result.status == .synced, !result.lines.isEmpty else { return nil }
        return result.lines
    }

    var body: some View {
        let state = mac.intent.state
        ZStack(alignment: .topLeading) {
            if let track = SceneSelection.track(mac) {
                if session.studioFailed {
                    NativeScenes(track: track, lines: lines ?? [], mac: mac)
                } else {
                    SceneStudio(mac: mac, session: session, lines: lines, favorite: state.favorite,
                                idle: resting, editing: session.editing, onMenu: { session.menu($0) },
                                onActivity: { session.activity() },
                                onFavorite: { mac.intent.perform(.favorite(!mac.intent.state.favorite)) },
                                onFailure: {
                                    session.menu(false)
                                    session.studioFailed = true
                                })
                }
                if lines == nil && !session.editing {
                    SceneCover(track: track, mac: mac)
                }
            }
            if !resting && !session.editing {
                HStack {
                    Button {
                        style = BigPictureStyle.classic.rawValue
                    } label: {
                        Image(systemName: "sparkles").frame(width: 28, height: 28)
                    }
                    .accessibilityLabel("Cambiar estilo de Big Picture")
                    .accessibilityValue("Escenas")
                    .accessibilityIdentifier("openfy.bigPicture.style")
                    if session.studioFailed {
                        Button("Reintentar") { session.studioFailed = false }
                            .controlSize(.large)
                    }
                }
                .padding(20)
            }
        }
        .onDisappear { session.menu(false) }
        .accessibilityIdentifier("openfy.bigPicture.scenes")
    }
}

private struct SceneCover: View {
    let track: Track
    let mac: MacServices
    @Environment(\.openfyColors) private var colors
    @Environment(\.bigPictureResting) private var resting
    @Environment(\.accessibilityReduceMotion) private var reduced
    @EnvironmentObject private var library: LibraryRepository

    var body: some View {
        GeometryReader { space in
            let side = min(space.size.width * 0.46, space.size.height * (resting && !reduced ? 0.54 : 0.44))
            VStack(spacing: 14) {
                ArtworkView(source: track.artwork, resolution: .large, cornerRadius: colors.radii.player)
                    .overlay {
                        if mac.link.target == nil, let artist = track.artists.first {
                            MotionArtworkOverlay(artist: artist, album: track.album,
                                                 isPlaying: mac.intent.state.status == .playing,
                                                 isDownloaded: track.isLocal || library.songsById[track.songId]?.offlineReady == true)
                                .clipShape(RoundedRectangle(cornerRadius: colors.radii.player))
                        }
                    }
                    .frame(width: side, height: side)
                    .accessibilityHidden(true)
                SceneInfo(track: track, mac: mac)
                    .frame(width: max(320, side))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct SceneInfo: View {
    let track: Track
    let mac: MacServices
    @Environment(\.bigPictureResting) private var resting
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var artistAction: (() -> Void)? {
        guard let artist = track.artistRefs?.first, let id = artist.id, !id.isEmpty else { return nil }
        return {
            mac.navigation.open(.detail(.artist(id: id, name: artist.name)))
            mac.windows?.showMain()
        }
    }

    var body: some View {
        let state = mac.intent.state
        ScenesCompactSongBlock(track: track, isFavorite: state.favorite,
                               position: resting ? mac.intent.position : 0, duration: state.duration,
                               isIdle: resting, reducedMotion: reduced, onOpenArtist: artistAction,
                               onToggleFavorite: { mac.intent.perform(.favorite(!state.favorite)) })
    }
}

private struct NativeScenes: View {
    let track: Track
    let lines: [LyricsLine]
    let mac: MacServices
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.bigPictureResting) private var resting
    @AppStorage("openfy.ambientMotion") private var ambient = true
    @AppStorage("openfy.interfaceAnimations") private var animations = true
    @State private var tint: SceneRgb?
    @State private var runtime = ScenesShaderRuntime()
    @State private var sections: [SceneSection] = []
    @State private var words: [KineticWord] = []

    private struct ContentKey: Equatable {
        let id: String
        let lines: [LyricsLine]
    }

    var body: some View {
        let activity = SceneActivity(visible: phase == .active, playing: mac.intent.state.status == .playing,
                                     effects: ambient && !reduced, local: mac.link.target == nil)
        let playing = activity.clock
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !playing || words.isEmpty)) { _ in
            let position = playing ? SceneSelection.clock(mac, player: mac.services.playback).position : mac.intent.position
            let section = KineticLyrics.sceneAt(sections: sections, position: position)
            let palette = ScenesPaletteEngine.resolve(scene: section.scene, cover: tint)
            ZStack {
                BigPictureScenesBackground(artwork: track.artwork, scene: section.scene, palette: palette,
                                           hasWords: !words.isEmpty, isPlaying: playing,
                                           animating: playing && ambient && !reduced,
                                           trackId: track.songId, runtime: runtime)
                if !lines.isEmpty {
                    stack(at: position, palette: palette)
                    VStack {
                        SceneInfo(track: track, mac: mac)
                        Spacer()
                    }
                    .padding(.top, 18)
                }
            }
            .onChange(of: position, initial: true) { _, value in runtime.syncAnchor(position: value, isPlaying: playing) }
        }
        .task(id: ContentKey(id: track.songId, lines: lines)) {
            let data = await Self.prepare(lines, id: track.songId)
            guard !Task.isCancelled else { return }
            words = data.0
            runtime.words = words
            sections = data.1
        }
        .task(id: track.artwork) {
            tint = nil
            let color = await ScenesTintCache.shared.load(source: track.artwork)
            if !Task.isCancelled { tint = color }
        }
    }

    private nonisolated static func prepare(_ lines: [LyricsLine], id: String) async -> ([KineticWord], [SceneSection]) {
        let words = KineticLyrics.kineticWords(lines: lines, trackId: id)
        return (words, KineticLyrics.sceneSections(words: words, trackId: id))
    }

    private func stack(at position: Double, palette: ScenesPalette) -> some View {
        let value = KineticLyrics.kineticStack(words: words, position: position)
        let line = value.current.flatMap { lines.indices.contains($0.line) ? lines[$0.line].text : nil }
        return BigPictureScenesStack(stack: value, fullLine: line, palette: palette, isLandscape: true,
                                     reducedWords: reduced || !animations || !ambient, runtime: runtime)
            .padding(.horizontal, ImmersiveLayout.BigPicture.sideMargin)
            .padding(.vertical, 110)
    }
}
