import Foundation
import Darwin

struct OutputError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Build every output on the destination volume before publishing any of them.
/// Retain previous versions in staging until the entire batch succeeds.
enum StagedOutput {
    static func isLeaf(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." &&
        !name.unicodeScalars.contains { "/\\:\0".unicodeScalars.contains($0) }
    }

    static func linked(_ url: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    static func run<T>(in folder: URL, names: [String], requireNew: Bool = false,
                       build: (URL) throws -> T) throws -> T {
        do {
            return try write(in: folder, names: names, requireNew: requireNew, build: build)
        } catch {
            let failure = error as NSError
            let posix = failure.domain == NSPOSIXErrorDomain ? Int32(exactly: failure.code) : nil
            let cocoa = (error as? CocoaError)?.code
            if posix == ENOSPC || posix == EDQUOT || cocoa == .fileWriteOutOfSpace {
                throw OutputError("Não há espaço suficiente no disco. Libere espaço ou escolha outro destino.")
            }
            if posix == EROFS || posix == EPERM || posix == EACCES ||
                cocoa == .fileWriteNoPermission || cocoa == .fileWriteVolumeReadOnly {
                throw OutputError("Sem permissão para gravar nesta pasta. Escolha outro destino.")
            }
            if posix == EEXIST || cocoa == .fileWriteFileExists {
                throw OutputError("O arquivo de destino já existe. Escolha outro nome.")
            }
            if posix == ENOTSUP || posix == EOPNOTSUPP || posix == ENOSYS {
                throw OutputError("Este disco não permite concluir a gravação. Tente salvar em outro disco.")
            }
            throw error
        }
    }

    private static func write<T>(in folder: URL, names: [String], requireNew: Bool,
                                 build: (URL) throws -> T) throws -> T {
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
        var undo: [() throws -> Void] = []
        func publish(_ from: URL, _ to: URL, swap: Bool) throws {
            let flags = UInt32(swap ? RENAME_SWAP : RENAME_EXCL)
            if renamex_np(from.path, to.path, flags) == 0 {
                undo.append {
                    guard renamex_np(to.path, from.path, flags) == 0 else {
                        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    }
                }
                return
            }
            let code = errno
            // Only retry unsupported operations. Never bypass an access or collision error.
            guard code == ENOTSUP || code == EOPNOTSUPP || code == ENOSYS else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: to.path])
            }
            if !swap {
                try fm.moveItem(at: from, to: to)
                undo.append { try fm.moveItem(at: to, to: from) }
                return
            }
            // HFS+ and FAT volumes may lack SWAP. Keep an independent same-volume
            // backup, including for directories, until every member has committed.
            let backup = work.appendingPathComponent(UUID().uuidString)
            try fm.copyItem(at: to, to: backup)
            undo.append {
                guard !linked(to) else { throw OutputError("Destino alterado durante a gravação.") }
                if fm.fileExists(atPath: to.path) {
                    _ = try fm.replaceItemAt(to, withItemAt: backup, options: .usingNewMetadataOnly)
                } else {
                    try fm.moveItem(at: backup, to: to)
                }
            }
            _ = try fm.replaceItemAt(to, withItemAt: from, options: .usingNewMetadataOnly)
        }
        do {
            for name in names {
                let from = work.appendingPathComponent(name), to = folder.appendingPathComponent(name)
                var newDir: ObjCBool = false, oldDir: ObjCBool = false
                let exists = fm.fileExists(atPath: to.path, isDirectory: &oldDir)
                if requireNew && exists { throw OutputError("Já existe um arquivo chamado \(name). Escolha outro nome.") }
                guard !linked(to), !linked(from), fm.fileExists(atPath: from.path, isDirectory: &newDir),
                      !exists || newDir.boolValue == oldDir.boolValue else {
                    throw OutputError("Destino incompatível ou link simbólico: \(name). Escolha outro destino.")
                }
                try publish(from, to, swap: exists)
            }
        } catch {
            for restore in undo.reversed() {
                do { try restore() } catch { cleanup = false }
            }
            if !cleanup { throw OutputError("Não foi possível reverter toda a gravação. Cópias preservadas em \(work.path).") }
            throw error
        }
        return result
    }
}
