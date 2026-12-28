import Foundation

/// Suaviza el sonido de la voz de Alfred: más cálida, sin golpes de volumen y a un nivel tranquilo.
public enum VoiceTone {
    static let loudness: Float = 0.045

    public static func soften(_ samples: [Float], sampleRate: Int) -> [Float] {
        guard !samples.isEmpty, sampleRate > 0 else { return samples }

        // Rebaja los agudos: deja un 40 % del sonido original y un 60 % sin lo que pasa de 2.500 Hz.
        let memory = Float(exp(-2 * Double.pi * 2500 / Double(sampleRate)))
        var low: Float = 0
        var output = samples.map { sample -> Float in
            low = (1 - memory) * sample + memory * low
            return 0.4 * sample + 0.6 * low
        }

        // Acerca las sílabas fuertes a las flojas.
        var energy: Float = 0
        let envelope = output.map { sample -> Float in
            energy = 0.002 * sample * sample + 0.998 * energy
            return energy.squareRoot() + 0.0001
        }
        let strongest = envelope.max() ?? 1
        for index in output.indices { output[index] *= pow(envelope[index] / strongest + 0.05, -0.3) }

        let peak = output.reduce(0) { max($0, abs($1)) }
        guard peak > 0 else { return output }
        for index in output.indices { output[index] = tanh(output[index] / peak * 1.2) }

        let power = output.reduce(0) { $0 + $1 * $1 } / Float(output.count)
        let gain = loudness / power.squareRoot()
        return output.map { $0 * gain }
    }
}
