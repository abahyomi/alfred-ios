import SwiftUI

struct ConversationView: View {
    let assistant: Assistant
    @State private var draft = ""

    private let suggestions = [
        "¿Qué tareas tengo hoy?", "Eventos importantes", "¿Qué tiempo hace?", "Resumen del día",
    ]

    var body: some View {
        NavigationStack {
            conversation
                .safeAreaInset(edge: .bottom) { controls }
                .navigationTitle("Alfred")
                .navigationBarTitleDisplayMode(.inline)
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
            }
            // Mantiene a la vista lo último cuando se abre o se cierra el teclado.
            .defaultScrollAnchor(assistant.messages.isEmpty ? .top : .bottom)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: assistant.messages.count) {
                guard let last = assistant.messages.last else { return }
                withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
    }

    private var welcome: some View {
        VStack(spacing: 16) {
            Text("¿En qué te ayudo?")
                .font(.title2.bold())
                .padding(.top, 48)
            ForEach(suggestions, id: \.self) { suggestion in
                Button(suggestion) { assistant.send(suggestion) }
                    .buttonStyle(.bordered)
            }
            Link("Clima: Open-Meteo.com", destination: URL(string: "https://open-meteo.com/")!)
                .font(.footnote)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
    }

    private var controls: some View {
        VStack(spacing: 12) {
            Text(status)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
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
                .submitLabel(.send)
                .onSubmit {
                    assistant.send(draft)
                    draft = ""
                }
        }
        .padding()
        .background(.bar)
    }

    private var status: String {
        switch assistant.state {
        case .idle: "Toca el micrófono y habla"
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
