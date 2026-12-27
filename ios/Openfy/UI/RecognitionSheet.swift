import SwiftUI
import AVFoundation

struct RecognitionSheet: View {
    @ObservedObject var model: RecognitionModel
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var search: SearchModel
    @EnvironmentObject private var library: LibraryRepository
    @Environment(\.openfyColors) private var colors
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @State private var playlist: SongActionTarget?
    @State private var actionError: String?

    var body: some View {
        NavigationStack {
            SongList(bottomInset: 24) {
                content
                    .padding(.horizontal, 24)
                    .padding(.top, 20)
                if let actionError { Text(actionError).foregroundStyle(colors.danger) }
            }
            .buttonStyle(.borderless)
            .multilineTextAlignment(.center)
            .scrollBounceBehavior(.basedOnSize)
            .background(OpenfyScreenBackground())
            .navigationTitle("Reconocer canción")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("openfy.recognize.close")
                }
            }
        }
        .noticeOverlay()
        .foregroundStyle(colors.text)
        .tint(colors.accentText)
        .sheet(item: $playlist) { AddToPlaylistSheet(target: $0) }
        .task { model.start(player: playback, search: search) }
        .onChange(of: phase) { _, new in
            if new == .background { model.interrupt(); dismiss() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in
            model.interrupt()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { notification in
            if let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
               reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                model.interrupt()
            }
        }
        .onChange(of: playback.isPlaying) { _, playing in
            if playing { model.interrupt() }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .permission, .listening, .matching:
            Spacer(minLength: 36)
            Image(systemName: "waveform")
                .symbolEffect(.variableColor.iterative, isActive: !reduceMotion && model.state == .listening)
                .font(.system(size: 66)).foregroundStyle(colors.accentText)
                .accessibilityHidden(true)
            Text(LocalizedStringKey(model.state == .listening ? "Escuchando…" : model.state == .matching ? "Buscando…" : "Preparando el micrófono…"))
                .font(.title2.bold())
            Text("El audio se descarta. Solo se envía una huella a Shazam.")
                .foregroundStyle(colors.textMuted)
            Button("Cancelar") { dismiss() }.frame(minHeight: 44)
        case .identified(let song):
            result(song)
                .modifier(TrackSwipeActions(track: Track(song: song)))
        case .review(let songs):
            Text("Elige la versión").font(.headline)
            ForEach(songs) { song in
                Button { model.state = .identified(song) } label: {
                    HStack {
                        OpenfyArtwork(kind: .remote(song.artwork), resolutionSize: 48).frame(width: 48, height: 48)
                        VStack(alignment: .leading) {
                            Text(song.title).font(.headline)
                            Text((song.artists + [song.album].compactMap { $0 }).joined(separator: " · "))
                                .font(.subheadline).foregroundStyle(colors.textMuted)
                        }.multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                }
                .modifier(TrackSwipeActions(track: Track(song: song)))
            }
            manualSearch
        case .denied:
            Text("Permite el acceso al micrófono para reconocer música.").font(.headline)
            Button("Abrir Ajustes") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }.buttonStyle(.bordered)
            manualSearch
        case .missing:
            failure(model.recognized == nil ? "No encontramos la canción" : "Sin coincidencia en YouTube Music")
        case .error(let message):
            failure(message)
        }
    }

    private func result(_ song: YouTubeSong) -> some View {
        let favorite = library.favoriteIds.contains(SongRecord.youtubeId(song.videoId))
        return VStack(spacing: 18) {
            OpenfyArtwork(kind: .remote(song.artwork), resolutionSize: 180, cornerRadius: colors.radii.card)
                .frame(width: 180, height: 180)
            VStack(spacing: 4) {
                Text(song.title).font(.title2.bold())
                Text(song.artists.joined(separator: ", ")).foregroundStyle(colors.textMuted)
            }
            Button {
                model.close(playReplacement: true)
                playback.play([Track(song: song)])
                dismiss()
            } label: {
                Label("Reproducir", systemImage: "play.fill")
                    .font(.headline).frame(maxWidth: 300, minHeight: 50)
                    .foregroundStyle(colors.onAccent).background(colors.accent, in: Capsule())
            }
            .accessibilityIdentifier("openfy.recognize.play")
            HStack(alignment: .top) {
                Button {
                    do { try library.toggleFavorite(song); actionError = nil }
                    catch { actionError = libraryErrorMessage(error) }
                } label: {
                    VStack { Image(systemName: favorite ? "heart.fill" : "heart").font(.title2); Text("Favorita") }
                        .frame(maxWidth: .infinity, minHeight: 50)
                }.accessibilityLabel(Text(LocalizedStringKey(favorite ? "Quitar de favoritas" : "Añadir a favoritas")))
                Button { playlist = .youtube(song) } label: {
                    VStack { Image(systemName: "text.badge.plus").font(.title2); Text("Añadir a lista") }
                        .frame(maxWidth: .infinity, minHeight: 50)
                }.accessibilityLabel("Añadir a lista")
            }.font(.subheadline).buttonStyle(.plain)
        }
    }

    @ViewBuilder private func failure(_ message: String) -> some View {
        if let track = model.recognized {
            Text(track.title).font(.title2.bold())
            Text(track.artist).foregroundStyle(colors.textMuted)
        }
        Text(LocalizedStringKey(message)).font(.headline)
        Button("Intentar de nuevo") { model.start(player: playback, search: search) }
            .buttonStyle(.bordered)
        manualSearch
    }

    private var manualSearch: some View {
        Button("Buscar por texto") {
            if let track = model.recognized { search.query = track.query; search.submit() }
            dismiss()
        }.frame(minHeight: 44)
    }
}
