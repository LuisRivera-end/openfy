import Combine
import Foundation

enum Equalizer {
    static let frequencies = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

    static func snap(_ db: Double) -> Double {
        guard db.isFinite else { return 0 }
        return floor(min(12, max(-12, db)) * 2 + 0.5) / 2
    }

    enum Filter: String { case low = "lowshelf", peak = "peaking", high = "highshelf" }

    static func coefficients(band: Int, db: Double, rate: Double) -> SIMD8<Float> {
        coefficients(filter: band == 0 ? .low : (band == 9 ? .high : .peak),
                     hz: frequencies[band], db: db, rate: rate)
    }

    // Normalized RBJ coefficients in b0, b1, b2, a1, a2 order. Both shelves use S = 1.
    static func coefficients(filter: Filter, hz: Int, db: Double, rate: Double, shelfQ: Double = 1 / sqrt(2.0)) -> SIMD8<Float> {
        let w = 2 * Double.pi * min(Double(hz) / rate, 0.4995)
        let a = pow(10.0, db / 40)
        let c = cos(w)
        let b0, b1, b2, a0, a1, a2: Double
        if filter != .peak {
            let sign = filter == .low ? 1.0 : -1.0
            let k = sqrt(a) * sin(w) / shelfQ
            let p = a + 1
            let m = a - 1
            b0 = a * (p - sign * m * c + k)
            b1 = 2 * a * (sign * m - p * c)
            b2 = a * (p - sign * m * c - k)
            a0 = p + sign * m * c + k
            a1 = -2 * (sign * m + p * c)
            a2 = p + sign * m * c - k
        } else {
            let alpha = sin(w) / (2 * 1.41)
            b0 = 1 + alpha * a
            b1 = -2 * c
            b2 = 1 - alpha * a
            a0 = 1 + alpha / a
            a1 = -2 * c
            a2 = 1 - alpha / a
        }
        return SIMD8(Float(b0 / a0), Float(b1 / a0), Float(b2 / a0),
                     Float(a1 / a0), Float(a2 / a0), 0, 0, 0)
    }
}

@MainActor
final class EqualizerSettings: ObservableObject {
    static let shared = EqualizerSettings()
    private let defaults: UserDefaults

    @Published var enabled: Bool { didSet { store(enabled, "enabled") } }
    @Published var normalizeVolume: Bool { didSet { store(normalizeVolume, "normalizeVolume") } }
    @Published private(set) var presetId: String { didSet { store(presetId, "presetId") } }
    @Published private(set) var gains: [Double] { didSet { store(gains, "gains") } }
    @Published private(set) var preamp: Double { didSet { store(preamp, "preamp") } }
    @Published private(set) var customPresets: [EqualizerPreset] {
        didSet { store(try? JSONEncoder().encode(customPresets), "customPresets") }
    }

    private func store(_ value: Any?, _ key: String) {
        defaults.set(value, forKey: "openfy.eq.\(key).v1")
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.bool(forKey: "openfy.eq.enabled.v1")
        normalizeVolume = defaults.bool(forKey: "openfy.eq.normalizeVolume.v1")
        let data = defaults.data(forKey: "openfy.eq.customPresets.v1") ?? Data()
        let decoded = (try? JSONDecoder().decode([EqualizerPreset].self, from: data)) ?? []
        var ids = Set<String>()
        let saved = decoded.prefix(12).compactMap { preset -> EqualizerPreset? in
            guard preset.id.hasPrefix("custom-"), preset.gains.count == 10,
                  !preset.name.isEmpty, ids.insert(preset.id).inserted else { return nil }
            return EqualizerPreset(id: preset.id, name: preset.name,
                                   gains: preset.gains.map(Equalizer.snap), preamp: Equalizer.snap(preset.preamp))
        }
        customPresets = saved
        let id = defaults.string(forKey: "openfy.eq.presetId.v1") ?? "flat"
        let selected = (saved + EqualizerPreset.builtIns).first { $0.id == id }
        presetId = selected?.id ?? "manual"
        let raw = defaults.array(forKey: "openfy.eq.gains.v1") as? [Double] ?? []
        gains = selected?.gains ?? (raw.count == 10 ? raw.map(Equalizer.snap) : Array(repeating: 0, count: 10))
        preamp = selected?.preamp ?? Equalizer.snap(defaults.double(forKey: "openfy.eq.preamp.v1"))
    }

    var activeCustom: EqualizerPreset? { customPresets.first { $0.id == presetId } }
    var presetName: String {
        activeCustom?.name ?? EqualizerPreset.builtIns.first { $0.id == presetId }?.name ?? "Manual"
    }

    func select(_ preset: EqualizerPreset) {
        gains = preset.gains
        preamp = preset.preamp
        presetId = preset.id
        enabled = true
    }

    func setBand(_ index: Int, db: Double) {
        guard gains.indices.contains(index) else { return }
        let value = Equalizer.snap(db)
        guard gains[index] != value || presetId != "manual" || !enabled else { return }
        gains[index] = value
        presetId = "manual"
        enabled = true
    }

    func setPreamp(_ db: Double) {
        preamp = Equalizer.snap(db)
        presetId = "manual"
        enabled = true
    }

    func reset() {
        gains = EqualizerPreset.builtIns[0].gains
        preamp = 0
        presetId = "flat"
    }

    enum NameError: String, LocalizedError {
        case empty = "Escribe un nombre."
        case full = "Puedes guardar hasta 12 preajustes."
        case duplicate = "Ya tienes un preajuste con ese nombre."
        case missing = "Ese preajuste ya no existe."
        var errorDescription: String? { rawValue }
    }

    func save(_ raw: String, replacing id: String? = nil) throws {
        if id == nil && customPresets.count >= 12 { throw NameError.full }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var name = ""
        for character in trimmed {
            guard name.utf16.count + String(character).utf16.count <= 40 else { break }
            name.append(character)
        }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw NameError.empty }
        func key(_ value: String) -> String {
            value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es_MX"))
        }
        let reserved = (customPresets + EqualizerPreset.builtIns).filter { $0.id != id }
        guard key(name) != key("Manual"), !reserved.contains(where: { key($0.name) == key(name) })
        else { throw NameError.duplicate }
        if let id {
            guard let index = customPresets.firstIndex(where: { $0.id == id }) else { throw NameError.missing }
            customPresets[index].name = name
        } else {
            let preset = EqualizerPreset(id: "custom-" + UUID().uuidString, name: name, gains: gains, preamp: preamp)
            customPresets.append(preset)
            select(preset)
        }
    }

    func delete(_ id: String) {
        customPresets.removeAll { $0.id == id }
        if presetId == id { presetId = "manual" }
    }
}
