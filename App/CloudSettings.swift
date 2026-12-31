import SwiftUI

/// La inteligencia de internet, dentro de los ajustes. Apagada hasta que la persona pone su clave.
struct CloudSettings: View {
    @State private var account = ""
    @State private var token = ""
    @State private var status: String?
    @State private var isChecking = false

    var body: some View {
        let mind = CloudMind.shared
        Section {
            if mind.isOn {
                LabeledContent("Estado", value: mind.problem == nil ? "Encendida" : "En pausa")
                Button("Apagarla y quitar la clave", role: .destructive) {
                    mind.remove()
                    status = nil
                }
            } else {
                TextField("Account ID", text: $account)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("API Token", text: $token)
                    .onSubmit(save)
                Button(isChecking ? "Comprobando la clave…" : "Encenderla", action: save)
                    .disabled(isChecking || account.isEmpty || token.isEmpty)
                Link("Crear una clave gratuita en Cloudflare", destination: URL(string: "https://dash.cloudflare.com/?to=/:account/ai/workers-ai")!)
            }
        } header: {
            Text("Inteligencia de internet")
        } footer: {
            Text((mind.problem ?? status).map { "\($0) " } ?? "") + Text("""
                Con ella, Alfred te entiende y conversa mejor. Es gratis, con un límite al día. Cloudflare recibe lo que le dices, pero no tu agenda, \
                tus correos, tus mensajes ni lo que le has enseñado, y dice que no lo guarda ni entrena con ello. No le digas contraseñas.
                """)
        }
    }

    private func save() {
        guard !isChecking, !account.isEmpty, !token.isEmpty else { return }
        isChecking = true
        Task {
            defer { isChecking = false }
            if let problem = await CloudMind.shared.save(account: account, token: token) {
                status = "No se ha encendido. \(problem)"
            } else {
                (account, token) = ("", "")
                status = "Funciona."
            }
        }
    }
}
