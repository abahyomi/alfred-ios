import AlfredCore
import Foundation
import UIKit

/// Lee y escribe la memoria compartida en la carpeta de iCloud Drive que elige la persona.
/// iOS da permiso para esa carpeta y ninguna otra, y no hace falta una cuenta de desarrollador de pago.
actor SharedFolder {
    static let shared = SharedFolder()

    private static let bookmarkKey = "sharedFolder"
    private static let folderName = "Alfred"

    /// Lo último que se leyó bien de cada archivo, por si iCloud no puede bajarlo ahora.
    private var others: [String: SharedDocument] = [:]
    private var lastWritten: Data?

    nonisolated static var isChosen: Bool { UserDefaults.standard.data(forKey: bookmarkKey) != nil }

    @MainActor static let device: SharedDocument.Device = {
        let defaults = UserDefaults.standard
        let id = defaults.string(forKey: "deviceIdentifier") ?? UUID().uuidString.lowercased()
        defaults.set(id, forKey: "deviceIdentifier")
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        return .init(id: id, name: isPad ? "el iPad" : "el iPhone", kind: isPad ? "ipad" : "iphone")
    }()

    /// Guarda el permiso para la carpeta elegida.
    func choose(_ url: URL) throws {
        let isAllowed = url.startAccessingSecurityScopedResource()
        defer { if isAllowed { url.stopAccessingSecurityScopedResource() } }
        UserDefaults.standard.set(try url.bookmarkData(), forKey: Self.bookmarkKey)
        others = [:]
        lastWritten = nil
    }

    func forget() {
        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
        others = [:]
        lastWritten = nil
    }

    /// Escribe el documento de este dispositivo, si ha cambiado, y devuelve los de los demás.
    func exchange(_ own: SharedDocument) throws -> [SharedDocument] {
        guard let bookmark = UserDefaults.standard.data(forKey: Self.bookmarkKey) else { return [] }
        var isStale = false
        let chosen = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale)
        guard chosen.startAccessingSecurityScopedResource() else {
            throw AssistantError("Ya no tengo permiso para la carpeta compartida. Vuelve a elegirla.")
        }
        defer { chosen.stopAccessingSecurityScopedResource() }
        if isStale, let renewed = try? chosen.bookmarkData() { UserDefaults.standard.set(renewed, forKey: Self.bookmarkKey) }

        // Vale elegir la carpeta «Alfred» o la que la contiene, igual que en Windows.
        let folder = chosen.lastPathComponent == Self.folderName ? chosen : chosen.appendingPathComponent(Self.folderName, isDirectory: true)
        try write(own, in: folder)
        read(folder, except: own.device.id)
        return Array(others.values)
    }

    private func write(_ document: SharedDocument, in folder: URL) throws {
        let data = document.data
        guard data != lastWritten else { return }
        var problem: NSError?
        var failure: Error?
        let file = folder.appendingPathComponent("\(document.device.id).json")
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &problem) { url in
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
            } catch { failure = error }
        }
        if problem != nil || failure != nil { throw AssistantError("No he podido guardar en la carpeta compartida. Comprueba que iCloud Drive está activado.") }
        lastWritten = data
    }

    private func read(_ folder: URL, except own: String) {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).map { name in
            // Lo que iCloud no ha bajado puede aparecer como ".nombre.json.icloud".
            name.hasPrefix(".") && name.hasSuffix(".icloud") ? String(name.dropFirst().dropLast(7)) : name
        }.filter { $0.hasSuffix(".json") && $0 != "\(own).json" }
        others = others.filter { names.contains($0.key) }
        for name in names {
            let file = folder.appendingPathComponent(name)
            try? FileManager.default.startDownloadingUbiquitousItem(at: file)
            NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: nil) { url in
                guard let data = try? Data(contentsOf: url), let document = SharedDocument(data: data) else { return }
                others[name] = document
            }
        }
    }
}

/// La copia de este dispositivo. Se guarda siempre, aunque la carpeta no esté disponible.
enum LocalMemory {
    private static let file = URL.applicationSupportDirectory.appendingPathComponent("memoria.json")

    static func load(device: SharedDocument.Device) -> SharedDocument {
        guard let data = try? Data(contentsOf: file), let saved = SharedDocument(data: data), saved.device.id == device.id else {
            return SharedDocument(device: device)
        }
        return saved
    }

    static func save(_ document: SharedDocument) {
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? document.data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func delete() { try? FileManager.default.removeItem(at: file) }
}
