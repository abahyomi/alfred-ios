import AlfredCore
import SwiftUI

/// Lo que la persona le ha enseñado a Alfred, para repasarlo y borrarlo.
struct LessonsView: View {
    let assistant: Assistant

    var body: some View {
        List {
            section("Datos", .fact)
            section("Órdenes", .order)
            Section {} footer: {
                Text("\(Lessons.howTo) No le enseñes contraseñas: esto se guarda sin cifrar en tu carpeta compartida, si la usas.")
            }
        }
        .navigationTitle("Lo que he aprendido")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func section(_ title: String, _ kind: Lesson.Kind) -> some View {
        let lessons = assistant.lessons.filter { $0.kind == kind }
        if !lessons.isEmpty {
            Section(title) {
                ForEach(lessons) { lesson in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(kind == .fact ? lesson.text : "«\(lesson.trigger)»")
                            if kind == .order { Text(lesson.text).font(.footnote).foregroundStyle(Color.secondary) }
                        }
                        Spacer()
                        Button("Olvidar", systemImage: "trash", role: .destructive) { assistant.forget(lesson) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
    }
}
