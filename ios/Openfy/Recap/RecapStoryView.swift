import Darwin
import Photos
import SwiftUI
import UIKit

/// Hosts the unified `recap-player` story engine inside a full-screen `WKWebView`,
/// wiring native audio previews, seen state persistence, VoiceOver announcements,
/// accessibility/XCUITest navigation controls, and native media export.
struct RecapStoryView: View {
    let summary: RecapSummary
    let initialSlideKind: RecapStorySlideKind?

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    @AppStorage("openfy.interfaceAnimations") private var interfaceAnimations = true
    @AppStorage(RecapSeenStore.mutedStorageKey) private var isMuted = false
    @AppStorage(RecapSeenStore.storageKey) private var seenPeriods = ""

    @StateObject private var webController = RecapWebController()
    @EnvironmentObject private var musicVideo: MusicVideoPlayer
    @State private var audioPlayer: RecapAudioPlayer?
    @State private var safeArea = RecapSafeAreaInsets(top: 0, bottom: 0, left: 0, right: 0)
    @State private var activeSlideId: String?
    @State private var currentSlideIndex: Int
    @State private var totalSlides: Int
    @State private var currentAnnouncement = ""
    @State private var isReady = false
    @State private var sharePaused = false
    @State private var lifecyclePaused = false
    @State private var loadError: String?
    @State private var activeShareTempURL: URL?
    @State private var exportTask: Task<Void, Never>?
    @State private var exportRequest: String?
    @State private var chooseDestination = false
    @State private var showShareSheet = false
    @State private var photoError: String?
    @State private var savedToPhotos = false
    @State private var lastSyncedMuted: Bool?

    init(summary: RecapSummary, initialSlide: RecapStorySlideKind? = nil) {
        self.summary = summary
        let resolvedInitial = initialSlide ?? Self.fixtureInitialSlide()
        self.initialSlideKind = resolvedInitial
        let initialSlides = RecapStoryFormat.buildSlides(for: summary)
        let startIndex = resolvedInitial.flatMap { kind in
            initialSlides.firstIndex(where: { $0.kind == kind })
        } ?? 0
        _currentSlideIndex = State(initialValue: startIndex)
        _totalSlides = State(initialValue: max(1, initialSlides.count))
    }

    private static func fixtureInitialSlide() -> RecapStorySlideKind? {
        guard ScreenshotFixtures.active else { return nil }
        let args = ProcessInfo.processInfo.arguments
        guard let idx = args.firstIndex(of: "-openfyRecapSlide"), idx + 1 < args.count else {
            return nil
        }
        return RecapStorySlideKind(rawValue: args[idx + 1])
    }

    private var checkMode: Bool {
        ScreenshotFixtures.active
    }

    private var effectiveReducedMotion: Bool {
        reduceMotion || !interfaceAnimations || checkMode
    }

    private var isPaused: Bool {
        checkMode || lifecyclePaused || sharePaused || voiceOverEnabled
    }

    private var backdropColor: Color {
        Color(red: 9.0 / 255.0, green: 9.0 / 255.0, blue: 11.0 / 255.0)
    }

    private var safeAreaReader: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            let rtl = layoutDirection == .rightToLeft
            let measured = RecapSafeAreaInsets(
                top: Double(insets.top),
                bottom: Double(insets.bottom),
                left: Double(rtl ? insets.trailing : insets.leading),
                right: Double(rtl ? insets.leading : insets.trailing)
            )
            Color.clear
                .onAppear { updateSafeArea(measured) }
                .onChange(of: measured) { _, next in updateSafeArea(next) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    var body: some View {
        ZStack {
            backdropColor
                .ignoresSafeArea()

            // Measure real window safe-area insets without shrinking the edge-to-edge WebView.
            safeAreaReader

            // Kept behind the WebView so touch exploration hits HTML buttons while XCUITest
            // waits for the engine to report each rendered slide identifier.
            if let activeSlideId {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(currentAnnouncement)
                    .accessibilityValue("Tarjeta \(currentSlideIndex + 1) de \(max(1, totalSlides))")
                    .accessibilityIdentifier("openfy.recap.slide.\(activeSlideId)")
            }

            RecapWebView(
                controller: webController,
                safeAreaInsets: safeArea,
                isPaused: isPaused,
                checkMode: checkMode,
                allowFixtureArtwork: checkMode,
                exportAudio: { key, cue, ms in
                    let allowed = (summary.top.tracks + summary.discoveries.topNew).contains { $0.key == key }
                        || summary.highlight?.track.key == key
                        || summary.soundtrack?.contains { $0.key == key } == true
                        || (summary.top.artists + summary.top.albums).contains { $0.trackKey == key }
                    guard allowed, let audioPlayer else { throw URLError(.noPermissionsToReadFile) }
                    return try await audioPlayer.exportClip(key: key, song: resolveSongRecord(for: key), cue: cue, durationMs: ms)
                },
                onMessage: handlePlayerMessage,
                onFailure: handleWebViewFailure
            )
            .ignoresSafeArea()

            if let loadError {
                errorFallbackView(message: loadError)
            } else if activeSlideId == nil {
                VStack(spacing: 20) {
                    ProgressView("Preparando tu resumen…")
                        .tint(Color(red: 0.82, green: 1, blue: 0.22))
                        .foregroundStyle(.white)
                    Button("Cerrar") { dismiss() }
                        .foregroundStyle(.white)
                        .frame(minWidth: 80, minHeight: 44)
                        .accessibilityIdentifier("openfy.recap.cancelLoading")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(backdropColor.ignoresSafeArea())
            } else {
                edgeAccessibilityControls
            }
        }
        .task(id: isReady) {
            guard isReady, !checkMode, NetworkReachability.shared.isOnline else { return }
            var copy = summary
            for i in copy.top.artists.indices {
                let artist = copy.top.artists[i]
                guard artist.artwork == nil else { continue }
                var photo: String?
                if let id = artist.id {
                    photo = try? await musicVideo.catalog.artist(id).artwork
                }
                if photo == nil, let results = try? await musicVideo.catalog.searchArtists(artist.name) {
                    photo = results.artists.first { $0.name.localizedCaseInsensitiveCompare(artist.name) == .orderedSame }?.artwork
                }
                if Task.isCancelled { return }
                if let photo {
                    copy.top.artists[i].artwork = photo
                    webController.send(.updateSummary(copy))
                }
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openfy.recap.story")
        .accessibilityValue("Tarjeta \(currentSlideIndex + 1) de \(max(1, totalSlides))")
        .accessibilityAction(named: "Tarjeta anterior") { navigateSlide(delta: -1) }
        .accessibilityAction(named: "Siguiente tarjeta") { navigateSlide(delta: 1) }
        .alert("Tu Recap está listo", isPresented: $chooseDestination) {
            Button("Guardar en Fotos") { saveToPhotos() }
            Button("Compartir…") { showShareSheet = true }
            Button("Cancelar", role: .cancel) { finishExport(error: "cancelled") }
        }
        .alert("Guardado en Fotos", isPresented: $savedToPhotos) {
            Button("Aceptar", role: .cancel) {}
        }
        .alert("No se pudo guardar en Fotos", isPresented: Binding(
            get: { photoError != nil }, set: { if !$0 { photoError = nil } }
        )) {
            Button("Compartir…") { showShareSheet = true }
            Button("Cancelar", role: .cancel) { finishExport(error: "cancelled") }
        } message: {
            Text(photoError ?? "")
        }
        .sheet(isPresented: $showShareSheet, onDismiss: { finishExport(error: "cancelled") }) {
            if let url = activeShareTempURL {
                RecapShareSheet(file: url) { completed, error in
                    showShareSheet = false
                    finishExport(error: error?.localizedDescription ?? (completed ? nil : "cancelled"))
                }
            }
        }
        .onAppear {
            configureAudioIfNeeded()
        }
        .onDisappear {
            cleanupShareTempFile()
            audioPlayer?.stopAndRelease()
            audioPlayer = nil
        }
        .onChange(of: scenePhase) { _, phase in
            lifecyclePaused = (phase != .active)
            if lifecyclePaused {
                audioPlayer?.pause()
            } else if !isPaused {
                audioPlayer?.resume()
            }
        }
        .onChange(of: isMuted) { _, muted in
            syncMutedState(muted)
        }
        .onChange(of: playback.isPlaying) { _, mainPlaying in
            audioPlayer?.onMainPlayerStateChanged(mainPlaying)
        }
    }

    // MARK: - Accessibility & fallback UI

    private var edgeAccessibilityControls: some View {
        HStack {
            Button {
                navigateSlide(delta: -1)
            } label: {
                Color.white.opacity(0.001)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Tarjeta anterior")
            .accessibilityIdentifier("openfy.recap.prev")

            Spacer()

            Button {
                navigateSlide(delta: 1)
            } label: {
                Color.white.opacity(0.001)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Siguiente tarjeta")
            .accessibilityIdentifier("openfy.recap.next")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorFallbackView(message: String) -> some View {
        VStack(spacing: 16) {
            Text(message)
                .appFont(.headline)
                .foregroundStyle(Color.white)
                .multilineTextAlignment(.center)

            Button("Cerrar") {
                closeStory()
            }
            .appFont(.subheadline.weight(.semibold))
            .foregroundStyle(Color(red: 6.0 / 255.0, green: 34.0 / 255.0, blue: 22.0 / 255.0))
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .background(Capsule().fill(Color(red: 108.0 / 255.0, green: 245.0 / 255.0, blue: 186.0 / 255.0)))
            .accessibilityIdentifier("openfy.recap.close")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(backdropColor.opacity(0.96).ignoresSafeArea())
    }

    // MARK: - Bridge message handling

    private func handlePlayerMessage(_ message: RecapPlayerToHostMessage) {
        switch message {
        case .ready:
            sendInitPayload()

        case let .slideChanged(index, total, slideId, trackKey, contiguousDwellMs, announcement, cue, positionMs):
            currentSlideIndex = max(0, index)
            totalSlides = max(1, total)
            loadError = nil
            activeSlideId = slideId
            currentAnnouncement = announcement
            if !announcement.isEmpty {
                UIAccessibility.post(notification: .announcement, argument: announcement)
            }
            if slideId == "summary" || index >= max(0, total - 1) {
                markSeen(summary.periodId)
            }
            if !checkMode, let audioPlayer {
                let song = trackKey.flatMap(resolveSongRecord(for:))
                let duration = contiguousDwellMs > 0 ? contiguousDwellMs / 1000.0 : nil
                audioPlayer.play(trackKey: trackKey, song: song, durationSeconds: duration, cue: cue, positionMs: positionMs)
            }

        case let .seen(periodId):
            markSeen(periodId)

        case let .playbackPaused(paused):
            if paused || isPaused {
                audioPlayer?.pause()
            } else {
                audioPlayer?.resume()
            }

        case .toggleMute:
            let nextMuted = !isMuted
            isMuted = nextMuted
            syncMutedState(nextMuted)

        case let .requestMotionArt(slideId, trackKey):
            webController.send(.motionResolved(slideId: slideId, trackKey: trackKey, url: nil))

        case let .shareChunk(requestId, filename, offset, last, base64):
            appendExport(requestId, filename, offset, last, base64)
        case let .sharePng(requestId, _, filename, _, mime, base64):
            presentSharePNG(requestId: requestId, filename: filename, mime: mime, base64: base64)

        case .close:
            closeStory()

        case let .error(_, message):
            if !isReady {
                loadError = message.isEmpty ? "No se pudo cargar tu resumen." : message
            } else {
                sharePaused = false
            }
        }
    }

    private func sendInitPayload() {
        isReady = true
        loadError = nil
        lastSyncedMuted = isMuted
        let slides = RecapStoryFormat.buildSlides(for: summary)
        let boundedStart = slides.indices.contains(currentSlideIndex) ? currentSlideIndex : 0
        let payload = RecapInitPayload(
            summary: summary,
            locale: .esMX,
            platform: .ios,
            reducedMotion: effectiveReducedMotion,
            safeArea: safeArea,
            initialSlideIndex: boundedStart,
            initialPaused: isPaused,
            audioStarted: !checkMode,
            audioMuted: isMuted,
            capabilities: RecapCapabilities(
                share: true,
                motionArt: false,
                audio: !checkMode,
                keyboardHints: false
            )
        )
        webController.send(.initPlayer(payload))
    }

    private func handleWebViewFailure(_ message: String) {
        loadError = message
    }

    // MARK: - Controls, audio, and seen persistence

    private func updateSafeArea(_ next: RecapSafeAreaInsets) {
        guard safeArea != next else { return }
        safeArea = next
    }

    private func navigateSlide(delta: Int) {
        guard isReady else { return }
        if checkMode {
            let next = min(max(0, totalSlides - 1), max(0, currentSlideIndex + delta))
            webController.sendCommand(.seekSlide(index: next, settled: true, animateEntrance: false))
        } else {
            webController.sendCommand(delta < 0 ? .prev : .next)
        }
    }

    private func configureAudioIfNeeded() {
        guard audioPlayer == nil else { return }
        audioPlayer = RecapAudioPlayer(
            library: library,
            downloads: downloads,
            initialMuted: isMuted,
            disabled: checkMode,
            mainPlayback: playback
        )
    }

    private func syncMutedState(_ muted: Bool) {
        guard lastSyncedMuted != muted else { return }
        lastSyncedMuted = muted
        audioPlayer?.setMuted(muted)
        if isReady {
            webController.send(
                .audioState(
                    started: !checkMode,
                    muted: muted,
                    playing: !checkMode && !isPaused && !muted
                )
            )
        }
    }

    private func resolveSongRecord(for trackKey: String) -> SongRecord? {
        if let track = summary.top.tracks.first(where: { $0.key == trackKey }), let item = track.item {
            return item
        }
        if let track = ([summary.highlight?.track].compactMap { $0 } + summary.discoveries.topNew).first(where: { $0.key == trackKey }), let item = track.item {
            return item
        }
        if let direct = library.songsById[trackKey] {
            return direct
        }
        if trackKey.hasPrefix("portable:") {
            let hash = String(trackKey.dropFirst("portable:".count)).lowercased()
            return library.songs.first { $0.isLocal && $0.hash?.lowercased() == hash }
        }
        return nil
    }

    private func markSeen(_ periodId: String) {
        let updated = RecapSeenStore.markingSeen(periodId, stored: seenPeriods)
        if updated != seenPeriods {
            seenPeriods = updated
        }
    }

    private func closeStory() {
        markSeen(summary.periodId)
        cleanupShareTempFile()
        audioPlayer?.stopAndRelease()
        audioPlayer = nil
        dismiss()
    }

    // MARK: - Safe native share sheet presentation

    private func presentSharePNG(requestId: String, filename: String, mime: String, base64: String) {
        guard mime == "image/png" else {
            webController.send(.shareResult(requestId: requestId, ok: false, error: "Formato de imagen no válido."))
            return
        }
        let cleanBase64: String
        if let comma = base64.firstIndex(of: ","), base64[..<comma].contains("base64") {
            cleanBase64 = String(base64[base64.index(after: comma)...])
        } else {
            cleanBase64 = base64
        }
        guard let data = Data(base64Encoded: cleanBase64, options: .ignoreUnknownCharacters),
              !data.isEmpty,
              UIImage(data: data) != nil else {
            webController.send(.shareResult(requestId: requestId, ok: false, error: "No se pudo preparar la imagen para compartir."))
            return
        }

        let shareDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openfy-recap-" + UUID().uuidString, isDirectory: true)
        let safeName = Self.sanitizedShareFilename(filename)
        let tempURL = shareDir.appendingPathComponent(safeName, isDirectory: false)
        do {
            try FileManager.default.createDirectory(at: shareDir, withIntermediateDirectories: true)
            cleanupShareTempFile()
            try data.write(to: tempURL, options: .atomic)
            activeShareTempURL = tempURL
        } catch {
            webController.send(.shareResult(requestId: requestId, ok: false, error: "No se pudo guardar la imagen temporal."))
            return
        }

        presentFile(tempURL, requestId: requestId)
    }

    private func appendExport(_ requestId: String, _ name: String, _ offset: Int, _ last: Bool, _ encoded: String) {
        do {
            guard name.range(of: #"^Openfy-[A-Za-z0-9-]{1,80}\.(mp4|gif|png)$"#, options: .regularExpression) != nil,
                  offset >= 0, offset <= 192 * 1024 * 1024, encoded.utf8.count <= 524288,
                  let part = Data(base64Encoded: encoded) else { throw URLError(.badURL) }
            if offset == 0 {
                cleanupShareTempFile()
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("openfy-recap-" + UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let file = dir.appendingPathComponent(name)
                try Data().write(to: file, options: .atomic)
                activeShareTempURL = file
            }
            guard let file = activeShareTempURL, file.lastPathComponent == name else { throw URLError(.badURL) }
            let handle = try FileHandle(forWritingTo: file)
            do {
                defer { try? handle.close() }
                guard try handle.seekToEnd() == UInt64(offset) else { throw URLError(.cannotWriteToFile) }
                try handle.write(contentsOf: part)
            }
            if last { presentFile(file, requestId: requestId) }
            else { webController.send(.shareResult(requestId: requestId, ok: true)) }
        } catch {
            cleanupShareTempFile()
            webController.send(.shareResult(requestId: requestId, ok: false, error: "No se pudo guardar el archivo."))
        }
    }

    private func presentFile(_ tempURL: URL, requestId: String) {
        exportRequest = requestId
        sharePaused = true
        guard tempURL.pathExtension == "mp4" else {
            chooseDestination = true
            return
        }
        exportTask = Task { @MainActor in
            do {
                let clips = try webController.soundtrack.take(requestId: requestId)
                try await RecapMovieExport.addSoundtrack(to: tempURL, clips: clips)
                guard !Task.isCancelled else { return }
                chooseDestination = true
                CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(rawValue: "app.openfy.ios.qa.movieReady" as CFString), nil, nil, true)
            } catch {
                guard !Task.isCancelled else { return }
                print("QA: Failed native export", error)
                finishExport(error: "audio")
                CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(rawValue: "app.openfy.ios.qa.movieReady" as CFString), nil, nil, true)
            }
        }
    }

    private func saveToPhotos() {
        guard let file = activeShareTempURL else { return }
        exportTask = Task { @MainActor in
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard !Task.isCancelled else { return }
            guard status == .authorized || status == .limited else {
                photoError = "Permite a Openfy añadir contenido a Fotos en Ajustes o comparte el archivo con otra app."
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with: file.pathExtension == "mp4" ? .video : .photo, fileURL: file, options: nil)
                }
                guard !Task.isCancelled else { return }
                finishExport()
                savedToPhotos = true
            } catch {
                guard !Task.isCancelled else { return }
                photoError = "Comprueba el espacio disponible en tu dispositivo. También puedes compartir el archivo."
            }
        }
    }

    private func finishExport(error: String? = nil) {
        guard let requestId = exportRequest else { return }
        cleanupShareTempFile()
        webController.send(.shareResult(requestId: requestId, ok: error == nil, error: error))
    }

    private func cleanupShareTempFile() {
        exportTask?.cancel()
        exportTask = nil
        exportRequest = nil
        sharePaused = false
        guard let url = activeShareTempURL else { return }
        activeShareTempURL = nil
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    private static func sanitizedShareFilename(_ raw: String) -> String {
        let lastComponent = (raw as NSString).lastPathComponent
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        let cleaned = lastComponent.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let stem = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: ".-"))
        guard !stem.isEmpty else { return "openfy-resumen.png" }
        return stem.lowercased().hasSuffix(".png") ? stem : "\(stem).png"
    }
}

private struct RecapShareSheet: UIViewControllerRepresentable {
    let file: URL
    let completion: (Bool, Error?) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, error in
            DispatchQueue.main.async { completion(completed, error) }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
