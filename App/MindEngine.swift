import AlfredCore
import Foundation
import llama
#if os(iOS)
import os
#endif

/// El modelo abierto. Hace una cosa detrás de otra, en su propio hilo.
actor MindEngine {
    #if canImport(Darwin)
    private let queue = DispatchSerialQueue(label: "alfred.inteligencia", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
    #endif

    private var model: OpaquePointer?
    private var context: OpaquePointer?
    /// Lo que ya ha leído para entender (0) y para conversar (1), que no hay que volver a leer.
    private var read: [[llama_token]] = [[], []]
    private static let batchSize = 256
    #if targetEnvironment(simulator) || os(Linux)
    private static let slowest = 300.0
    #else
    private static let slowest = 25.0
    #endif

    private func open(_ file: URL) -> Bool {
        if context != nil { return true }
        #if os(iOS) && !targetEnvironment(simulator)
        // Si no cabe, iOS cerraría Alfred: mejor entender solo con las reglas.
        guard os_proc_available_memory() > 1_900_000_000 else { return false }
        #endif
        llama_backend_init()
        llama_log_set({ _, _, _ in }, nil)
        var modelSettings = llama_model_default_params()
        var settings = llama_context_default_params()
        #if targetEnvironment(simulator) || os(Linux)
        modelSettings.n_gpu_layers = 0
        settings.n_threads = Int32(max(1, ProcessInfo.processInfo.activeProcessorCount - 1))
        settings.n_threads_batch = settings.n_threads
        settings.offload_kqv = false
        settings.op_offload = false
        #else
        modelSettings.n_gpu_layers = -1
        #endif
        #if targetEnvironment(simulator)
        // La tarjeta gráfica del simulador no sirve para esto: lista de dispositivos vacía.
        var devices: [ggml_backend_dev_t?] = [nil]
        model = devices.withUnsafeMutableBufferPointer { list in
            modelSettings.devices = list.baseAddress
            return llama_model_load_from_file(file.path, modelSettings)
        }
        #else
        model = llama_model_load_from_file(file.path, modelSettings)
        #endif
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

    /// Devuelve false si no ha podido abrirse.
    @discardableResult
    func prepare(_ file: URL, fixed: String, onProgress: (Int) -> Void = { _ in }) -> Bool {
        guard open(file), let context else { return false }
        guard read[0].isEmpty else { return true }
        let wanted = tokens(fixed)
        let saved = file.deletingLastPathComponent().appending(path: "leido").path
        var found = [llama_token](repeating: 0, count: wanted.count)
        var count = 0
        // Lo que leyó otro día se guarda, para no tener que leerlo cada vez que se abre Alfred.
        if FileManager.default.fileExists(atPath: saved),
           llama_state_seq_load_file(context, saved, 0, &found, found.count, &count) > 0, Array(found.prefix(count)) == wanted {
            read[0] = wanted
            return true
        }
        forget(0)
        guard advance(0, to: wanted, until: .distantFuture, onProgress: onProgress) else {
            forget(0)
            return false
        }
        // Con otro nombre hasta que esté entero, por si iOS cierra Alfred a medias.
        guard llama_state_seq_save_file(context, saved + "-nuevo", 0, wanted, wanted.count) > 0 else { return true }
        try? FileManager.default.removeItem(atPath: saved)
        try? FileManager.default.moveItem(atPath: saved + "-nuevo", toPath: saved)
        return true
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
        var shape: UnsafeMutablePointer<llama_sampler>?
        if let grammar = request.grammar {
            shape = llama_sampler_init_grammar(vocabulary, grammar, "root")
            guard shape != nil else { return nil }
            llama_sampler_chain_add(sampler, shape)
            llama_sampler_chain_add(sampler, llama_sampler_init_greedy())
        } else {
            llama_sampler_chain_add(sampler, llama_sampler_init_top_k(40))
            llama_sampler_chain_add(sampler, llama_sampler_init_top_p(0.9, 1))
            llama_sampler_chain_add(sampler, llama_sampler_init_temp(0.5))
            llama_sampler_chain_add(sampler, llama_sampler_init_dist(UInt32.random(in: 0...UInt32.max - 1)))
        }
        // Una letra con tilde puede llegar repartida en dos trozos: se junta todo antes de leerlo.
        var reply: [UInt8] = []
        for _ in 0..<request.longest {
            let token = likeliest(for: shape, among: Int(llama_vocab_n_tokens(vocabulary))) ?? llama_sampler_sample(sampler, context, -1)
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

    /// El trozo más probable, si cabe en la forma que ha de tener la respuesta. Casi siempre cabe, y mirar solo ese es mucho más rápido que mirarlos todos.
    private func likeliest(for shape: UnsafeMutablePointer<llama_sampler>?, among count: Int) -> llama_token? {
        guard let shape, let context, let scores = llama_get_logits_ith(context, -1),
              let best = UnsafeBufferPointer(start: scores, count: count).enumerated().max(by: { $0.element < $1.element })?.offset else { return nil }
        var only = llama_token_data(id: llama_token(best), logit: scores[best], p: 0)
        let fits = withUnsafeMutablePointer(to: &only) { data in
            var candidates = llama_token_data_array(data: data, size: 1, selected: -1, sorted: false)
            llama_sampler_apply(shape, &candidates)
            return data.pointee.logit.isFinite
        }
        guard fits else { return nil }
        llama_sampler_accept(shape, only.id)
        return only.id
    }

    private func tokens(_ text: String) -> [llama_token] {
        guard let model else { return [] }
        let bytes = Int32(text.utf8.count)
        var result = [llama_token](repeating: 0, count: Int(bytes) + 8)
        let count = llama_tokenize(llama_model_get_vocab(model), text, bytes, &result, Int32(result.count), false, true)
        return Array(result.prefix(Int(max(0, count))))
    }

    /// Lee lo que falte hasta llegar a esos trozos, aprovechando lo que ya estuviera leído.
    private func advance(_ sequence: Int, to wanted: [llama_token], until limit: Date, onProgress: (Int) -> Void = { _ in }) -> Bool {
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
            onProgress(read[sequence].count * 100 / wanted.count)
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
