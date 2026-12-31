import AlfredCore
import Foundation
import Network
import Security

/// Las cuentas de Gmail de la persona. Se guardan en el llavero de este dispositivo y no pasan por la memoria compartida.
struct MailAccount: Codable, Equatable, Identifiable {
    let address: String
    let password: String
    var place: MailPlace?
    var id: String { address }
}

enum MailStore {
    static func answer(_ query: MailQuery) async -> String {
        let all = accounts
        guard !all.isEmpty else { return "Aún no tengo ninguna cuenta de correo. Añade tu Gmail en mis ajustes." }
        let accounts = query.place.map { place in all.filter { $0.place == place } } ?? all
        guard !accounts.isEmpty else { return "No tengo vinculado tu correo \(query.place?.name ?? ""). Añádelo en mis ajustes o dime allí cuál es." }
        // Las dos cuentas a la vez. Si una falla, se cuenta la otra.
        let results = await withTaskGroup(of: (Int, Result<MailSummary, MailError>).self) { group in
            for (index, account) in accounts.enumerated() {
                group.addTask {
                    (index, await connect { try await $0.read(address: account.address, password: account.password, query: query) })
                }
            }
            return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
        var summaries: [MailSummary] = []
        var problems: [String] = []
        for (index, account) in accounts.enumerated() {
            switch results[index] {
            case .success(let summary): summaries.append(summary)
            case .failure(let error): problems.append(text(error, address: account.address))
            case nil: break
            }
        }
        return ([query.reply(summaries)] + problems).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Prueba la cuenta y la guarda si funciona. Devuelve el problema, si lo hay.
    static func add(address: String, password: String) async -> String? {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let result = await connect { try await $0.check(address: address, password: password) }
        if case .failure(let error) = result { return text(error, address: address) }
        let account = MailAccount(address: address, password: password, place: accounts.first { $0.address == address }?.place)
        return save(accounts.filter { $0.address != address } + [account]) ? nil : "No se ha podido guardar la cuenta. Inténtalo de nuevo."
    }

    /// Las cuentas entre las que hay que preguntar cuál es la del trabajo o la personal. Vacío si ya se sabe.
    static func choices(for place: MailPlace) -> [String] {
        let all = accounts
        guard !all.contains(where: { $0.place == place }) else { return [] }
        let free = all.filter { $0.place == nil }.map(\.address)
        // Si las demás ya tienen nombre, la que queda es la que se pide.
        if free.count == 1, all.count > 1 {
            set(place, for: free[0])
            return []
        }
        return free
    }

    static func set(_ place: MailPlace?, for address: String) {
        _ = save(accounts.map { account in
            var account = account
            if account.address == address { account.place = place }
            return account
        })
    }

    static func remove(_ account: MailAccount) { _ = save(accounts.filter { $0 != account }) }

    private static func text(_ error: MailError, address: String) -> String {
        switch error {
        case .rejected: "Google no acepta la contraseña de aplicación de \(address). Crea otra y cámbiala en mis ajustes."
        case .unavailable: "No he podido leer el correo de \(address). Comprueba la conexión e inténtalo de nuevo."
        }
    }

    private static func connect<Value: Sendable>(
        _ work: @escaping @Sendable (inout MailSession) async throws -> Value
    ) async -> Result<Value, MailError> {
        let connection = MailConnection()
        // Al cerrar la conexión, lo que esté esperando termina con un error.
        let limit = Task {
            try await Task.sleep(for: .seconds(20))
            connection.close()
        }
        defer {
            limit.cancel()
            connection.close()
        }
        do {
            var session = MailSession(connection)
            return .success(try await work(&session))
        } catch {
            return .failure(error as? MailError ?? .unavailable)
        }
    }

    // MARK: - Llavero

    private static let item: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword, kSecAttrService: "mail", kSecAttrAccount: "accounts",
    ]

    static var accounts: [MailAccount] {
        var result: CFTypeRef?
        let query = item.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return [] }
        return (try? JSONDecoder().decode([MailAccount].self, from: data)) ?? []
    }

    private static func save(_ accounts: [MailAccount]) -> Bool {
        guard let data = try? JSONEncoder().encode(accounts) else { return false }
        SecItemDelete(item as CFDictionary)
        guard !accounts.isEmpty else { return true }
        // Con el dispositivo bloqueado también se le puede preguntar en segundo plano.
        let new = item.merging([kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
    }
}

/// La conexión cifrada con Gmail.
private final class MailConnection: MailTransport {
    private let connection = NWConnection(host: "imap.gmail.com", port: 993, using: .tls)

    init() { connection.start(queue: .global(qos: .userInitiated)) }

    func close() { connection.cancel() }

    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            })
        }
    }

    func receive() async throws -> Data? {
        try await withCheckedThrowingContinuation { done in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, error in
                if let data, !data.isEmpty { done.resume(returning: data) }
                else if let error { done.resume(throwing: error) }
                else { done.resume(returning: nil) }
            }
        }
    }
}
