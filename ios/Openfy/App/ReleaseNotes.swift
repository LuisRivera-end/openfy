import SwiftUI

/// Entry of `shared/release-notes.json`, which is bundled with the app.
struct ReleaseNote: Decodable, Equatable, Identifiable, Sendable {
    struct Item: Decodable, Equatable, Sendable {
        let type: String
        let text: String
    }

    let version: String
    let date: String
    let summary: String?
    let items: [Item]

    var id: String { version }
}

struct PendingReleaseNotes: Equatable, Identifiable, Sendable {
    let currentVersion: String
    let releases: [ReleaseNote]
    let sinceVersion: String?

    var id: String { currentVersion }
}

/// Twin of `shared/utils/release-notes.ts`, pinned by `release-notes-contract.json`.
/// The animated intro is not available on iPhone, so notes always open as a list.
enum ReleaseNotes {
    static let lastSeenKey = "openfy.releaseNotes.lastSeen.v1"

    static let bundled: [ReleaseNote] = {
        struct Catalog: Decodable { let releases: [ReleaseNote] }
        guard let url = Bundle.main.url(forResource: "release-notes", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode(Catalog.self, from: data))?.releases ?? []
    }()

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    static func displayVersion(_ version: String, locale: Locale) -> String {
        guard version == currentVersion else { return version }
        if UpdateChannel.current.channel == .beta {
            return version + " " + String(localized: "release.beta", defaultValue: "beta", locale: locale)
        }
        guard Bundle.main.object(forInfoDictionaryKey: "OpenfyStage") as? String == "pre-release" else { return version }
        let format = String(localized: "releaseNotes.preReleaseVersion", defaultValue: "%@ pre-release", locale: locale)
        return String(format: format, locale: locale, version)
    }

    static func parse(_ value: String?) -> [Int]? {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              text.range(of: #"^[0-9]{1,5}\.[0-9]{1,5}\.[0-9]{1,5}$"#, options: .regularExpression) != nil else { return nil }
        return text.split(separator: ".").compactMap { Int($0) }
    }

    /// Every release in (lastSeen, current], newest first; only `current` without a valid history.
    static func since<T>(_ releases: [T], version: (T) -> String, lastSeen: String?, current: String) -> [T] {
        guard let now = parse(current) else { return [] }
        let seen = parse(lastSeen)
        return releases
            .compactMap { release -> (release: T, version: [Int])? in
                guard let parsed = parse(version(release)) else { return nil }
                let keep = seen.map { $0.lexicographicallyPrecedes(parsed) && !now.lexicographicallyPrecedes(parsed) }
                    ?? (parsed == now)
                return keep ? (release, parsed) : nil
            }
            .sorted { $1.version.lexicographicallyPrecedes($0.version) }
            .map(\.release)
    }

    /// Notes to present now. Without any, the current version is recorded silently; otherwise the
    /// caller records it when the sheet is dismissed.
    static func resolvePending(
        _ releases: [ReleaseNote] = bundled, current: String = currentVersion,
        hasPreviousInstall: Bool, defaults: UserDefaults
    ) -> PendingReleaseNotes? {
        guard parse(current) != nil else { return nil }
        let lastSeen = defaults.string(forKey: lastSeenKey)
        let pending = since(releases, version: \.version, lastSeen: lastSeen, current: current)
        if pending.isEmpty || (lastSeen == nil && !hasPreviousInstall) {
            if lastSeen != current { markSeen(current, defaults: defaults) }
            return nil
        }
        let since = pending.count > 1 && parse(lastSeen) != nil ? lastSeen : nil
        return PendingReleaseNotes(currentVersion: current, releases: pending, sinceVersion: since)
    }

    static func markSeen(_ version: String, defaults: UserDefaults) {
        defaults.set(version, forKey: lastSeenKey)
    }
}

/// Release entries as cards, shared by the update sheet and Ajustes → Novedades.
struct ReleaseNotesList: View {
    let releases: [ReleaseNote]
    @Environment(\.locale) private var locale
    @Environment(\.openfyColors) private var colors

    var body: some View {
        LazyVStack(alignment: .leading, spacing: Theme.Spacing.md) {
            ForEach(releases) { release in
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: "Openfy \(ReleaseNotes.displayVersion(release.version, locale: locale))")
                            .openfyFont(.titleMedium)
                            .foregroundStyle(colors.text)
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: Theme.Spacing.sm)
                        Text(verbatim: Self.date(release.date))
                            .openfyFont(.bodySmall)
                            .foregroundStyle(colors.secondaryForeground)
                    }
                    if let summary = release.summary {
                        Text(verbatim: summary)
                            .openfyFont(.bodyMedium)
                            .foregroundStyle(colors.secondaryForeground)
                    }
                    ForEach(Array(release.items.enumerated()), id: \.offset) { _, item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Self.label(item.type))
                                .openfyFont(.titleSmall)
                                .foregroundStyle(colors.accentText)
                            Text(verbatim: item.text)
                                .openfyFont(.bodyMedium)
                                .foregroundStyle(colors.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(Theme.Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .openfySurface(.surface, cornerRadius: colors.radii.card)
            }
        }
    }

    private static func label(_ type: String) -> LocalizedStringKey {
        switch type {
        case "improved": "Mejora"
        case "fixed": "Arreglo"
        default: "Nuevo"
        }
    }

    private static func date(_ value: String) -> String {
        guard let day = try? Date(value, strategy: .iso8601.year().month().day()) else { return value }
        // The entry is a calendar day, so read it in the zone it was parsed in.
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return day.formatted(style)
    }
}

/// Shown once after an update.
struct ReleaseNotesSheet: View {
    let pending: PendingReleaseNotes
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openfyColors) private var colors

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                Text("Novedades")
                    .openfyFont(.titleLarge)
                    .foregroundStyle(colors.text)
                    .accessibilityAddTraits(.isHeader)
                if let since = pending.sinceVersion {
                    Text("Esto es lo nuevo desde la \(since).")
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(colors.secondaryForeground)
                }
                ReleaseNotesList(releases: pending.releases)
            }
            .padding(Theme.Spacing.md)
        }
        .safeAreaInset(edge: .bottom) {
            Button("Entendido") { dismiss() }
                .buttonStyle(AccentPillButtonStyle())
                .padding(Theme.Spacing.md)
        }
        .background(OpenfyScreenBackground())
    }
}
