import SwiftUI

struct QueueView: View {
    let context: String
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var settings: MixSettings
    @Environment(\.openfyColors) private var colors
    @State private var showTransitions = false

    var body: some View {
        let items = playback.upcoming
        List {
            VStack(alignment: .leading, spacing: 8) {
                if let track = playback.current {
                    Text("Ahora suena").font(.headline).accessibilityAddTraits(.isHeader)
                    song(track).accessibilityValue("Sonando")
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("A continuación").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    Text("Desde \(context)").font(.subheadline).lineLimit(1)
                }
                controls
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 4, trailing: 0))

            if items.isEmpty {
                Text("No hay más canciones en la cola")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            ForEach(items) { item in
                HStack(spacing: 0) {
                    Button { playback.jump(toEntry: item.id) } label: {
                        song(item.track)
                    }
                    .buttonStyle(.plain)
                    Menu {
                        Button("Subir", systemImage: "arrow.up") { move(item.id, down: false) }
                            .disabled(item.id == items.first?.id)
                        Button("Bajar", systemImage: "arrow.down") { move(item.id, down: true) }
                            .disabled(item.id == items.last?.id)
                        Button("Quitar de la cola", systemImage: "minus.circle", role: .destructive) {
                            playback.removeUpcoming(id: item.id)
                        }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Opciones de la pista")
                    if items.count > 1 {
                        // Keep a non-button drag surface for List's long-press reorder gesture.
                        Image(systemName: "line.3.horizontal")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(colors.text)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                            .accessibilityHidden(true)
                    }
                }
                .moveDisabled(items.count < 2)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
            }
            .onMove { offsets, destination in
                // Ignore stale offsets if playback advanced during the drag.
                let current = playback.upcoming
                let ids = items.map(\.id)
                guard current.map(\.id) == ids else { return }
                playback.moveUpcoming(fromOffsets: offsets, toOffset: destination)
            }
        }
        .listStyle(.plain)
        .contentMargins(.bottom, 12, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .clipped()
        .sheet(isPresented: $showTransitions) {
            NavigationStack {
                TransitionsSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Listo") { showTransitions = false }
                        }
                    }
            }
        }
    }

    private func move(_ id: String, down: Bool) {
        guard let offset = playback.upcoming.firstIndex(where: { $0.id == id }) else { return }
        playback.moveUpcoming(fromOffsets: IndexSet(integer: offset), toOffset: offset + (down ? 2 : -1))
    }

    private var controls: some View {
        HStack(spacing: 6) {
            PlayerModeButton(shuffle: true, showTitle: true)
                .openfyGlass(Capsule(), interactive: true)
            PlayerModeButton(shuffle: false, showTitle: true)
                .openfyGlass(Capsule(), interactive: true)
            Button { showTransitions = true } label: {
                PlayerControlLabel(title: "Mixup", symbol: "sparkles")
                    .foregroundStyle(settings.isTransitionsActive ? colors.accentText : colors.text)
            }
            .accessibilityLabel("Mixup")
            .accessibilityValue(settings.isTransitionsActive ? "Activado" : "Desactivado")
            .openfyGlass(Capsule(), interactive: true)
        }
        .buttonStyle(.plain)
    }

    private func song(_ track: Track) -> some View {
        HStack(spacing: 10) {
            ArtworkView(source: track.artwork, resolution: .sized(40), cornerRadius: 6)
                .frame(width: 40, height: 40).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(.subheadline.weight(.semibold))
                Text(track.artistLine).font(.caption)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
