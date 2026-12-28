import SwiftUI

@main
struct AlfredApp: App {
    @State private var assistant = Assistant()

    var body: some Scene {
        WindowGroup {
            ConversationView(assistant: assistant)
        }
    }
}
