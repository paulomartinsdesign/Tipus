import Foundation
import Darwin

/// Build every output on the destination volume before publishing any of them.
/// A swap keeps the previous version in staging until the entire batch succeeds.
struct OutputError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum StagedOutput {
    static func isLeaf(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." &&
        !name.unicodeScalars.contains { "/\\:\0".unicodeScalars.contains($0) }
    }

    static func linked(_ url: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    static func run<T>(in folder: URL, names: [String], build: (URL) throws -> T) throws -> T {
        let fm = FileManager.default
        var seen = Set<String>()
        for name in names {
            guard isLeaf(name), seen.insert(name.lowercased()).inserted else {
                throw OutputError("Nome de saída inválido ou repetido: \(name). Revise os nomes antes de exportar.")
            }
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let work = folder.appendingPathComponent(".tipus-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var cleanup = true
        defer { if cleanup { try? fm.removeItem(at: work) } }
        let result = try build(work)
        var done: [(URL, URL, Bool)] = []
        func publish(_ a: URL, _ b: URL, swap: Bool) throws {
            guard renamex_np(a.path, b.path, UInt32(swap ? RENAME_SWAP : RENAME_EXCL)) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: b.path])
            }
        }
        do {
            for name in names {
                let from = work.appendingPathComponent(name), to = folder.appendingPathComponent(name)
                var newDir: ObjCBool = false, oldDir: ObjCBool = false
                let exists = fm.fileExists(atPath: to.path, isDirectory: &oldDir)
                guard !linked(to), !linked(from), fm.fileExists(atPath: from.path, isDirectory: &newDir),
                      !exists || newDir.boolValue == oldDir.boolValue else {
                    throw OutputError("Destino incompatível ou link simbólico: \(name). Escolha outro destino.")
                }
                try publish(from, to, swap: exists)
                done.append((from, to, exists))
            }
        } catch {
            for (from, to, existed) in done.reversed() {
                do { try publish(to, from, swap: existed) } catch { cleanup = false }
            }
            if !cleanup { throw OutputError("Não foi possível reverter toda a gravação. Cópias preservadas em \(work.path).") }
            throw error
        }
        return result
    }
}
