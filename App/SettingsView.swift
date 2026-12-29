import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    let assistant: Assistant

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var systemVoices: [AVSpeechSynthesisVoice] = []
    @State private var choice = Speaker.choice
    @State private var hasKey = ExaKey.saved != nil
    @State private var newKey = ""
    @State private var keyStatus: String?
    @State private var isChecking = false
    @State private var isChoosingFolder = false
    @State private var isClearing = false

    var body: some View {
        NavigationStack {
            Form {
                background
                Section {
                    NavigationLink { LessonsView(assistant: assistant) } label: {
                        LabeledContent("Lo que he aprendido", value: assistant.lessons.count.formatted())
                    }
                    LabeledContent("Inteligencia de Apple", value: Interpreter.problem == nil ? "Activa" : "No disponible")
                } footer: {
                    Text(Interpreter.problem ?? "Alfred la usa para entenderte por el sentido. Es gratis y no saca nada del dispositivo.")
                }
                sharing
                internet
                MailSettings()
                ChatSettings()
                Section {
                    row("Alfred", detail: "Tranquila y cercana", voice: .alfred(NeuralVoice.main))
                    ForEach(NeuralVoice.others, id: \.self) { number in
                        row("Voz \(number)", detail: "Masculina, incluida en Alfred", voice: .alfred(number))
                    }
                } header: {
                    Text("Voces de Alfred")
                } footer: {
                    Text("Tócalas para oírlas. Funcionan sin internet. La de Alfred es davefx, de Piper; las demás, Supertonic 3, de Supertone (licencia OpenRAIL-M).")
                }
                Section("Voces del dispositivo") {
                    ForEach(systemVoices, id: \.identifier) { voice in
                        row(voice.name, detail: detail(voice), voice: .system(voice.identifier))
                    }
                }
            }
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } }
            }
        }
        // Al volver de los ajustes de iOS puede haber voces nuevas.
        .onChange(of: phase, initial: true) { systemVoices = Speaker.systemVoices }
    }

    // MARK: - Segundo plano

    private var background: some View {
        Section {
            Toggle("Escuchar en segundo plano", isOn: Bindable(assistant).listensInBackground)
                .disabled(!assistant.listensForName)
        } footer: {
            Text("Responde a su nombre con otra app delante o la pantalla bloqueada, mientras no cierres Alfred del todo. Gasta más batería y el punto naranja del micrófono se queda encendido. Lo que oye mientras espera no sale del dispositivo.")
        }
    }

    // MARK: - Memoria compartida

    private var sharing: some View {
        Section {
            if assistant.isSharing {
                LabeledContent("Compartida", value: assistant.otherDevices.isEmpty
                    ? "Esperando a otro dispositivo" : "Con \(assistant.otherDevices.formatted(.list(type: .and).locale(Locale(identifier: "es"))))")
            }
            Button(assistant.isSharing ? "Elegir otra carpeta" : "Elegir la carpeta") { isChoosingFolder = true }
                .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
                    guard case .success(let folder) = result else { return }
                    Task { await assistant.share(in: folder) }
                }
            if assistant.isSharing {
                Button("Dejar de compartir", role: .destructive) { Task { await assistant.stopSharing() } }
                Button("Borrar la conversación en todos", role: .destructive) { isClearing = true }
                    .confirmationDialog("¿Borrar la conversación en todos tus dispositivos?", isPresented: $isClearing, titleVisibility: .visible) {
                        Button("Borrar", role: .destructive) { assistant.clearConversation() }
                    }
            }
        } header: {
            Text("Memoria compartida")
        } footer: {
            Text(assistant.sharingProblem ?? "Elige la carpeta «Alfred» de tu iCloud Drive. Alfred guarda en ella la conversación, los recordatorios, las tareas y los eventos de los próximos dos meses, para conocerlos también en tus ordenadores.")
        }
    }

    // MARK: - Internet

    private var internet: some View {
        Section {
            if hasKey {
                LabeledContent("Búsqueda con Exa", value: "Activada")
                Button("Quitar la clave", role: .destructive) {
                    _ = ExaKey.save("")
                    hasKey = false
                    keyStatus = nil
                }
            } else {
                SecureField("Clave de Exa", text: $newKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit(saveKey)
                Button(isChecking ? "Comprobando la clave…" : "Guardar la clave", action: saveKey)
                    .disabled(isChecking || newKey.trimmingCharacters(in: .whitespaces).isEmpty)
                Link("Crear una clave gratuita", destination: URL(string: "https://dashboard.exa.ai/api-keys")!)
            }
        } header: {
            Text("Búsqueda en internet")
        } footer: {
            Text(keyStatus ?? "Sin clave, Alfred responde con Wikipedia. Exa recibe tus preguntas generales, pero no tus tareas ni tu calendario.")
        }
    }

    /// Prueba la clave antes de guardarla: así un error se ve aquí y no en mitad de una conversación.
    private func saveKey() {
        let key = newKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !isChecking else { return }
        isChecking = true
        Task {
            defer { isChecking = false }
            if let problem = await OnlineAnswers.problem(withKey: key) {
                keyStatus = "No se ha guardado. \(problem)"
            } else if ExaKey.save(key) {
                hasKey = true
                newKey = ""
                keyStatus = "Funciona. Ya puedes preguntarle lo que quieras a Alfred."
            } else {
                keyStatus = "No se ha podido guardar la clave. Inténtalo de nuevo."
            }
        }
    }

    // MARK: - Voces

    private func row(_ name: String, detail: String, voice: Speaker.Voice) -> some View {
        Button {
            choice = voice
            assistant.chooseVoice(voice)
        } label: {
            HStack {
                VStack(alignment: .leading) {
                    Text(name).foregroundStyle(Color.primary)
                    Text(detail).font(.footnote).foregroundStyle(Color.secondary)
                }
                Spacer()
                if choice == voice { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
        }
        .accessibilityAddTraits(choice == voice ? .isSelected : [])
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
}
