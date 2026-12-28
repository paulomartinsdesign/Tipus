import AppKit
import TipusCore
import UniformTypeIdentifiers

/// Tab strings unknown to the editor (placeholders, missing glyphs, typed
/// plugin records) still belong to the project. Only replace visible slots.
struct DocumentTabs {
    private var entries: [PlistValue] = []
    private var visible = Set<Int>()
    private(set) var texts: [String] = []

    init() {}

    init(font: FontDocument) {
        entries = font.extra["DisplayStrings"]?.array ?? []
        for (i, entry) in entries.enumerated() {
            guard let text = entry.text, !text.isEmpty, !font.glyphNames(inText: text).isEmpty else { continue }
            visible.insert(i)
            texts.append(text)
        }
    }

    func updating(_ current: [String], in font: inout FontDocument) -> DocumentTabs {
        guard current != texts else { return self }
        var result = DocumentTabs()
        result.texts = current
        var next = 0
        for (i, entry) in entries.enumerated() {
            if !visible.contains(i) { result.entries.append(entry); continue }
            guard current.indices.contains(next) else { continue }
            result.visible.insert(result.entries.count)
            let new = current[next]
            result.entries.append(entry.text == new ? entry : .string(new))
            next += 1
        }
        for text in current.dropFirst(next) {
            result.visible.insert(result.entries.count)
            result.entries.append(.string(text))
        }
        font.extra["DisplayStrings"] = result.entries.isEmpty ? nil : .array(result.entries)
        return result
    }
}

extension MainWindowController {
    @objc func saveGlyphs2Copy(_ sender: Any?) {
        guard let window else { return }
        guard let source = glyphs2Source else { return showError(Glyphs2CopyError.notLegacy.localizedDescription) }
        let panel = NSSavePanel()
        panel.title = "Salvar cópia em Glyphs 2"
        panel.message = "Mantém o formato original. A cópia só será gravada se for possível reabrir todas as alterações. O projeto atual continuará aberto."
        panel.nameFieldStringValue = source.url.deletingPathExtension().lastPathComponent + "-cópia.glyphs"
        panel.directoryURL = source.url.deletingLastPathComponent()
        panel.allowedContentTypes = [UTType(filenameExtension: "glyphs") ?? .data]
        panel.allowsOtherFileTypes = false
        var copy = session.font
        _ = documentTabs.updating(editTexts, in: &copy)
        let compatible = NSButton(checkboxWithTitle: "Proteger dados ao regravar no Glyphs 3.5", target: nil, action: nil)
        if copy.hasLegacySplitFactors || copy.hasLegacyAnchorData {
            panel.message = "Ao salvar em v2, o Glyphs 3.5 pode zerar fatores X/Y ou recusar dados das âncoras. Com a proteção, o \(ProductIdentity.name) guarda esses dados na fonte e os recupera ao reabrir a cópia."
            compatible.state = source.hasRecovery ? .on : .off
            compatible.sizeToFit()
            panel.accessoryView = compatible
        }
        let current = fileURL, origin = editor.imageDocumentURL
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try source.writeCopy(copy, to: url, currentURL: current, imageSource: origin,
                                     protectForGlyphs3: compatible.state == .on)
                RecentFiles.add(url)
            } catch { self?.showError(error.localizedDescription) }
        }
    }
}
