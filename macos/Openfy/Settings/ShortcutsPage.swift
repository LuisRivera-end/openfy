import SwiftUI

/// Entry displayed in the macOS keyboard and mouse shortcuts guide.
struct ShortcutGuideEntry: Identifiable, Hashable, Sendable {
    enum Group: String, CaseIterable, Sendable {
        case playback = "Reproducción"
        case navigation = "Navegación"
        case windows = "Ventanas y biblioteca"
    }

    let id: String
    let keys: String
    let label: String
    let group: Group

    init(id: String? = nil, keys: String, label: String, group: Group = .playback) {
        self.id = id ?? "\(group.rawValue)-\(keys)-\(label)"
        self.keys = keys
        self.label = label
        self.group = group
    }
}

/// Keyboard and mouse shortcuts guide in Settings (`struct ShortcutsPage: View { init() }`).
/// Reads the `mac` guide from bundled `shortcuts-contract.json` when present, falls back to the
/// macOS specification guide until block C3 expands `ShortcutRouter` and the contract, and accepts
/// an explicit list parameter so callers or tests can pass a custom guide directly.
struct ShortcutsPage: View {
    private static let resolvedDefaultSections: [(group: ShortcutGuideEntry.Group, items: [ShortcutGuideEntry])] =
        group(loadContractGuide() ?? defaultMacGuide)

    private let sections: [(group: ShortcutGuideEntry.Group, items: [ShortcutGuideEntry])]
    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale
    @Environment(\.displayScale) private var displayScale

    init() {
        self.sections = Self.resolvedDefaultSections
    }

    init(entries: [ShortcutGuideEntry]) {
        self.sections = Self.group(entries)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                Text("Funcionan mientras una ventana de Openfy tiene el foco y no estás escribiendo en un campo de texto.")
                    .appFont(.footnote)
                    .foregroundStyle(colors.secondaryForeground)

                ForEach(sections, id: \.group) { section in
                    SettingsSectionCard(LocalizedStringKey(section.group.rawValue)) {
                        VStack(spacing: 0) {
                            ForEach(Array(section.items.enumerated()), id: \.element.id) { index, item in
                                if index > 0 {
                                    OpenfyDivider()
                                }
                                shortcutRow(item)
                            }
                        }
                    }
                }
            }
            .padding(Theme.Spacing.lg)
        }
        .background(OpenfyScreenBackground())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(SettingsIdentifiers.shortcutsList)
    }

    private static func group(_ entries: [ShortcutGuideEntry]) -> [(group: ShortcutGuideEntry.Group, items: [ShortcutGuideEntry])] {
        ShortcutGuideEntry.Group.allCases.compactMap { group in
            let items = entries.filter { $0.group == group }
            return items.isEmpty ? nil : (group, items)
        }
    }

    private func shortcutRow(_ item: ShortcutGuideEntry) -> some View {
        let hairline = 1.0 / max(displayScale, 1.0)
        return HStack(spacing: Theme.Spacing.md) {
            Text(LocalizedStringKey(item.label))
                .appFont(.rowTitle)
                .foregroundStyle(colors.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Theme.Spacing.md)
            Text(verbatim: item.keys)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(colors.text)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: colors.style == .minimal ? 4 : 7, style: .continuous)
                        .fill(colors.raised)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: colors.style == .minimal ? 4 : 7, style: .continuous)
                        .strokeBorder(colors.line, lineWidth: colors.style == .minimal ? hairline : 1)
                )
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, 10)
        .frame(minHeight: ShellMetrics.minClickTarget)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: "\(AppearancePreferences.localized(item.label, locale: locale)), \(item.keys)"))
    }

    // MARK: - Contract loading & macOS default guide

    private struct ContractRoot: Decodable {
        struct MacSection: Decodable {
            struct GuideItem: Decodable {
                let keys: String
                let label: String
            }
            let guide: [GuideItem]?
        }
        let mac: MacSection?
    }

    /// Reads the `mac.guide` array from `shortcuts-contract.json` once block C3 publishes it.
    static func loadContractGuide(bundle: Bundle = .main) -> [ShortcutGuideEntry]? {
        guard let url = bundle.url(forResource: "shortcuts-contract", withExtension: "json", subdirectory: "fixtures")
            ?? bundle.url(forResource: "shortcuts-contract", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let contract = try? JSONDecoder().decode(ContractRoot.self, from: data),
              let items = contract.mac?.guide,
              !items.isEmpty else {
            return nil
        }
        return items.enumerated().map { index, item in
            ShortcutGuideEntry(
                id: "contract-\(index)",
                keys: item.keys,
                label: item.label,
                group: classifyGroup(label: item.label, keys: item.keys)
            )
        }
    }

    private static func classifyGroup(label: String, keys: String) -> ShortcutGuideEntry.Group {
        let lower = label.lowercased()
        if lower.contains("buscar") || lower.contains("página") || lower.contains("volver") || lower.contains("siguiente página") {
            return .navigation
        }
        if lower.contains("big picture") || lower.contains("minirreproductor") || lower.contains("panel")
            || lower.contains("ajustes") || lower.contains("playlist") || lower.contains("importar") {
            return .windows
        }
        return .playback
    }

    /// Matches the macOS shortcut specification (`docs/superpowers/specs/2026-12-25-macos-nativo-design.md`).
    static let defaultMacGuide: [ShortcutGuideEntry] = [
        .init(keys: "Espacio · K", label: "Reproducir o pausar", group: .playback),
        .init(keys: "⌘→ · ⌘←", label: "Siguiente o anterior canción", group: .playback),
        .init(keys: "⇧→ · ⇧←", label: "Avanzar o retroceder 10 s", group: .playback),
        .init(keys: "⌘↑ · ⌘↓", label: "Subir o bajar el volumen", group: .playback),
        .init(keys: "M", label: "Silenciar o reactivar el sonido", group: .playback),
        .init(keys: "A", label: "Activar o desactivar el aleatorio", group: .playback),
        .init(keys: "R", label: "Cambiar la repetición", group: .playback),
        .init(keys: "F", label: "Añadir o quitar de favoritos", group: .playback),
        .init(keys: "C", label: "Mostrar u ocultar la cola", group: .playback),
        .init(keys: "L", label: "Mostrar u ocultar la letra", group: .playback),

        .init(keys: "⌘K · ⌘F", label: "Buscar", group: .navigation),
        .init(keys: "⌘[ · botón lateral trasero", label: "Volver a la página anterior", group: .navigation),
        .init(keys: "⌘] · botón lateral delantero", label: "Ir a la página siguiente", group: .navigation),

        .init(keys: "B · ⌃⌘F", label: "Abrir o cerrar Big Picture", group: .windows),
        .init(keys: "⌥⌘M", label: "Abrir o cerrar el minirreproductor", group: .windows),
        .init(keys: "⌘N", label: "Crear playlist", group: .windows),
        .init(keys: "⌘O", label: "Importar archivos de audio", group: .windows),
        .init(keys: "⌘,", label: "Abrir Ajustes", group: .windows),
        .init(keys: "Esc", label: "Salir de Big Picture o cerrar el panel", group: .windows),
    ]
}
