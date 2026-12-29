import Foundation

/// Deja pasar el sonido solo cuando alguien habla cerca, con un poco de lo anterior para no comerse el principio.
/// Así, esperar el nombre casi no gasta batería. Es el mismo que Windows/core/gate.js.
public struct SoundGate: Sendable {
    /// Se acaba de cerrar tras un silencio.
    public private(set) var hasJustClosed = false

    private let before: Int
    private let after: Int
    private var floor: Float = 0.003
    private var recent: [[Float]] = []
    private var quiet = Int.max / 2

    public init(sampleRate: Int, before: Double = 0.6, after: Double = 2.6) {
        self.before = Int(before * Double(sampleRate))
        self.after = Int(after * Double(sampleRate))
    }

    /// Los trozos que hay que analizar; ninguno si no se oye nada.
    public mutating func pass(_ samples: [Float]) -> [[Float]] {
        let level = (samples.reduce(0) { $0 + $1 * $1 } / Float(max(1, samples.count))).squareRoot()
        // El ruido de fondo se aprende deprisa si baja y despacio si sube.
        floor += (level - floor) * (level < floor ? 0.3 : 0.004)
        let wasOpen = quiet < after
        quiet = level > max(0.0025, floor * 2.2) ? 0 : min(quiet, Int.max / 2) + samples.count
        let isOpen = quiet < after
        hasJustClosed = wasOpen && !isOpen
        recent.append(samples)
        guard isOpen else {
            while recent.reduce(0, { $0 + $1.count }) > before { recent.removeFirst() }
            return []
        }
        defer { recent = [] }
        return recent
    }
}
