import AppKit
import TipusCore
import PDFKit
import UniformTypeIdentifiers

extension MainWindowController {
    @objc func showFontProof(_ sender: Any?) {
        guard let window, window.attachedSheet == nil else { return }
        let order = mode == .font ? overview.glyphIndicesInDisplayOrder : filteredIndices()
        let sheet = FontProofSheet(font: session.font, masterID: session.currentMasterID,
                                   palette: session.shownPalette, visible: order,
                                   sources: [fileURL, legacySourceURL, glyphs2Source?.url])
        window.beginSheet(sheet.panel) { [sheet] _ in sheet.stop() }
        sheet.updateProof()
    }
}

/// All controls change the proof snapshot, never the editing session. Export
/// and print use the exact vector pages shown in the preview.
@MainActor
final class FontProofSheet: NSObject {
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 786, height: 630),
                        styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    let preview = PDFView()
    let masters = NSPopUpButton()
    let scope = NSPopUpButton()
    let palettes = NSPopUpButton()
    let include = NSButton(checkboxWithTitle: "Incluir glifos sem exportação", target: nil, action: nil)
    let status = NSTextField(wrappingLabelWithString: "")
    let saveButton = NSButton(title: "Exportar PDF…", target: nil, action: nil)
    let printButton = NSButton(title: "Imprimir…", target: nil, action: nil)
    private let font: FontDocument
    private let visible: [Int]
    private let sources: [URL?]
    private let page = NSTextField(labelWithString: "")
    private let previous = NSButton()
    private let next = NSButton()
    private var worker: Task<Data, Error>?
    private var generation = 0
    private(set) var bytes: Data?

    init(font: FontDocument, masterID: String, palette: Int, visible: [Int], sources: [URL?]) {
        self.font = font
        self.visible = visible
        self.sources = sources
        super.init()
        panel.title = "Prova de glifos"
        panel.contentMinSize = NSSize(width: 675, height: 480)
        panel.isReleasedWhenClosed = false
        let root = NSView()
        panel.contentView = root
        preview.displayMode = .singlePage
        preview.autoScales = true
        preview.displaysPageBreaks = true
        preview.backgroundColor = .underPageBackgroundColor
        let controls = NSStackView()
        controls.orientation = .vertical
        controls.alignment = .leading
        controls.spacing = 9
        for view in [preview, controls] as [NSView] {
            root.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            preview.topAnchor.constraint(equalTo: root.topAnchor),
            preview.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            preview.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            preview.trailingAnchor.constraint(equalTo: controls.leadingAnchor, constant: -20),
            controls.topAnchor.constraint(equalTo: root.topAnchor, constant: 22),
            controls.widthAnchor.constraint(equalToConstant: 242),
            controls.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            controls.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18)
        ])

        let heading = NSTextField(labelWithString: font.familyName)
        heading.font = .systemFont(ofSize: 18, weight: .semibold)
        heading.lineBreakMode = .byTruncatingTail
        heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        controls.addArrangedSubview(heading)
        heading.widthAnchor.constraint(equalTo: controls.widthAnchor).isActive = true
        controls.setCustomSpacing(15, after: heading)
        for (i, master) in font.masters.enumerated() {
            masters.addItem(withTitle: "\(i + 1) · \(master.name)")
        }
        if let i = font.masters.firstIndex(where: { $0.id == masterID }) { masters.selectItem(at: i) }
        scope.addItems(withTitles: ["Toda a fonte", "Glifos visíveis na grade ou lista"])
        if visible.count < font.glyphs.count { scope.selectItem(at: 1) }
        let count = font.colorPalettes.count
        for i in 0..<count { palettes.addItem(withTitle: "Paleta \(i + 1)") }
        if count > 0 { palettes.selectItem(at: min(max(0, palette), count - 1)) }

        func menu(_ title: String, _ popup: NSPopUpButton) {
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 12, weight: .medium)
            label.textColor = .secondaryLabelColor
            popup.setAccessibilityLabel(title)
            popup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            controls.addArrangedSubview(label)
            controls.setCustomSpacing(2, after: label)
            controls.addArrangedSubview(popup)
            popup.widthAnchor.constraint(equalTo: controls.widthAnchor).isActive = true
        }
        menu("Master", masters)
        menu("Repertório", scope)
        if count > 0 { menu("Cores", palettes) }
        controls.addArrangedSubview(include)
        for control in [masters, scope, palettes, include] as [NSControl] {
            control.target = self
            control.action = #selector(updateProof)
        }
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        controls.addArrangedSubview(status)
        status.widthAnchor.constraint(equalTo: controls.widthAnchor).isActive = true

        controls.addArrangedSubview(NSView())
        let navigation = NSStackView()
        for (button, icon, title) in [(previous, "chevron.left", "Página anterior"), (next, "chevron.right", "Próxima página")] {
            button.image = NSImage(systemSymbolName: icon, accessibilityDescription: title)
            button.title = ""
            button.bezelStyle = .rounded
            button.toolTip = title
            button.target = self
            button.action = #selector(turnPage)
            navigation.addArrangedSubview(button)
        }
        page.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        page.alignment = .center
        page.widthAnchor.constraint(greaterThanOrEqualToConstant: 84).isActive = true
        navigation.insertArrangedSubview(page, at: 1)
        controls.addArrangedSubview(navigation)
        controls.setCustomSpacing(16, after: navigation)
        let close = NSButton(title: "Fechar", target: self, action: #selector(dismiss))
        close.keyEquivalent = "\u{1b}"
        printButton.target = self
        printButton.action = #selector(printProof)
        saveButton.target = self
        saveButton.action = #selector(exportProof)
        saveButton.keyEquivalent = "\r"
        controls.addArrangedSubview(NSStackView(views: [close, printButton]))
        controls.addArrangedSubview(saveButton)
        saveButton.widthAnchor.constraint(equalTo: controls.widthAnchor).isActive = true
        NotificationCenter.default.addObserver(self, selector: #selector(pageChanged),
                                               name: .PDFViewPageChanged, object: preview)
        setDocument(nil)
    }

    func stop() {
        generation += 1
        worker?.cancel()
        worker = nil
    }

    @objc private func dismiss() {
        stop()
        panel.sheetParent?.endSheet(panel)
    }

    private func setDocument(_ document: PDFDocument?) {
        preview.document = document
        preview.autoScales = true
        printButton.isEnabled = document != nil
        saveButton.isEnabled = document != nil
        pageChanged()
    }

    @objc private func pageChanged() {
        let current = preview.currentPage?.pageRef?.pageNumber ?? 0
        let count = preview.document?.pageCount ?? 0
        page.stringValue = count == 0 ? "—" : "\(max(current, 1)) / \(count)"
        previous.isEnabled = current > 1
        next.isEnabled = count > max(current, 1)
    }

    @objc private func turnPage(_ sender: NSButton) {
        if sender === previous { preview.goToPreviousPage(nil) }
        else { preview.goToNextPage(nil) }
    }

    @objc func updateProof() {
        let old = worker
        stop()
        let version = generation
        bytes = nil
        setDocument(nil)
        let index = masters.indexOfSelectedItem
        guard font.masters.indices.contains(index) else {
            status.stringValue = FontProofError.missingMaster.localizedDescription
            return
        }
        do {
            let proof = try FontProof(font: font, masterID: font.masters[index].id,
                                      palette: max(0, palettes.indexOfSelectedItem),
                                      indices: scope.indexOfSelectedItem == 1 ? visible : nil,
                                      includeInactive: include.state == .on)
            guard proof.glyphCount > 0 else { throw FontProofError.empty }
            status.stringValue = "Gerando prova…"
            let work = Task.detached(priority: .utility) {
                _ = await old?.result
                try Task.checkCancellation()
                return try proof.pdf()
            }
            worker = work
            Task { [weak self] in
                let result = await work.result
                guard let self, self.generation == version else { return }
                self.worker = nil
                do {
                    let data = try result.get()
                    guard let document = PDFDocument(data: data), document.pageCount == proof.pageCount else {
                        throw FontProofError.generation
                    }
                    self.bytes = data
                    self.setDocument(document)
                    let glyphs = proof.glyphCount == 1 ? "1 glifo" : "\(proof.glyphCount) glifos"
                    let pages = proof.pageCount == 1 ? "1 página" : "\(proof.pageCount) páginas"
                    self.status.stringValue = "\(glyphs) · \(pages) A4"
                } catch { self.status.stringValue = error.localizedDescription }
            }
        } catch { status.stringValue = error.localizedDescription }
    }

    func write(to url: URL) throws {
        guard let bytes else { throw FontProofError.generation }
        try FontProof.validateDestination(url, protecting: sources)
        try bytes.write(to: url, options: .atomic)
    }

    @objc private func exportProof() {
        guard bytes != nil else { return }
        let save = NSSavePanel()
        save.title = "Exportar prova de glifos"
        save.allowedContentTypes = [.pdf]
        save.allowsOtherFileTypes = false
        save.directoryURL = sources.compactMap { $0 }.first?.deletingLastPathComponent()
        let style = font.masters[masters.indexOfSelectedItem].name
        save.nameFieldStringValue = "\(font.familyName)-\(style)-Prova.pdf"
            .components(separatedBy: CharacterSet(charactersIn: "/:").union(.newlines)).joined(separator: "-")
        save.beginSheetModal(for: panel) { [weak self] response in
            guard let self, response == .OK, let url = save.url else { return }
            do { try self.write(to: url) }
            catch { NSAlert(error: error).beginSheetModal(for: self.panel) }
        }
    }

    func printOperation() -> NSPrintOperation? {
        preview.document?.printOperation(for: NSPrintInfo.shared, scalingMode: .pageScaleDownToFit, autoRotate: true)
    }

    @objc private func printProof() {
        guard let operation = printOperation() else {
            return NSAlert(error: FontProofError.generation).beginSheetModal(for: panel)
        }
        operation.showsPrintPanel = true
        operation.runModal(for: panel, delegate: nil, didRun: nil, contextInfo: nil)
    }
}
