import Foundation
import SwiftUI

/// Persisted appearance store for Openfy on iOS.
///
/// Uses the same preference keys as Android (`theme`, `themeMode`, `themeColors`) and applies
/// tolerant migration aligned with `tests/fixtures/theme-migration-contract.json` (`material`
/// does not exist on iOS and falls back to `.classic`).
@MainActor
final class ThemeStore: ObservableObject {
    static let styleKey = "theme"
    static let modeKey = "themeMode"
    static let colorsKey = "themeColors"

    @Published private(set) var style: ThemeStyle
    @Published private(set) var mode: ThemeMode
    @Published private(set) var colors: [ThemeStyle: ColorSelection]

    #if os(macOS)
    /// Applies `NSApp.appearance` in the same run-loop turn as `mode` updates so SwiftUI merges
    /// appearance and palette changes into a single transaction instead of two full-window passes.
    var appliesAppearanceOnModeChange = false
    #endif

    private let defaults: UserDefaults
    private let colorPersistDebounceNanoseconds: UInt64
    private var pendingColorPersistTask: Task<Void, Never>?

    init(
        defaults: UserDefaults = .standard,
        colorPersistDebounceNanoseconds: UInt64 = 300_000_000
    ) {
        self.defaults = defaults
        self.colorPersistDebounceNanoseconds = colorPersistDebounceNanoseconds
        let rawStyle = defaults.string(forKey: Self.styleKey)
        let rawMode = defaults.string(forKey: Self.modeKey)
        let rawColors = defaults.string(forKey: Self.colorsKey)

        self.style = Self.migrateStyleId(rawStyle) ?? .classic
        self.mode = Self.migrateMode(rawMode)
        self.colors = Self.parseThemeColorsJSON(rawColors)
    }

    /// SwiftUI colour scheme override (`nil` when `mode == .system`).
    var preferredColorScheme: ColorScheme? {
        mode.preferredColorScheme
    }

    /// Updates the active theme style and persists it.
    func select(style: ThemeStyle) {
        if defaults.string(forKey: Self.styleKey) != style.rawValue {
            defaults.set(style.rawValue, forKey: Self.styleKey)
        }
        guard self.style != style else { return }
        self.style = style
    }

    /// Updates the active appearance mode and persists it.
    func select(mode: ThemeMode) {
        if defaults.string(forKey: Self.modeKey) != mode.rawValue {
            defaults.set(mode.rawValue, forKey: Self.modeKey)
        }
        guard self.mode != mode else { return }
        #if os(macOS)
        if appliesAppearanceOnModeChange {
            mode.applyToActiveWindows()
        }
        #endif
        self.mode = mode
    }

    /// Assigns a preset colour to a colourable style and persists the `themeColors` map.
    /// Classic and unknown preset ids are ignored.
    func select(preset: String, for style: ThemeStyle) {
        guard style.supportsColor else { return }
        guard Palette.presets.contains(where: { $0.id == preset }) else { return }
        guard colors[style] != .preset(preset) else { return }
        colors[style] = .preset(preset)
        cancelPendingColorPersist()
        persistColors()
    }

    /// Assigns a custom `#RRGGBB` colour to a colourable style and persists the `themeColors` map.
    /// Classic and invalid hex strings are ignored.
    /// When `debouncePersist` is `true` (e.g. live `ColorPicker` dragging), `colors` publishes
    /// immediately in memory while `UserDefaults` writes are coalesced by ~300 ms.
    func select(custom hex: String, for style: ThemeStyle, debouncePersist: Bool = false) {
        guard style.supportsColor else { return }
        guard let normalized = Palette.normalizeSeed(hex) else { return }
        if colors[style] == .custom(normalized) {
            if !debouncePersist {
                flushPendingPersistence()
            }
            return
        }
        colors[style] = .custom(normalized)
        if debouncePersist {
            schedulePersistColors()
        } else {
            cancelPendingColorPersist()
            persistColors()
        }
    }

    /// Flushes any debounced `themeColors` write to `UserDefaults` immediately.
    func flushPendingPersistence() {
        guard pendingColorPersistTask != nil else { return }
        cancelPendingColorPersist()
        persistColors()
    }

    /// Returns the active colour selection for a style, defaulting to Lila.
    func selection(for style: ThemeStyle) -> ColorSelection {
        colors[style] ?? .defaultSelection
    }

    /// Resolves the full colour token set for the current style, mode and environment colour scheme.
    func palette(for colorScheme: ColorScheme) -> OpenfyColors {
        OpenfyColors.resolve(
            style: style,
            mode: mode,
            colorScheme: colorScheme,
            selection: colors[style]
        )
    }

    private func schedulePersistColors() {
        pendingColorPersistTask?.cancel()
        let delay = colorPersistDebounceNanoseconds
        pendingColorPersistTask = Task { @MainActor [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled, let self else { return }
            self.pendingColorPersistTask = nil
            self.persistColors()
        }
    }

    private func cancelPendingColorPersist() {
        pendingColorPersistTask?.cancel()
        pendingColorPersistTask = nil
    }

    private func persistColors() {
        defaults.set(Self.serializeThemeColors(colors), forKey: Self.colorsKey)
    }

    // MARK: - Migration & JSON contract

    /// Migrates a stored theme id using the non-Android (`web`) rules of `theme-migration-contract.json`.
    /// Unknown ids and Android-only `material` / `lilac-material` return `nil` so callers fall back to `.classic`.
    nonisolated static func migrateStyleId(_ value: String?) -> ThemeStyle? {
        guard let value else { return nil }
        if let legacy = themeStoreLegacyStyleIds[value] {
            return legacy
        }
        return ThemeStyle(rawValue: value)
    }

    /// Normalises a stored appearance mode; unknown or missing values default to `.system`.
    nonisolated static func migrateMode(_ value: String?) -> ThemeMode {
        guard let value, let parsed = ThemeMode(rawValue: value) else {
            return .system
        }
        return parsed
    }

    /// Parses a `themeColors` JSON string, dropping unknown styles (including `classic` and `material`)
    /// and invalid colour choices.
    nonisolated static func parseThemeColorsJSON(_ raw: String?) -> [ThemeStyle: ColorSelection] {
        guard let raw else { return [:] }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return [:] }
        guard let json = try? JSONSerialization.jsonObject(with: data, options: []) else {
            return [:]
        }
        if let object = json as? [String: Any] {
            return parseThemeColorsObject(object)
        }
        return [:]
    }

    /// Parses a decoded JSON dictionary into validated per-style `ColorSelection` values.
    nonisolated static func parseThemeColorsObject(_ object: [String: Any]) -> [ThemeStyle: ColorSelection] {
        var result: [ThemeStyle: ColorSelection] = [:]
        for style in themeStoreColorableStyles {
            guard let entry = object[style.rawValue] as? [String: Any] else { continue }
            if let choice = normalizeColorSelection(entry) {
                result[style] = choice
            }
        }
        return result
    }

    /// Serialises validated per-style colour choices into the shared `themeColors` JSON format.
    nonisolated static func serializeThemeColors(_ colors: [ThemeStyle: ColorSelection]) -> String {
        var root: [String: [String: String]] = [:]
        for style in themeStoreColorableStyles {
            guard let choice = colors[style] else { continue }
            switch choice {
            case .preset(let id):
                if Palette.presets.contains(where: { $0.id == id }) {
                    root[style.rawValue] = ["preset": id]
                }
            case .custom(let hex):
                if let normalized = Palette.normalizeSeed(hex) {
                    root[style.rawValue] = ["custom": normalized]
                }
            }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }

    private nonisolated static func normalizeColorSelection(_ entry: [String: Any]) -> ColorSelection? {
        if let preset = entry["preset"] as? String,
           Palette.presets.contains(where: { $0.id == preset }) {
            return .preset(preset)
        }
        if let custom = entry["custom"] as? String,
           let normalized = Palette.normalizeSeed(custom) {
            return .custom(normalized)
        }
        return nil
    }
}

private let themeStoreLegacyStyleIds: [String: ThemeStyle] = [
    "lilac-glass": .glass,
    "lilac-clay": .clay,
    "lilac-minimal": .minimal,
]

private let themeStoreColorableStyles: [ThemeStyle] = [.glass, .clay, .minimal]

// MARK: - SwiftUI Environment

private struct OpenfyColorsEnvironmentKey: EnvironmentKey {
    static let defaultValue: OpenfyColors = .classicDark
}

extension EnvironmentValues {
    var openfyColors: OpenfyColors {
        get { self[OpenfyColorsEnvironmentKey.self] }
        set { self[OpenfyColorsEnvironmentKey.self] = newValue }
    }
}
