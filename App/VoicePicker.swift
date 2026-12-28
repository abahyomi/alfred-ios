import AVFoundation
import SwiftUI

/// Lista las voces en español del dispositivo y deja oír cada una al tocarla.
struct VoicePicker: View {
    let assistant: Assistant

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var voices: [AVSpeechSynthesisVoice] = []
    @State private var choice = Speaker.chosenVoice

    var body: some View {
        NavigationStack {
            List {
                Section {
                    row("Automática", detail: "La masculina más natural", identifier: nil)
                    ForEach(voices, id: \.identifier) { voice in
                        row(voice.name, detail: detail(voice), identifier: voice.identifier)
                    }
                } footer: {
                    Text("Puedes descargar más voces gratis en \(settingsPath). Las de Siri no están disponibles para otras apps.")
                }
            }
            .navigationTitle("Voz de Alfred")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } }
            }
        }
        // Al volver de Ajustes puede haber voces nuevas.
        .onChange(of: phase, initial: true) { voices = Speaker.voices }
    }

    private func row(_ name: String, detail: String, identifier: String?) -> some View {
        Button {
            choice = identifier
            assistant.chooseVoice(identifier)
        } label: {
            HStack {
                VStack(alignment: .leading) {
                    Text(name).foregroundStyle(Color.primary)
                    Text(detail).font(.footnote).foregroundStyle(Color.secondary)
                }
                Spacer()
                if choice == identifier { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
        }
        .accessibilityAddTraits(choice == identifier ? .isSelected : [])
    }

    private func detail(_ voice: AVSpeechSynthesisVoice) -> String {
        let country = Locale(identifier: voice.language).region
            .flatMap { Locale(identifier: "es").localizedString(forRegionCode: $0.identifier) }
        let gender: String? = switch voice.gender {
        case .male: "masculina"
        case .female: "femenina"
        default: nil
        }
        let quality: String? = switch voice.quality {
        case .premium: "premium"
        case .enhanced: "mejorada"
        default: nil
        }
        return [country, gender, quality].compactMap { $0 }.joined(separator: ", ")
    }

    /// Cambió de nombre en iOS 26.
    private var settingsPath: String {
        if #available(iOS 26, *) { return "Ajustes > Accesibilidad > Lectura y voz > Voces" }
        return "Ajustes > Accesibilidad > Contenido leído > Voces"
    }
}
