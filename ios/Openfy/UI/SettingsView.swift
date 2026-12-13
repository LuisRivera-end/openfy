import SwiftUI

/// Settings screen showing offline storage usage, bulk clear action, and app version info.
struct SettingsView: View {
    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var themeStore: ThemeStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var usedBytes: Int64 = 0
    @State private var showClearConfirmation = false
    @State private var isClearing = false

    private var downloadedCount: Int {
        library.downloads.values.filter { $0.downloadState == .ready }.count
    }

    private var activeOrReadyCount: Int {
        library.downloads.values.filter { $0.downloadState != .removed }.count
    }

    private var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: usedBytes, countStyle: .file)
    }

    private var appVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "—"
    }

    private var buildNumber: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "—"
    }

    private var downloadStatesById: [String: DownloadState] {
        library.downloads.mapValues(\.downloadState)
    }

    private var clearConfirmationMessage: String {
        let count = max(downloadedCount, activeOrReadyCount)
        if count == 1 {
            return "Se borrará 1 canción descargada del iPhone. Las favoritas y las de tus listas seguirán en tu biblioteca."
        }
        return "Se borrarán \(count) canciones descargadas del iPhone. Las favoritas y las de tus listas seguirán en tu biblioteca."
    }

    var body: some View {
        List {
            Section("Personalización") {
                NavigationLink {
                    PersonalizationView()
                } label: {
                    HStack(spacing: Theme.Spacing.sm) {
                        Image(systemName: "paintpalette.fill")
                            .font(.body)
                            .foregroundStyle(colors.accent)
                            .frame(width: 28)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Tema y colores")
                                .font(Theme.Typography.rowTitle)
                                .foregroundStyle(colors.text)

                            Text("\(themeStore.style.displayName) · \(themeStore.mode.displayName)")
                                .font(Theme.Typography.caption)
                                .foregroundStyle(colors.textMuted)
                        }
                    }
                    .frame(minHeight: Theme.Size.minTouchTarget)
                }
                .listRowBackground(colors.surface)
                .listRowSeparatorTint(colors.line)
                .accessibilityLabel("Tema y colores, \(themeStore.style.displayName), \(themeStore.mode.displayName)")
            }

            Section("Almacenamiento") {
                HStack {
                    Text("Descargas")
                        .font(Theme.Typography.rowTitle)
                        .foregroundStyle(colors.text)

                    Spacer(minLength: Theme.Spacing.xs)

                    Text(formattedSize)
                        .font(Theme.Typography.rowSubtitle)
                        .foregroundStyle(colors.textMuted)
                }
                .frame(minHeight: Theme.Size.minTouchTarget)
                .listRowBackground(colors.surface)
                .listRowSeparatorTint(colors.line)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Descargas: \(formattedSize)")

                Button(role: .destructive) {
                    showClearConfirmation = true
                } label: {
                    HStack {
                        Text(isClearing ? "Borrando descargas…" : "Borrar todas las descargas")
                            .font(Theme.Typography.rowTitle)
                        Spacer()
                        if isClearing {
                            ProgressView()
                                .tint(colors.danger)
                        }
                    }
                    .frame(minHeight: Theme.Size.minTouchTarget)
                    .contentShape(Rectangle())
                }
                .disabled(isClearing || (activeOrReadyCount == 0 && usedBytes == 0))
                .listRowBackground(colors.surface)
                .listRowSeparatorTint(colors.line)
            }

            Section("Acerca de") {
                HStack {
                    Text("Versión")
                        .font(Theme.Typography.rowTitle)
                        .foregroundStyle(colors.text)

                    Spacer(minLength: Theme.Spacing.xs)

                    Text(appVersion)
                        .font(Theme.Typography.rowSubtitle)
                        .foregroundStyle(colors.textMuted)
                }
                .frame(minHeight: Theme.Size.minTouchTarget)
                .listRowBackground(colors.surface)
                .listRowSeparatorTint(colors.line)
                .accessibilityElement(children: .combine)

                HStack {
                    Text("Compilación")
                        .font(Theme.Typography.rowTitle)
                        .foregroundStyle(colors.text)

                    Spacer(minLength: Theme.Spacing.xs)

                    Text(buildNumber)
                        .font(Theme.Typography.rowSubtitle)
                        .foregroundStyle(colors.textMuted)
                }
                .frame(minHeight: Theme.Size.minTouchTarget)
                .listRowBackground(colors.surface)
                .listRowSeparatorTint(colors.line)
                .accessibilityElement(children: .combine)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(OpenfyScreenBackground())
        .navigationTitle("Ajustes")
        .navigationBarTitleDisplayMode(.large)
        .toolbarBackground(
            colors.navBarBackgroundStyle(reduceTransparency: reduceTransparency),
            for: .navigationBar
        )
        .onAppear {
            refreshStorage()
        }
        .onChange(of: downloadStatesById) { _, _ in
            refreshStorage()
        }
        .confirmationDialog(
            "Borrar todas las descargas",
            isPresented: $showClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("Borrar todas", role: .destructive) {
                Task {
                    isClearing = true
                    await downloads.removeAll()
                    refreshStorage()
                    isClearing = false
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text(clearConfirmationMessage)
        }
    }

    private func refreshStorage() {
        usedBytes = downloads.usedBytes()
    }
}
