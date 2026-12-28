import AppKit
import UniformTypeIdentifiers
import TipusCore

/// Remember files inside packages too. Directory timestamps alone miss edits to existing GLIFs.
struct DocumentRevision: Equatable {
    struct Stamp: Equatable {
        var date: Date?
        var size: Int?
        var inode: UInt64?
    }
    private var files: [String: Stamp] = [:]

    init(_ url: URL) {
        record(url)
        if url.pathExtension.lowercased() == "designspace",
           let xml = try? XMLDocument(contentsOf: url, options: [.nodeLoadExternalEntitiesNever]),
           let sources = xml.rootElement()?.elements(forName: "sources").first {
            var seen = Set<String>()
            for source in sources.elements(forName: "source") {
                guard let name = source.attribute(forName: "filename")?.stringValue,
                      name.lowercased().hasSuffix(".ufo"), !name.contains("/"), seen.insert(name).inserted else { continue }
                record(url.deletingLastPathComponent().appendingPathComponent(name))
            }
        }
    }

    private mutating func record(_ source: URL) {
        let fm = FileManager.default
        let root = source.resolvingSymlinksInPath()
        func stamp(_ url: URL) -> Stamp? {
            guard let attributes = try? fm.attributesOfItem(atPath: url.path) else { return nil }
            return Stamp(date: attributes[.modificationDate] as? Date, size: attributes[.size] as? Int,
                         inode: attributes[.systemFileNumber] as? UInt64)
        }
        files[root.path] = stamp(root)
        if (try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
           let entries = fm.enumerator(at: root, includingPropertiesForKeys: nil) {
            for case let child as URL in entries { files[child.path] = stamp(child) }
        }
    }
}

/// Private, per-process checkpoints. Restoring always creates an untitled document.
final class RecoveryStore {
    struct Snapshot: Codable {
        let font: FontDocument
        let imageSource: URL?
    }
    let folder: URL
    private let queue = DispatchQueue(label: "Tipus.Recovery", qos: .utility)
    private(set) var file: URL
    private var dirty = false
    private var pending: Timer?
    private var previous: Snapshot?
    private var failed = false

    init(folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Tipus/Recovery")) {
        self.folder = folder
        file = folder.appendingPathComponent("\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString).snapshot")
    }

    func schedule(_ controller: MainWindowController) {
        guard controller.session.hasUnsavedChanges else { clear(); return }
        guard pending == nil else { return }
        pending = Timer.scheduledTimer(withTimeInterval: dirty ? 10 : 2, repeats: false) { [weak controller, weak self] _ in
            guard let self, let controller else { return }
            self.pending = nil
            let snapshot = Snapshot(font: controller.session.font, imageSource: controller.editor.imageDocumentURL)
            self.save(snapshot) { [weak self, weak controller] in
                guard let self, !self.failed else { return }
                self.failed = true
                controller?.showError("Não foi possível criar a cópia de recuperação. Salve a fonte manualmente.")
            }
        }
    }

    func save(_ snapshot: Snapshot, onError: @escaping () -> Void) {
        if !failed && snapshot.font == previous?.font && snapshot.imageSource == previous?.imageSource { return }
        dirty = true
        previous = snapshot
        let folder = folder, target = file
        queue.async {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                let encoder = PropertyListEncoder()
                encoder.outputFormat = .binary
                try encoder.encode(snapshot).write(to: target, options: .atomic)
            } catch {
                DispatchQueue.main.async { onError() }
            }
        }
    }

    func clear() {
        pending?.invalidate()
        pending = nil
        guard dirty else { return }
        dirty = false
        failed = false
        previous = nil
        queue.sync { try? FileManager.default.removeItem(at: file) }
    }

    func candidates() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { item in
            guard item.pathExtension == "snapshot",
                  let pid = Int32(item.lastPathComponent.prefix(while: { $0.isNumber })) else { return false }
            return pid > 0 && kill(pid, 0) != 0 && errno == ESRCH
        }.sorted { a, b in
            let keys: Set<URLResourceKey> = [.contentModificationDateKey]
            return ((try? a.resourceValues(forKeys: keys).contentModificationDate) ?? .distantPast)
                 > ((try? b.resourceValues(forKeys: keys).contentModificationDate) ?? .distantPast)
        }
    }

    func read(_ item: URL) throws -> Snapshot {
        try queue.sync { try PropertyListDecoder().decode(Snapshot.self, from: Data(contentsOf: item)) }
    }

    func adopt(_ item: URL) throws {
        try FileManager.default.moveItem(at: item, to: file)
        dirty = true
    }
}

extension MainWindowController: NSWindowDelegate {
    func offerRecovery() -> Bool {
        guard let item = recovery.candidates().first else { return false }
        do {
            let saved = try recovery.read(item)
            let alert = NSAlert()
            alert.messageText = "Recuperar “\(saved.font.familyName)”?"
            alert.informativeText = "A sessão anterior foi interrompida. A cópia será aberta sem substituir o arquivo original."
            alert.addButton(withTitle: "Recuperar cópia")
            alert.addButton(withTitle: "Depois")
            alert.addButton(withTitle: "Descartar cópia")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                try recovery.adopt(item)
                show(font: saved.font, url: nil, recovered: true)
                editor.imageDocumentURL = saved.imageSource
                showWindow(nil)
                return true
            case .alertThirdButtonReturn: try FileManager.default.removeItem(at: item)
            default: break
            }
        } catch { showError("Falha ao recuperar a fonte. A cópia foi mantida.\n\(error.localizedDescription)") }
        return false
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { confirmClosing() }

    func confirmClosing() -> Bool {
        guard window?.makeFirstResponder(nil) != false else { return false }
        guard session.hasUnsavedChanges else { return true }
        let alert = NSAlert()
        alert.messageText = "Salvar as alterações em “\(session.font.familyName)”?"
        alert.informativeText = "Se fechar sem salvar, as últimas alterações serão perdidas."
        alert.addButton(withTitle: "Salvar")
        alert.addButton(withTitle: "Cancelar").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "Não salvar").hasDestructiveAction = true
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if let url = fileURL, url != legacySourceURL { return writeFont(to: url) }
            return saveNativeCopy()
        case .alertThirdButtonReturn:
            session.markSaved() // Prevent a second prompt on termination after closing the last window.
            recovery.clear()
            return true
        default: return false
        }
    }

    func saveNativeCopy() -> Bool {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "glyphs")].compactMap { $0 }
        panel.nameFieldStringValue = session.font.familyName + " - cópia.glyphs"
        guard panel.runModal() == .OK, let destination = panel.url else { return false }
        if let source = fileURL, source.resolvingSymlinksInPath().path == destination.resolvingSymlinksInPath().path {
            showError("Escolha outro nome para a cópia.")
            return false
        }
        guard writeFont(to: destination) else { return false }
        fileURL = destination
        return true
    }
}
