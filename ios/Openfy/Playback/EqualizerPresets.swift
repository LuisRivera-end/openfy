import Foundation

struct EqualizerPreset: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    let gains: [Double]
    var preamp: Double = 0

    static let builtIns: [EqualizerPreset] = [
        .init(id: "flat", name: "Plano", gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        .init(id: "acoustic", name: "Acústico", gains: [4, 4, 3, 1, 2, 2, 3, 3, 3, 2]),
        .init(id: "bass-booster", name: "Aumentar graves", gains: [6, 5, 4, 2, 1, 0, 0, 0, 0, 0]),
        .init(id: "bass-reducer", name: "Reducir graves", gains: [-6, -5, -4, -2, -1, 0, 0, 0, 0, 0]),
        .init(id: "classical", name: "Clásica", gains: [2, 1, 0, 0, 0, 0, -1, -2, -2, -3]),
        .init(id: "dance", name: "Dance", gains: [6, 5, 3, 0, 0, -2, -1, 2, 3, 3]),
        .init(id: "deep", name: "Profundo", gains: [4, 3, 2, 1, 0, -1, -2, -3, -4, -5]),
        .init(id: "electronic", name: "Electrónica", gains: [5, 4, 1, 0, -2, 2, 1, 1, 4, 5]),
        .init(id: "hip-hop", name: "Hip-Hop", gains: [5, 4, 1, 3, -1, -1, 1, -1, 2, 3]),
        .init(id: "jazz", name: "Jazz", gains: [3, 2, 1, 2, -2, -2, 0, 1, 2, 3]),
        .init(id: "late-night", name: "Noche", gains: [4, 4, 3, 3, 2, 1, 0, -1, -1, 0]),
        .init(id: "latin", name: "Latina", gains: [3, 2, 0, 0, -1, -1, -1, 0, 3, 4]),
        .init(id: "loudness", name: "Sonoridad", gains: [6, 4, 1, 0, -1, 0, -1, 0, 3, 5]),
        .init(id: "lounge", name: "Lounge", gains: [-3, -1, 1, 2, 4, 3, 1, -1, 2, 1]),
        .init(id: "piano", name: "Piano", gains: [2, 1, 0, 2, 3, 1, 2, 3, 3, 2]),
        .init(id: "pop", name: "Pop", gains: [-1, 1, 3, 4, 3, 0, -1, -1, -1, -1]),
        .init(id: "rnb", name: "R&B", gains: [3, 6, 5, 1, -2, -1, 2, 2, 3, 3]),
        .init(id: "rock", name: "Rock", gains: [5, 4, 3, 1, -1, -1, 1, 3, 4, 5]),
        .init(id: "small-speakers", name: "Altavoces pequeños", gains: [6, 6, 5, 3, 1, 0, -1, -1, -1, -2]),
        .init(id: "spoken-word", name: "Voz hablada", gains: [-3, -2, 0, 2, 4, 5, 5, 4, 2, 0]),
        .init(id: "treble-booster", name: "Aumentar agudos", gains: [0, 0, 0, 0, 0, 1, 3, 4, 5, 6]),
        .init(id: "treble-reducer", name: "Reducir agudos", gains: [0, 0, 0, 0, 0, -1, -3, -4, -5, -6]),
        .init(id: "vocal-booster", name: "Aumentar voces", gains: [-2, -3, -3, 1, 4, 5, 5, 3, 1, 0]),
    ]
}
