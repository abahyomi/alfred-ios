import AlfredCore
import SwiftUI

/// Las cuentas de Gmail, dentro de los ajustes.
struct MailSettings: View {
    @State private var accounts = MailStore.accounts
    @State private var address = ""
    @State private var password = ""
    @State private var status: String?
    @State private var isChecking = false

    var body: some View {
        Section {
            ForEach(accounts) { account in
                HStack {
                    Text(account.address)
                    Spacer()
                    Button("Quitar", role: .destructive) {
                        MailStore.remove(account)
                        accounts = MailStore.accounts
                        status = nil
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Quitar \(account.address)")
                }
                Picker("Para qué la uso", selection: Binding(get: { account.place }, set: { place in
                    MailStore.set(place, for: account.address)
                    accounts = MailStore.accounts
                })) {
                    Text("Sin decir").tag(MailPlace?.none)
                    Text("Trabajo").tag(MailPlace?.some(.work))
                    Text("Personal").tag(MailPlace?.some(.personal))
                }
            }
            TextField("Dirección de Gmail", text: $address)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("Contraseña de aplicación", text: $password)
                .onSubmit(add)
            Button(isChecking ? "Comprobando la cuenta…" : "Añadir la cuenta", action: add)
                .disabled(isChecking || !address.contains("@") || password.isEmpty)
            Link("Crear una contraseña de aplicación", destination: URL(string: "https://myaccount.google.com/apppasswords")!)
        } header: {
            Text("Correo de Gmail")
        } footer: {
            Text(status ?? """
                No uses tu contraseña normal: Google te da una de 16 letras solo para Alfred, y puedes anularla cuando quieras. Se guarda en este \
                dispositivo. Alfred no borra ni marca tus correos, pero lo que te cuente queda en la conversación.
                """)
        }
    }

    private func add() {
        guard !isChecking, address.contains("@"), !password.isEmpty else { return }
        isChecking = true
        Task {
            defer { isChecking = false }
            if let problem = await MailStore.add(address: address, password: password) {
                status = "No se ha guardado. \(problem)"
            } else {
                accounts = MailStore.accounts
                (address, password) = ("", "")
                status = "Funciona. Pregúntame «¿tengo correos importantes?»."
            }
        }
    }
}
