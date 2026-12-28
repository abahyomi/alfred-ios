import SwiftUI

struct ConversationView: View {
    let assistant: Assistant
    /// En el iPad hay sitio para una cara más grande, pero las líneas no deben cruzar toda la pantalla.
    @Environment(\.horizontalSizeClass) private var width
    private let readableWidth: CGFloat = 640

    @State private var draft = ""
    @Environment(\.scenePhase) private var phase
    @State private var hasNaturalVoice = true
    @State private var visibleHeight: CGFloat = 0
    @FocusState private var isWriting: Bool

    private let suggestions = [
        "¿Qué tareas tengo hoy?", "Eventos importantes", "¿Qué tiempo hace?", "Resumen del día",
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                FaceView(mode: faceMode, mouth: assistant.mouth)
                    // Con el teclado abierto, la conversación necesita el sitio.
                    .frame(height: isWriting ? 84 : (width == .regular ? 300 : 200))
                    .padding(.vertical, 8)
                    .onTapGesture(perform: assistant.toggleMicrophone)
                conversation
            }
            .animation(.snappy, value: isWriting)
            // Al volver de Ajustes puede haber una voz nueva.
            .onChange(of: phase, initial: true) { hasNaturalVoice = Speaker.hasNaturalVoice }
            .safeAreaInset(edge: .bottom) { controls }
            .navigationTitle("Alfred")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button(assistant.listensForName ? "Dejar de esperar mi nombre" : "Esperar mi nombre",
                       systemImage: assistant.listensForName ? "ear" : "ear.trianglebadge.exclamationmark") {
                    assistant.listensForName.toggle()
                }
            }
        }
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 12) {
                    if assistant.messages.isEmpty { welcome }
                    ForEach(assistant.messages) { MessageRow(message: $0) }
                }
                .padding()
                .frame(maxWidth: readableWidth)
                .frame(maxWidth: .infinity)
            }
            // Mantiene a la vista lo último cuando se abre o se cierra el teclado.
            .defaultScrollAnchor(assistant.messages.isEmpty ? .top : .bottom)
            .scrollDismissesKeyboard(.interactively)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { visibleHeight = $0 }
            // Un mensaje nuevo o el teclado, que cambia la altura, pueden tapar lo último.
            .task(id: ScrollTrigger(messages: assistant.messages.count, height: visibleHeight)) {
                guard let last = assistant.messages.last else { return }
                withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                // El teclado sigue moviéndose un momento después.
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
    }

    private struct ScrollTrigger: Equatable {
        let messages: Int
        let height: CGFloat
    }

    private var welcome: some View {
        VStack(spacing: 16) {
            Text("¿En qué te ayudo?")
                .font(.title2.bold())
            ForEach(suggestions, id: \.self) { suggestion in
                Button(suggestion) { assistant.send(suggestion) }
                    .buttonStyle(.bordered)
            }
            if !hasNaturalVoice {
                Text("Para que mi voz suene más natural, descarga una voz masculina en español en \(voiceSettings).")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Link("Clima: Open-Meteo.com", destination: URL(string: "https://open-meteo.com/")!)
                .font(.footnote)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
    }

    /// Dónde se descargan las voces, que cambió de nombre en iOS 26.
    private var voiceSettings: String {
        if #available(iOS 26, *) { return "Ajustes > Accesibilidad > Lectura y voz > Voces" }
        return "Ajustes > Accesibilidad > Contenido leído > Voces"
    }

    private var controls: some View {
        VStack(spacing: 12) {
            Text(status)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("estado")
            Button(action: assistant.toggleMicrophone) {
                Image(systemName: assistant.state == .idle ? "mic.fill" : "stop.fill")
                    .font(.title)
                    .foregroundStyle(.white)
                    .frame(width: 76, height: 76)
                    .background(assistant.state == .listening ? Color.red : Color.accentColor, in: Circle())
            }
            .accessibilityLabel(assistant.state == .idle ? "Hablar" : "Detener")
            TextField("O escribe aquí", text: $draft)
                .textFieldStyle(.roundedBorder)
                .focused($isWriting)
                .submitLabel(.send)
                .onSubmit {
                    assistant.send(draft)
                    draft = ""
                }
        }
        .padding()
        .frame(maxWidth: readableWidth)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private var faceMode: FaceView.Mode {
        switch assistant.state {
        case .idle: .resting
        case .listening: .listening
        case .thinking: .thinking
        case .speaking: .speaking
        }
    }

    private var status: String {
        switch assistant.state {
        case .idle where assistant.isAwaitingName: "Di «Alfred» o toca el micrófono"
        case .idle: assistant.notice ?? "Toca el micrófono y habla"
        case .listening: assistant.partialText.isEmpty ? "Te escucho…" : assistant.partialText
        case .thinking: "Un momento…"
        case .speaking: "Toca para interrumpir"
        }
    }
}

private struct MessageRow: View {
    let message: Message

    var body: some View {
        let isPerson = message.author == .person
        Text(message.text)
            .textSelection(.enabled)
            .padding(12)
            .foregroundStyle(isPerson ? .white : .primary)
            .background(isPerson ? Color.accentColor : Color(.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 16))
            .frame(maxWidth: .infinity, alignment: isPerson ? .trailing : .leading)
    }
}
