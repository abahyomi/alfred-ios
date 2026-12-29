import AlfredCore
import CryptoKit
import Foundation
import llama
import Observation
import os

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
    @ObservationIgnored private var isPreparing = false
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
        guard state == .ready, isOnScreen, let request = Self.understanding("hola", context: "", facts: "") else { return }
        isPreparing = true
        Task {
            await engine.prepare(Self.file, fixed: request.fixed)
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

/// El modelo abierto. Hace una cosa detrás de otra, en su propio hilo.
private actor MindEngine {
    private let queue = DispatchSerialQueue(label: "alfred.inteligencia", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private var model: OpaquePointer?
    private var context: OpaquePointer?
    /// Lo que ya ha leído para entender (0) y para conversar (1), que no hay que volver a leer.
    private var read: [[llama_token]] = [[], []]
    private static let batchSize = 512
    #if targetEnvironment(simulator)
    private static let slowest = 90.0
    #else
    private static let slowest = 25.0
    #endif

    private func open(_ file: URL) -> Bool {
        if context != nil { return true }
        #if !targetEnvironment(simulator)
        // Si no cabe, iOS cerraría Alfred: mejor entender solo con las reglas.
        guard os_proc_available_memory() > 1_900_000_000 else { return false }
        #endif
        llama_backend_init()
        llama_log_set({ _, _, _ in }, nil)
        var modelSettings = llama_model_default_params()
        var settings = llama_context_default_params()
        #if targetEnvironment(simulator)
        modelSettings.n_gpu_layers = 0
        settings.n_threads = Int32(ProcessInfo.processInfo.activeProcessorCount)
        settings.n_threads_batch = settings.n_threads
        settings.offload_kqv = false
        settings.op_offload = false
        #else
        modelSettings.n_gpu_layers = -1
        #endif
        model = llama_model_load_from_file(file.path, modelSettings)
        guard let model else { return false }
        settings.n_ctx = 6144
        settings.n_batch = UInt32(Self.batchSize)
        settings.n_ubatch = UInt32(Self.batchSize)
        settings.n_seq_max = 2
        settings.kv_unified = true
        // La mitad de memoria, sin que se note en lo que entiende.
        settings.flash_attn_type = LLAMA_FLASH_ATTN_TYPE_ENABLED
        settings.type_k = GGML_TYPE_Q8_0
        settings.type_v = GGML_TYPE_Q8_0
        context = llama_init_from_model(model, settings)
        if context == nil { close() }
        return context != nil
    }

    func close() {
        if let context { llama_free(context) }
        if let model { llama_model_free(model) }
        (context, model) = (nil, nil)
        read = [[], []]
    }

    func prepare(_ file: URL, fixed: String) {
        guard open(file), read[0].isEmpty, let context else { return }
        let wanted = tokens(fixed)
        let saved = file.deletingLastPathComponent().appending(path: "leido").path
        var found = [llama_token](repeating: 0, count: wanted.count)
        var count = 0
        // Lo que leyó otro día se guarda, para no tener que leerlo cada vez que se abre Alfred.
        if FileManager.default.fileExists(atPath: saved),
           llama_state_seq_load_file(context, saved, 0, &found, found.count, &count) > 0, Array(found.prefix(count)) == wanted {
            read[0] = wanted
            return
        }
        forget(0)
        guard advance(0, to: wanted, until: .distantFuture) else { return forget(0) }
        // Con otro nombre hasta que esté entero, por si iOS cierra Alfred a medias.
        guard llama_state_seq_save_file(context, saved + "-nuevo", 0, wanted, wanted.count) > 0 else { return }
        try? FileManager.default.removeItem(atPath: saved)
        try? FileManager.default.moveItem(atPath: saved + "-nuevo", toPath: saved)
    }

    func respond(to request: MindRequest, with file: URL) -> String? {
        guard !Task.isCancelled, open(file), let context, let model else { return nil }
        let limit = Date(timeIntervalSinceNow: Self.slowest)
        let sequence = request.grammar == nil ? 1 : 0
        guard advance(sequence, to: tokens(request.fixed) + tokens(request.changing), until: limit) else {
            forget(sequence)
            return nil
        }
        let vocabulary = llama_model_get_vocab(model)
        guard let sampler = llama_sampler_chain_init(llama_sampler_chain_default_params()) else { return nil }
        defer { llama_sampler_free(sampler) }
        if let grammar = request.grammar {
            guard let shape = llama_sampler_init_grammar(vocabulary, grammar, "root") else { return nil }
            llama_sampler_chain_add(sampler, shape)
            llama_sampler_chain_add(sampler, llama_sampler_init_greedy())
        } else {
            llama_sampler_chain_add(sampler, llama_sampler_init_top_p(0.9, 1))
            llama_sampler_chain_add(sampler, llama_sampler_init_temp(0.5))
            llama_sampler_chain_add(sampler, llama_sampler_init_dist(UInt32.random(in: 0...UInt32.max - 1)))
        }
        // Una letra con tilde puede llegar repartida en dos trozos: se junta todo antes de leerlo.
        var reply: [UInt8] = []
        for _ in 0..<request.longest {
            let token = llama_sampler_sample(sampler, context, -1)
            if llama_vocab_is_eog(vocabulary, token) { break }
            var piece = [CChar](repeating: 0, count: 256)
            let length = llama_token_to_piece(vocabulary, token, &piece, Int32(piece.count), 0, false)
            if length > 0 { reply += piece.prefix(Int(length)).map { UInt8(bitPattern: $0) } }
            guard !Task.isCancelled, Date() < limit, decode([token], at: read[sequence].count, sequence) else {
                // Un texto a medias vale para leerlo hasta el último punto; una acción a medias, no.
                if request.grammar != nil { return nil }
                break
            }
            read[sequence].append(token)
        }
        return String(decoding: reply, as: UTF8.self)
    }

    private func tokens(_ text: String) -> [llama_token] {
        guard let model else { return [] }
        let bytes = Int32(text.utf8.count)
        var result = [llama_token](repeating: 0, count: Int(bytes) + 8)
        let count = llama_tokenize(llama_model_get_vocab(model), text, bytes, &result, Int32(result.count), false, true)
        return Array(result.prefix(Int(max(0, count))))
    }

    /// Lee lo que falte hasta llegar a esos trozos, aprovechando lo que ya estuviera leído.
    private func advance(_ sequence: Int, to wanted: [llama_token], until limit: Date) -> Bool {
        guard let context, !wanted.isEmpty else { return false }
        var common = zip(read[sequence], wanted).prefix { $0 == $1 }.count
        // El último se lee siempre: de él sale la respuesta.
        common = min(common, wanted.count - 1)
        llama_memory_seq_rm(llama_get_memory(context), Int32(sequence), Int32(common), -1)
        read[sequence].removeSubrange(common...)
        while read[sequence].count < wanted.count {
            guard !Task.isCancelled, Date() < limit else { return false }
            let start = read[sequence].count
            let next = Array(wanted[start..<min(start + Self.batchSize, wanted.count)])
            guard decode(next, at: start, sequence) else { return false }
            read[sequence] += next
        }
        return true
    }

    private func forget(_ sequence: Int) {
        guard let context else { return }
        llama_memory_seq_rm(llama_get_memory(context), Int32(sequence), -1, -1)
        read[sequence] = []
    }

    private func decode(_ tokens: [llama_token], at start: Int, _ sequence: Int) -> Bool {
        guard let context else { return false }
        var batch = llama_batch_init(Int32(tokens.count), 0, 1)
        defer { llama_batch_free(batch) }
        batch.n_tokens = Int32(tokens.count)
        for (index, token) in tokens.enumerated() {
            batch.token[index] = token
            batch.pos[index] = Int32(start + index)
            batch.n_seq_id[index] = 1
            batch.seq_id[index]![0] = Int32(sequence)
            batch.logits[index] = index == tokens.count - 1 ? 1 : 0
        }
        return llama_decode(context, batch) == 0
    }
}
