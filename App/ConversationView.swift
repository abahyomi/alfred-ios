import SwiftUI

/// La cara llena la pantalla y el chat se despliega: en el iPhone sube desde abajo y en el iPad sale por la izquierda.
struct ConversationView: View {
    let assistant: Assistant

    @Environment(\.horizontalSizeClass) private var width
    @State private var draft = ""
    @State private var isTyping = false
    @State private var isChatOpen = false
    @State private var isShowingSettings = false
    @State private var visibleHeight: CGFloat = 0
    @FocusState private var isFieldFocused: Bool

    private var isWide: Bool { width == .regular }

    private let suggestions = [
        "¿Qué tareas tengo hoy?", "Eventos importantes", "¿Qué tiempo hace?", "Resumen del día",
    ]

    var body: some View {
        NavigationStack {
            Group {
                if isWide { wideLayout } else { compactLayout }
            }
            .background(Color(.systemBackground))
            .navigationTitle("Alfred")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .sheet(isPresented: $isShowingSettings) { SettingsView(assistant: assistant) }
            .onChange(of: isFieldFocused) {
                if !isFieldFocused, draft.isEmpty { isTyping = false }
            }
        }
    }

    // MARK: - Distribución

    private var compactLayout: some View {
        VStack(spacing: 0) {
            face
                // Con el teclado abierto, la conversación necesita el sitio.
                .frame(maxHeight: isFieldFocused ? 84 : isChatOpen ? 180 : 440)
                .padding(.vertical, 8)
                .frame(maxHeight: isChatOpen ? nil : .infinity)
                .contentShape(Rectangle())
                .simultaneousGesture(drag { if $0 < 0 { isChatOpen = true } })
            if isChatOpen {
                VStack(spacing: 0) {
                    handle
                    conversation
                }
                .overlay(alignment: .top) { Divider() }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                caption
                    .padding(.horizontal, 24)
                    .simultaneousGesture(drag { if $0 < 0 { isChatOpen = true } })
            }
            VStack(spacing: 12) {
                statusText
                if isTyping { field } else { buttons }
            }
            .padding()
        }
        .animation(.snappy, value: isFieldFocused)
        .animation(.snappy, value: isTyping)
        .animation(.snappy, value: isChatOpen)
    }

    /// El borde del chat en el iPhone: se cierra al tocarlo o al arrastrarlo hacia abajo.
    private var handle: some View {
        Capsule()
            .fill(.tertiary)
            .frame(width: 40, height: 5)
            .frame(maxWidth: .infinity, minHeight: 32)
            .contentShape(Rectangle())
            .onTapGesture { isChatOpen = false }
            .gesture(drag { if $0 > 0 { isChatOpen = false } })
            .accessibilityHidden(true)
    }

    /// Un gesto vertical; avisa con lo que se ha movido, negativo hacia arriba.
    private func drag(_ action: @escaping (CGFloat) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 24).onEnded { value in
            let move = value.translation
            if abs(move.height) > abs(move.width) { action(move.height) }
        }
    }

    private var wideLayout: some View {
        HStack(spacing: 0) {
            if isChatOpen {
                VStack(spacing: 0) {
                    conversation
                    field.padding()
                }
                .frame(width: 360)
                .overlay(alignment: .trailing) { Divider() }
                .transition(.move(edge: .leading))
            }
            VStack(spacing: 20) {
                face.frame(maxHeight: 620)
                if !isChatOpen { caption }
                statusText
                buttons
            }
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .animation(.snappy, value: isChatOpen)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button(isChatOpen ? "Ocultar chat" : "Mostrar chat",
                   systemImage: isWide ? "sidebar.left" : isChatOpen ? "chevron.down" : "bubble.left.and.text.bubble.right") {
                isFieldFocused = false
                isChatOpen.toggle()
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button(assistant.listensForName ? "Dejar de esperar mi nombre" : "Esperar mi nombre",
                   systemImage: assistant.listensForName ? "ear" : "ear.trianglebadge.exclamationmark") {
                assistant.listensForName.toggle()
            }
            Button("Ajustes", systemImage: "gearshape") { isShowingSettings = true }
        }
    }

    // MARK: - Piezas

    private var face: some View {
        FaceView(mode: faceMode, mouth: assistant.mouth)
            .onTapGesture(perform: assistant.toggleMicrophone)
    }

    /// Lo último que ha dicho Alfred, cuando el chat está escondido.
    private var caption: some View {
        Text(assistant.messages.last { $0.author == .assistant }?.text ?? "¿En qué te ayudo?")
            .font(.title2)
            .multilineTextAlignment(.center)
            .lineLimit(6)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: 680)
            .accessibilityIdentifier("respuesta")
    }

    private var statusText: some View {
        Text(status)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .accessibilityIdentifier("estado")
    }

    private var buttons: some View {
        HStack(spacing: 28) {
            CircleButton(
                title: assistant.state == .idle ? "Hablar" : "Detener",
                symbol: assistant.state == .idle ? "mic.fill" : "stop.fill",
                color: assistant.state == .speaking ? .red : .accentColor,
                action: assistant.toggleMicrophone)
            CircleButton(title: "Escribir", symbol: "keyboard", color: .accentColor, action: startTyping)
        }
    }

    private var field: some View {
        HStack {
            TextField("Escribe a Alfred", text: $draft)
                .textFieldStyle(.roundedBorder)
                .focused($isFieldFocused)
                .submitLabel(.send)
                .onSubmit(send)
                .onAppear { if isTyping { isFieldFocused = true } }
            if !draft.isEmpty {
                Button("Enviar", systemImage: "arrow.up.circle.fill", action: send)
                    .labelStyle(.iconOnly)
                    .font(.title2)
            }
        }
    }

    private func startTyping() {
        isTyping = true
        if isWide, isChatOpen { isFieldFocused = true }
        isChatOpen = true
    }

    private func send() {
        assistant.send(draft)
        draft = ""
        isFieldFocused = false
        isTyping = false
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 12) {
                    if assistant.messages.isEmpty { welcome }
                    ForEach(assistant.messages) { message in
                        MessageRow(message: message) { isShowingSettings = true }
                    }
                }
                .padding()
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
            Link("Clima: Open-Meteo.com", destination: URL(string: "https://open-meteo.com/")!)
                .font(.footnote)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Estado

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
        case .listening where assistant.partialText.isEmpty: "Te escucho… Di «para» cuando quieras terminar"
        case .listening: assistant.partialText
        case .thinking: "Un momento…"
        case .speaking: "Toca para interrumpir"
        }
    }
}

private struct CircleButton: View {
    let title: String
    let symbol: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.white)
                .frame(width: 68, height: 68)
                .background(color, in: Circle())
        }
        .accessibilityLabel(title)
    }
}

private struct MessageRow: View {
    let message: Message
    let openSettings: () -> Void

    var body: some View {
        let isPerson = message.author == .person
        VStack(alignment: .leading, spacing: 6) {
            if let device = message.device {
                Text("Desde \(device)").font(.caption).opacity(0.7)
            }
            Text(message.text)
                .textSelection(.enabled)
            ForEach(message.sources, id: \.url) { source in
                Link(destination: source.url) {
                    Label(source.title, systemImage: "link").font(.footnote)
                }
            }
            if message.offersSearch {
                Button("Activar la búsqueda en internet", systemImage: "globe", action: openSettings)
                    .font(.footnote.bold())
            }
        }
        .padding(12)
        .foregroundStyle(isPerson ? .white : .primary)
        .background(isPerson ? Color.accentColor : Color(.secondarySystemBackground),
                    in: RoundedRectangle(cornerRadius: 16))
        .frame(maxWidth: .infinity, alignment: isPerson ? .trailing : .leading)
    }
}
