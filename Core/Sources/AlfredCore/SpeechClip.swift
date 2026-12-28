import Foundation

/// Una frase ya convertida en sonido, con el movimiento de boca que le corresponde.
public struct SpeechClip: Sendable {
    public let samples: [Float]
    public let sampleRate: Int
    private let shapes: [MouthShape]
    /// Volumen de cada tramo de 40 ms, entre 0 y 1.
    private let levels: [Float]

    private static let step = 0.04

    public init(text: String, samples: [Float], sampleRate: Int) {
        self.samples = samples
        self.sampleRate = sampleRate
        shapes = text.split(separator: " ").flatMap { MouthShape.shapes(for: String($0)) }
        let size = max(1, Int(Double(sampleRate) * Self.step))
        let volumes = stride(from: 0, to: samples.count, by: size).map { start -> Float in
            let window = samples[start..<min(start + size, samples.count)]
            return (window.reduce(0) { $0 + $1 * $1 } / Float(window.count)).squareRoot()
        }
        let loudest = max(volumes.max() ?? 0, 0.001)
        levels = volumes.map { $0 / loudest }
    }

    public var duration: Double { Double(samples.count) / Double(max(sampleRate, 1)) }

    /// La vocal que toca según lo que se lleva dicho; en los silencios, boca cerrada.
    public func mouth(at time: Double) -> MouthShape {
        let index = Int(time / Self.step)
        guard levels.indices.contains(index), levels[index] > 0.15, !shapes.isEmpty else { return .closed }
        return shapes[min(Int(time / duration * Double(shapes.count)), shapes.count - 1)]
    }

    /// Archivo WAV de 16 bits.
    public var wav: Data {
        var data = Data(capacity: 44 + samples.count * 2)
        func append<Value: FixedWidthInteger>(_ value: Value) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); append(36 + bytes)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16))
        append(UInt16(1)); append(UInt16(1))
        append(UInt32(sampleRate)); append(UInt32(sampleRate * 2))
        append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(bytes)
        for sample in samples { append(Int16(max(-1, min(1, sample)) * 32767)) }
        return data
    }
}
