import AppKit
import UniformTypeIdentifiers
import TipusCore

extension MainWindowController {

    // MARK: - Files

    @objc func newDocument(_ sender: Any?) {
        guard mayReplaceDocument() else { return }
        show(font: FontDocument.newDocument(), url: nil)
        window?.makeKeyAndOrderFront(nil)
        dismissWelcome()
    }

    /// Asks for a family name, em size and character sets, then starts that font.
    @objc func newProject(_ sender: Any?) { presentProject(chooseSets: false) }
    @objc func newFromGlyphSets(_ sender: Any?) { presentProject(chooseSets: true) }

    private func presentProject(chooseSets: Bool) {
        if let activeWelcome { return activeWelcome.showProject(chooseSets: chooseSets) }
        guard let window, window.attachedSheet == nil else { return }
        let sheet = NewProjectSheet(chooseSets: chooseSets)
        sheet.onCreate = { [weak self] font in
            guard let self, self.mayReplaceDocument() else { return false }
            self.show(font: font, url: nil)
            return true
        }
        newProjectSheet = sheet
        if let sheetWindow = sheet.window { window.beginSheet(sheetWindow) }
        window.makeKeyAndOrderFront(nil)
    }

    /// Replaces the open font and resets the views.
    func show(font: FontDocument, url: URL?, recovered: Bool = false) {
        inspector.originPicker.freePoint = nil
        editContainer.resetPreviewSource()
        session.replace(font: font, recovered: recovered)
        fileURL = url
        editor.imageDocumentURL = url
        legacySourceURL = nil
        glyphs2Source = nil
        documentTabs = DocumentTabs()
        closedEditTexts.removeAll()
        filter = GlyphFilter()
        sidebar.resetFilter()
        openedGlyphIndex = nil
        editTexts = []
        selectedEditText = nil
        mode = .font
        overview.isHidden = false
        editContainer.isHidden = true
        viewModeControl.isHidden = false
        selectDefaultGlyph()
        rebuildTabs()
        refreshLists()
        editor.fitToView()
        updateChrome()
        window?.isDocumentEdited = recovered
    }

    var importedFontURL: URL? {
        guard fileURL == nil, let source = legacySourceURL, FontFile.isCompiled(source) else { return nil }
        return source
    }

    static let importNote = "TTF e OTF abrem como cópias editáveis de uma só mestra. Em fontes variáveis, apenas a posição padrão. Recursos OpenType, cores e hinting podem se perder."

    static func fontOpenPanel() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = FontFile.readable.compactMap { UTType(filenameExtension: $0) }
        panel.message = importNote
        panel.allowsMultipleSelection = false
        // .glyphspackage and .ufo are folders unless the system knows their types.
        panel.canChooseDirectories = true
        return panel
    }

    @objc func openDocument(_ sender: Any?) {
        if let activeWelcome { return activeWelcome.open() }
        guard let window else { return }
        let panel = Self.fontOpenPanel()
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self, self.mayReplaceDocument() else { return }
            self.open(url: url)
        }
    }

    @discardableResult
    func open(url: URL, errorWindow: NSWindow? = nil) -> Bool {
        do {
            let (font, source) = try FontFile.readForEditing(url: url)
            glyphs2Source = source
            closedEditTexts.removeAll()
            RecentFiles.add(url)
            inspector.originPicker.freePoint = nil
            editContainer.resetPreviewSource()
            session.replace(font: font)
            editor.imageDocumentURL = url
            // A newer Glyphs format opens read-only: no file to save back to.
            fileURL = FontFile.writable.contains(url.pathExtension.lowercased()) && !font.isReadOnlyFormat ? url : nil
            legacySourceURL = FontFile.isCompiled(url) || font.sourceFormatVersion < FontDocument.newestWritableFormat ? url : nil
            filter = GlyphFilter()
            sidebar.resetFilter()
            openedGlyphIndex = nil
            editTexts = []
            selectedEditText = nil
            mode = .font
            overview.isHidden = false
            editContainer.isHidden = true
            viewModeControl.isHidden = false
            selectDefaultGlyph()
            rebuildTabs()
            refreshLists()
            updateChrome()
            editor.fitToView()
            openDisplayStrings()
            window?.isDocumentEdited = false
            if font.isReadOnlyFormat { showReadOnlyFormatNotice(version: font.sourceFormatVersion) }
            return true
        } catch {
            showError("Não foi possível abrir o arquivo:\n\(error.localizedDescription)", in: errorWindow)
            return false
        }
    }

    /// Opening a Glyphs 4 file: it is shown, but saving is refused.
    func showReadOnlyFormatNotice(version: Int) {
        let alert = NSAlert()
        alert.messageText = "Arquivo no formato Glyphs \(version): somente leitura"
        alert.informativeText = "O \(ProductIdentity.name) lê este formato, mas ainda não grava sem perdas: salvar converteria para o "
            + "formato 3 e descartaria dados que ele não tem (grupos de formas, nós quárticos, Hobby e espirais, "
            + "cores e kerning por contexto). Nós desses tipos aparecem como curvas aproximadas; grupos de formas, "
            + "cores e kerning por contexto não aparecem, e nada disso entra no export com exatidão. "
            + "Salvar e Salvar como ficam bloqueados para não alterar o arquivo."
        alert.addButton(withTitle: "OK")
        if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
    }

    @objc func saveDocument(_ sender: Any?) {
        if session.font.isReadOnlyFormat {
            return showError(FontFileError.formatVersionReadOnly(session.font.sourceFormatVersion).localizedDescription)
        }
        guard let url = fileURL, url != legacySourceURL else { saveDocumentAs(sender); return }
        writeFont(to: url)
    }

    @objc func saveDocumentAs(_ sender: Any?) {
        guard let window else { return }
        if session.font.isReadOnlyFormat {
            return showError(FontFileError.formatVersionReadOnly(session.font.sourceFormatVersion).localizedDescription)
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = FontFile.writable.compactMap { UTType(filenameExtension: $0) }
        panel.allowsOtherFileTypes = false
        let format = NSPopUpButton()
        format.addItems(withTitles: ["Glyphs (.glyphs)", "Pacote Glyphs (.glyphspackage)", "UFO (.ufo, um master)",
                                     "DesignSpace (.designspace + UFOs)"])
        format.selectItem(at: FontFile.writable.firstIndex(of: fileURL?.pathExtension.lowercased() ?? "") ?? 0)
        let row = NSStackView(views: [NSTextField(labelWithString: "Formato:"), format])
        row.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        panel.accessoryView = row
        var base = fileURL?.deletingPathExtension().lastPathComponent ?? session.font.familyName
        if let source = importedFontURL {
            base = source.deletingPathExtension().lastPathComponent
            panel.message = "Salve o projeto editável em um novo arquivo. A fonte original será preservada."
        } else if let original = legacySourceURL, original == fileURL {
            base += "-v3"
            panel.directoryURL = original.deletingLastPathComponent()
            panel.message = "Salvar em formato Glyphs cria uma cópia em versão 3. Alguns campos do formato antigo podem não ser convertidos."
        }
        panel.nameFieldStringValue = base + "." + FontFile.writable[format.indexOfSelectedItem]
        let retarget = ClosureTarget { [weak panel, weak format] in
            guard let panel, let format else { return }
            let name = (panel.nameFieldStringValue as NSString).deletingPathExtension
            panel.nameFieldStringValue = name + "." + FontFile.writable[format.indexOfSelectedItem]
        }
        format.target = retarget
        format.action = #selector(ClosureTarget.run(_:))
        panel.beginSheetModal(for: window) { [weak self] response in
            _ = retarget  // kept alive while the panel is open
            guard response == .OK, var url = panel.url else { return }
            let ext = FontFile.writable[format.indexOfSelectedItem]
            if url.pathExtension != ext { url = url.deletingPathExtension().appendingPathExtension(ext) }
            _ = self?.writeFont(to: url)
        }
    }

    /// UFO/DesignSpace targets already confirmed in this session.
    private static var lossyConfirmed: Set<String> = []

    @discardableResult
    func writeFont(to url: URL) -> Bool {
        if session.font.isReadOnlyFormat {
            showError(FontFileError.formatVersionReadOnly(session.font.sourceFormatVersion).localizedDescription)
            return false
        }
        if let original = fileURL, let revision = savedRevision,
           url.resolvingSymlinksInPath() == original.resolvingSymlinksInPath(),
           DocumentRevision(original) != revision {
            let alert = NSAlert()
            alert.messageText = "O arquivo foi alterado ou removido fora do Tipus."
            alert.informativeText = "Salve uma cópia para manter as duas versões."
            alert.addButton(withTitle: "Cancelar")
            alert.addButton(withTitle: "Salvar uma cópia…")
            return alert.runModal() == .alertSecondButtonReturn && saveNativeCopy()
        }
        if !FontFile.native.contains(url.pathExtension.lowercased()) && !Self.lossyConfirmed.contains(url.path) {
            let alert = NSAlert()
            alert.messageText = "Salvar como \(url.pathExtension.uppercased())?"
            alert.informativeText = "UFO e DesignSpace não guardam tudo o que um arquivo Glyphs guarda: instâncias com "
                + "parâmetros, layers bracket, classes e features automáticas, smart components (saem decompostos) e "
                + "configurações da fonte sem equivalente. Os UFOs associados na pasta de destino podem ser substituídos."
            alert.addButton(withTitle: "Salvar")
            alert.addButton(withTitle: "Cancelar")
            guard alert.runModal() == .alertFirstButtonReturn else { return false }
            Self.lossyConfirmed.insert(url.path)
        }
        do {
            // The open Edit View tabs are saved as the file's DisplayStrings, as Glyphs does.
            var font = session.font
            let tabs = documentTabs.updating(editTexts, in: &font)
            try FontFile.write(font, to: url, preserving: legacySourceURL, imageSource: editor.imageDocumentURL)
            if FontFile.native.contains(url.pathExtension.lowercased()) {
                if let source = editor.imageDocumentURL { session.relocateImagePaths(from: source, to: url) }
                editor.imageDocumentURL = url
            }
            documentTabs = tabs
            session.font.extra["DisplayStrings"] = font.extra["DisplayStrings"]
            RecentFiles.add(url)
            session.markSaved()
            recovery.clear()
            fileURL = url
            updateChrome()
            window?.isDocumentEdited = false
            return true
        } catch {
            showError("Não foi possível salvar:\n\(error.localizedDescription)")
            return false
        }
    }

    /// Writes a UFO (one master) or a DesignSpace with one UFO per master into a folder.
    @objc func exportSources(_ sender: Any?) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Exportar"
        panel.message = session.font.masters.count == 1
            ? "Pasta onde gravar o UFO."
            : "Pasta onde gravar o DesignSpace e um UFO por master."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let folder = panel.url, let self else { return }
            do {
                let main = try FontFile.exportSources(self.session.font, to: folder)
                NSWorkspace.shared.activateFileViewerSelecting([main])
            } catch {
                self.showError("Não foi possível exportar:\n\(error.localizedDescription)")
            }
        }
    }

    func showError(_ message: String, in parent: NSWindow? = nil) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = ProductIdentity.name
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        if let parent = parent ?? window {
            alert.beginSheetModal(for: parent)
        } else {
            alert.runModal()
        }
    }
}

/// An action target that calls a closure.
final class ClosureTarget: NSObject {
    private let body: () -> Void
    init(_ body: @escaping () -> Void) { self.body = body }
    @objc func run(_ sender: Any?) { body() }
}
