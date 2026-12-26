import SwiftUI

/// Refreshes offline storage bytes on demand at most once every two seconds during transfer bursts.
/// Mirrors iOS's `DownloadStorageUsage` (which lives inside the excluded `DownloadsView.swift`).
struct MacDownloadStorageUsage: ViewModifier {
    @Binding var bytes: Int64
    var active: Bool = true

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var downloads: DownloadManager
    @State private var lastScan: ContinuousClock.Instant?

    func body(content: Content) -> some View {
        content.task(id: active ? library.downloadRevision : nil) {
            guard active else { return }
            if let lastScan {
                try? await Task.sleep(until: lastScan.advanced(by: .seconds(2)), clock: .continuous)
            }
            guard !Task.isCancelled else { return }
            lastScan = .now
            let measured = await downloads.usedBytes()
            if !Task.isCancelled {
                bytes = measured
            }
        }
    }
}

/// Storage settings page displaying downloaded audio size on this Mac and bulk clear with confirmation.
struct DownloadsSettingsPage: View {
    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale

    @State private var usedBytes: Int64 = 0
    @State private var showClearConfirmation = false
    @State private var isClearing = false
    @State private var clearTask: Task<Void, Never>?

    private var downloadedCount: Int {
        _ = library.downloadRevision
        return library.downloads.values.reduce(into: 0) { count, row in
            if row.downloadState == .ready { count += 1 }
        }
    }

    private var activeOrReadyCount: Int {
        _ = library.downloadRevision
        return library.downloads.values.reduce(into: 0) { count, row in
            if row.downloadState != .removed { count += 1 }
        }
    }

    private var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: usedBytes, countStyle: .file)
    }

    static func clearConfirmationMessage(count: Int, locale: Locale = .current) -> String {
        if count == 1 {
            return AppearancePreferences.localized(
                "Se borrará 1 canción descargada de esta Mac. Las favoritas y las de tus listas seguirán en tu biblioteca.",
                locale: locale
            )
        }
        return String(
            format: AppearancePreferences.localized(
                "Se borrarán %lld canciones descargadas de esta Mac. Las favoritas y las de tus listas seguirán en tu biblioteca.",
                locale: locale
            ),
            count
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                SettingsSectionCard(
                    "Almacenamiento sin conexión",
                    footer: "Las canciones descargadas se guardan en esta Mac junto con sus portadas y letras para escucharlas sin conexión."
                ) {
                    VStack(spacing: 0) {
                        HStack(spacing: Theme.Spacing.sm) {
                            Image(systemName: "arrow.down.circle")
                                .font(.title3)
                                .foregroundStyle(colors.accent)
                                .frame(width: 28)
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Descargas")
                                    .appFont(.rowTitle)
                                    .foregroundStyle(colors.text)
                                Text(downloadedSummary)
                                    .appFont(.caption)
                                    .foregroundStyle(colors.secondaryForeground)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Text(verbatim: formattedSize)
                                .appFont(.rowTitle.monospacedDigit())
                                .foregroundStyle(colors.text)
                        }
                        .padding(Theme.Spacing.md)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Descargas: \(formattedSize), \(downloadedSummary)")

                        OpenfyDivider()

                        HStack(spacing: Theme.Spacing.sm) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(isClearing ? "Borrando descargas…" : "Borrar todas las descargas")
                                    .appFont(.rowTitle)
                                    .foregroundStyle(canClear ? colors.danger : colors.secondaryForeground)
                                Text("Libera espacio en esta Mac sin quitar canciones de tus favoritas ni playlists.")
                                    .appFont(.caption)
                                    .foregroundStyle(colors.secondaryForeground)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            if isClearing {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(colors.danger)
                            }

                            Button("Borrar todas", role: .destructive) {
                                showClearConfirmation = true
                            }
                            .buttonStyle(.bordered)
                            .tint(colors.danger)
                            .disabled(!canClear)
                            .accessibilityIdentifier(SettingsIdentifiers.downloadsClearAll)
                        }
                        .padding(Theme.Spacing.md)
                    }
                }
            }
            .padding(Theme.Spacing.lg)
        }
        .background(OpenfyScreenBackground())
        .modifier(MacDownloadStorageUsage(bytes: $usedBytes))
        .confirmationDialog(
            "Borrar todas las descargas",
            isPresented: $showClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("Borrar todas", role: .destructive) {
                clearAllDownloads()
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text(Self.clearConfirmationMessage(count: max(downloadedCount, activeOrReadyCount), locale: locale))
        }
        .onDisappear {
            clearTask?.cancel()
            clearTask = nil
        }
    }

    private var canClear: Bool {
        !isClearing && (activeOrReadyCount > 0 || usedBytes > 0)
    }

    private var downloadedSummary: String {
        if downloadedCount == 1 {
            return AppearancePreferences.localized("1 canción en esta Mac", locale: locale)
        }
        return String(
            format: AppearancePreferences.localized("%lld en esta Mac", locale: locale),
            downloadedCount
        )
    }

    private func clearAllDownloads() {
        isClearing = true
        clearTask?.cancel()
        clearTask = Task { @MainActor in
            defer {
                isClearing = false
                clearTask = nil
            }
            await downloads.removeAll()
            guard !Task.isCancelled else { return }
            usedBytes = await downloads.usedBytes()
        }
    }
}
