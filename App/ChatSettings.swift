import SwiftUI

/// Cómo preparar los WhatsApp, dentro de los ajustes.
struct ChatSettings: View {
    var body: some View {
        Section {
            DisclosureGroup("Cómo activarlo") {
                Text("""
                    1. Abre Atajos y toca +, luego Editar, Automatización y Notificación.
                    2. En App elige WhatsApp.
                    3. Añade la acción «Guardar WhatsApp en Alfred».
                    4. En «Quién escribe» pon el Título de la notificación; en «Mensaje», el Cuerpo, y en «Grupo», el Subtítulo.
                    5. Activa la automatización y quita «Preguntar antes de ejecutar».
                    """)
            }
            Link("Abrir Atajos", destination: URL(string: "shortcuts://")!)
        } header: {
            Text("WhatsApp")
        } footer: {
            Text("""
                Necesita iOS 27. Alfred solo conoce los mensajes que te llegan como notificación, sin fotos ni audios, y no entra en tu cuenta. Con \
                la memoria compartida activada, los de los últimos tres días se guardan en tu iCloud Drive para leértelos en todos tus dispositivos.
                """)
        }
    }
}
