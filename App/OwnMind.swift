import AlfredCore
import CryptoKit
import Foundation
import Observation

/// La inteligencia propia de Alfred, para los dispositivos que no tienen la de Apple: un modelo pequeño y gratuito (Qwen3 1.7B)
/// que se descarga una vez y funciona dentro del dispositivo. Equivale a brain.js y mind.js en Windows.
@MainActor
@Observable
final class OwnMind: NSObject {
    static let shared = OwnMind()

    enum State: Equatable {
        case none, downloading(Int), checking, ready
        case failed(String)
    }

    private(set) var state = State.none
    static let size: Int64 = 1_107_409_472

    private static let source = URL(string: "https://huggingface.co/unsloth/Qwen3-1.7B-GGUF/resolve/d7f544eead698dbd1f15126ef60b45a1e1933222/Qwen3-1.7B-Q4_K_M.gguf")!
    private static let sum = "b139949c5bd74937ad8ed8c8cf3d9ffb1e99c866c823204dc42c0d91fa181897"
    nonisolated private static let folder = URL.applicationSupportDirectory.appending(path: "inteligencia")
    private static let file = folder.appending(path: "qwen3-1.7b-q4.gguf")
    nonisolated private static let arrived = folder.appending(path: "recibido")
    private static let isDownloadingKey = "descargandoInteligencia"

    /// En la pantalla: en segundo plano iOS no deja usar la tarjeta gráfica y cierra las apps que ocupan mucha memoria.
    private var isOnScreen = false
    /// Leyendo las instrucciones: la primera vez tarda más.
    private(set) var isPreparing = false
    private(set) var preparation = 0
    /// No se ha podido abrir, casi siempre por falta de memoria libre.
    private(set) var isStuck = false
    private static let longestWait = 12.0
    @ObservationIgnored private let engine = MindEngine()
    /// Sigue descargando con Alfred cerrado o el teléfono bloqueado.
    @ObservationIgnored private lazy var session: URLSession = {
        #if targetEnvironment(simulator)
        // Sin firma, el simulador no deja descargar en segundo plano.
        let settings = URLSessionConfiguration.default
        #else
        let settings = URLSessionConfiguration.background(withIdentifier: "com.alfred.asistente.inteligencia")
        #endif
        settings.allowsCellularAccess = false
        settings.sessionSendsLaunchEvents = false
        return URLSession(configuration: settings, delegate: self, delegateQueue: nil)
    }()

    /// Con menos de 6 GB de memoria, iOS cerraría Alfred.
    static let fits = ProcessInfo.processInfo.physicalMemory > 5_000_000_000

    private override init() {
        super.init()
        if FileManager.default.fileExists(atPath: Self.file.path) { state = .ready }
        else if FileManager.default.fileExists(atPath: Self.arrived.path) { check() }
        else if UserDefaults.standard.bool(forKey: Self.isDownloadingKey) { resume() }
    }

    // MARK: - Descarga

    func download() {
        UserDefaults.standard.set(true, forKey: Self.isDownloadingKey)
        resume()
    }

    private func resume() {
        state = .downloading(0)
        let session = session
        Task {
            // Puede que iOS la haya seguido por su cuenta.
            if await session.allTasks.isEmpty { session.downloadTask(with: Self.source).resume() }
        }
    }

    /// Para la descarga o borra el modelo, para recuperar el espacio.
    func remove() {
        UserDefaults.standard.set(false, forKey: Self.isDownloadingKey)
        state = .none
        let session = session
        Task {
            for task in await session.allTasks { task.cancel() }
            await engine.close()
            try? FileManager.default.removeItem(at: Self.folder)
        }
    }

    private func check() {
        state = .checking
        UserDefaults.standard.set(false, forKey: Self.isDownloadingKey)
        Task {
            let isRight = await Task.detached(priority: .utility) { Self.sum(of: Self.arrived) == Self.sum }.value
            guard state == .checking else { return }
            do {
                guard isRight else { throw CocoaError(.fileReadCorruptFile) }
                try FileManager.default.moveItem(at: Self.arrived, to: Self.file)
                var file = Self.file
                var values = URLResourceValues()
                // No tiene que ir en la copia de iCloud: se puede volver a descargar.
                values.isExcludedFromBackup = true
                try? file.setResourceValues(values)
                state = .ready
                prepare()
            } catch {
                try? FileManager.default.removeItem(at: Self.arrived)
                state = .failed("El archivo ha llegado mal. Vuelve a intentarlo.")
            }
        }
    }

    nonisolated private static func sum(of file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        var hash = SHA256()
        while let data = autoreleasepool(invoking: { try? handle.read(upToCount: 1 << 22) }), !data.isEmpty { hash.update(data: data) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Preguntarle

    func setOnScreen(_ value: Bool) {
        isOnScreen = value
        if value { prepare() } else { Task { await engine.close() } }
    }

    /// Abre el modelo y lee las instrucciones por adelantado, que es lo que más tarda.
    func prepare() {
        guard state == .ready, isOnScreen, !isPreparing, let request = Self.understanding("hola", context: "", facts: "") else { return }
        isPreparing = true
        preparation = 0
        Task {
            isStuck = !(await engine.prepare(Self.file, fixed: request.fixed) { done in
                Task { @MainActor in self.preparation = done }
            })
            isPreparing = false
        }
    }

    var isReady: Bool { state == .ready && isOnScreen }

    func respond(to request: MindRequest) async -> String? {
        // Recién abierto, le falta leer las instrucciones. Si tarda, es mejor entender con las reglas que hacer esperar.
        let limit = Date(timeIntervalSinceNow: Self.longestWait)
        while isReady, isPreparing, Date() < limit, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
        guard isReady, !isPreparing else { return nil }
        return await engine.respond(to: request, with: Self.file)
    }

    private static let instructions = Bundle.main.url(forResource: "meaning", withExtension: "json").flatMap { try? Data(contentsOf: $0) }

    static func understanding(_ phrase: String, context: String, facts: String) -> MindRequest? {
        instructions.flatMap { MindRequest(phrase: phrase, context: context, facts: facts, instructions: $0) }
    }
}

extension OwnMind: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 || (downloadTask.response as? HTTPURLResponse)?.statusCode == 206 else { return }
        // El archivo desaparece al salir de aquí.
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: Self.arrived)
        try? FileManager.default.moveItem(at: location, to: Self.arrived)
    }

    nonisolated func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        let progress = Int(totalBytesWritten * 100 / Self.size)
        Task { @MainActor in
            if case .downloading(let shown) = state, shown != progress { state = .downloading(progress) }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let code = (error as? URLError)?.errorCode ?? (task.response as? HTTPURLResponse)?.statusCode ?? 0
        Task { @MainActor in
            guard case .downloading = state else { return }
            if FileManager.default.fileExists(atPath: Self.arrived.path) { return check() }
            UserDefaults.standard.set(false, forKey: Self.isDownloadingKey)
            state = .failed("No se ha podido descargar. Comprueba que tienes wifi y sitio libre, y vuelve a intentarlo. (Código \(code))")
        }
    }
}
