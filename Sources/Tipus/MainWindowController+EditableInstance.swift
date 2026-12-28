import AppKit
import TipusCore
import UniformTypeIdentifiers

/// Keep the source indices even when a variable export is skipped or two styles
/// share a display name. A disabled style may be exported explicitly.
final class EditableInstancePicker: NSStackView {
    let styles = NSPopUpButton()
    let formats = NSPopUpButton()
    private let family: String
    private weak var panel: NSSavePanel?
    private var previousName = ""

    var index: Int { styles.selectedItem?.tag ?? -1 }
    var fileExtension: String { FontFile.native[formats.indexOfSelectedItem] }

    init?(font: FontDocument, panel: NSSavePanel) {
        let options = font.instances.enumerated().filter { $0.element.extra["type"]?.text != "variable" }
        guard !options.isEmpty else { return nil }
        family = font.familyName
        self.panel = panel
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        for (index, style) in options {
            let title = "\(index + 1) · " + style.name + (style.active ? "" : " (inativa)")
            styles.addItem(withTitle: title)
            styles.lastItem?.tag = index
            styles.lastItem?.representedObject = style.name
        }
        if let first = options.first(where: { $0.element.active }) { styles.selectItem(withTag: first.offset) }
        formats.addItems(withTitles: ["Glyphs (.glyphs)", "Pacote Glyphs (.glyphspackage)"])
        for (label, menu) in [("Instância", styles), ("Formato", formats)] {
            menu.widthAnchor.constraint(lessThanOrEqualToConstant: 320).isActive = true
            menu.target = self
            menu.action = #selector(updateName)
            addArrangedSubview(NSStackView(views: [NSTextField(labelWithString: label), menu]))
        }
        updateName()
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func updateName() {
        guard let panel else { return }
        let current = panel.nameFieldStringValue
        let style = styles.selectedItem?.representedObject as? String ?? ""
        let suggested = (family + "-" + style).components(separatedBy: CharacterSet(charactersIn: "/:").union(.newlines)).joined(separator: "-")
        let automatic = current.isEmpty || previousName.isEmpty || current == previousName
        let base = automatic ? suggested : (current as NSString).deletingPathExtension
        previousName = suggested + "." + fileExtension
        panel.allowedContentTypes = [UTType(filenameExtension: fileExtension) ?? .data]
        panel.nameFieldStringValue = base + "." + fileExtension
    }
}

extension MainWindowController {
    @objc func exportEditableInstance(_ sender: Any?) {
        guard let window else { return }
        let font = session.font
        guard !font.isReadOnlyFormat else {
            return showError(FontFileError.formatVersionReadOnly(font.sourceFormatVersion).localizedDescription)
        }
        let panel = NSSavePanel()
        panel.allowsOtherFileTypes = false
        panel.title = "Exportar instância editável"
        panel.message = "Cria uma cópia com um master, contornos, métricas e kerning calculados. Guarde o projeto original com os demais masters, camadas de trabalho e fatores de interpolação."
        panel.directoryURL = fileURL?.deletingLastPathComponent()
        guard let picker = EditableInstancePicker(font: font, panel: panel) else {
            return showError("Crie uma instância estática em Dados da fonte para exportar uma cópia editável.")
        }
        let source = fileURL, legacy = legacySourceURL
        panel.accessoryView = picker
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            do {
                try FontFile.writeEditableInstance(font, at: picker.index, to: url,
                                                   source: source, legacySource: legacy)
            } catch { self.showError(error.localizedDescription) }
        }
    }
}
