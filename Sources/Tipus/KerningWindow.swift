import AppKit
import TipusCore

/// Window → Kerning: a master's kerning pairs in a window that stays open
/// beside the font. Edits go straight to the font (undoable), and the list
/// follows edits made elsewhere. Group keys show as "@A" (first glyph's right
/// group) and "A@" (second glyph's left group); the selected pair's group
/// members are listed under the table, and a double click opens the pair in
/// a new Edit View tab.
final class KerningWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    /// Opens an Edit View text (the pair) in a new tab.
    var onOpenText: ((String, EditLineDirection) -> Void)?

    private let session: FontSession
    private var masterID: String
    private var direction: EditLineDirection
    private var pairs: [KerningPair] = []
    private let table = NSTableView()
    private let masterPopup = NSPopUpButton()
    private let directions: [EditLineDirection] = [.leftToRight, .rightToLeft, .topToBottom]
    private let directionPopup = NSPopUpButton()
    private let leftField = NSTextField(string: "")
    private let rightField = NSTextField(string: "")
    private let valueField = NSTextField(string: "")
    private let exceptionCheck = NSButton(checkboxWithTitle: "Exceção (só estes glifos)", target: nil, action: nil)
    private let searchField = NSSearchField()
    private let resultLabel = NSTextField(labelWithString: "")
    private let membersLabel = NSTextField(wrappingLabelWithString: "")
    private var lastKerning: [String: [String: [String: Double]]] = [:]
    private var lastRTLKerning: PlistValue?
    private var lastMasters: [String] = []

    init(session: FontSession, direction: EditLineDirection = .leftToRight) {
        self.session = session
        self.masterID = session.currentMasterID
        self.direction = direction
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 520),
                             styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        window.title = "Kerning"
        window.isFloatingPanel = false
        window.hidesOnDeactivate = false
        window.setFrameAutosaveName("GlyphsStudioKerning")
        super.init(window: window)
        window.delegate = self
        build()
        reloadMasters()
        reload()
        if window.frame.origin == .zero { window.center() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var font: FontDocument { session.font }

    private func build() {
        guard let content = window?.contentView else { return }
        masterPopup.target = self
        masterPopup.action = #selector(masterChanged)
        directionPopup.addItems(withTitles: ["LTR", "RTL", "Vertical"])
        directionPopup.toolTip = "Direção da escrita dos pares exibidos"
        directionPopup.setAccessibilityLabel("Direção da escrita")
        directionPopup.selectItem(at: directions.firstIndex(of: direction) ?? 0)
        directionPopup.target = self
        directionPopup.action = #selector(directionChanged)
        searchField.placeholderString = "Filtrar por glifo ou grupo"
        searchField.target = self
        searchField.action = #selector(filterChanged)
        searchField.sendsSearchStringImmediately = true
        let cleanUp = NSButton(title: "Limpar", target: self, action: #selector(cleanUp))
        cleanUp.toolTip = "Remove pares com valor 0 e pares de glifos ou grupos que não existem"
        let compress = NSButton(title: "Compactar", target: self, action: #selector(compress))
        compress.toolTip = "Exceções iguais ao par de grupos saem; exceções que concordam viram par de grupos"
        resultLabel.font = .systemFont(ofSize: 11)
        resultLabel.textColor = .secondaryLabelColor
        membersLabel.font = .systemFont(ofSize: 11)
        membersLabel.textColor = .secondaryLabelColor
        membersLabel.maximumNumberOfLines = 3
        let topRow = NSStackView(views: [masterPopup, directionPopup, searchField, cleanUp, compress])
        searchField.widthAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true

        for (id, title, width) in [("left", "Esquerda", 170.0), ("right", "Direita", 170.0), ("value", "Valor", 80.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            let cell = NSTextFieldCell()
            cell.isEditable = id == "value"
            column.dataCell = cell
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.target = self
        table.doubleAction = #selector(openPair)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        leftField.placeholderString = "glifo esquerdo"
        rightField.placeholderString = "glifo direito"
        valueField.placeholderString = "valor"
        let add = NSButton(title: "Adicionar par", target: self, action: #selector(addPair))
        let remove = NSButton(title: "Remover selecionado", target: self, action: #selector(removePair))
        let open = NSButton(title: "Abrir em aba", target: self, action: #selector(openPair))
        open.toolTip = "Abre o par selecionado numa aba nova da área de edição (também com duplo clique)"
        let addRow = NSStackView(views: [leftField, rightField, valueField, add])
        addRow.distribution = .fill
        valueField.widthAnchor.constraint(equalToConstant: 60).isActive = true
        leftField.widthAnchor.constraint(equalToConstant: 140).isActive = true
        rightField.widthAnchor.constraint(equalToConstant: 140).isActive = true
        let note = NSTextField(wrappingLabelWithString:
            "Sem exceção, o par fica entre os grupos de kerning dos glifos (se tiverem). Valor vazio remove. "
            + "As mudanças valem na hora e podem ser desfeitas.")
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        let buttons = NSStackView(views: [remove, open, NSView()])

        let stack = NSStackView(views: [topRow, scroll, membersLabel, resultLabel, addRow, exceptionCheck, note, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        for view in [topRow, scroll, membersLabel, addRow, note, buttons] {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 240),
        ])
    }

    private func reloadMasters() {
        let ids = font.masters.map(\.id)
        guard ids != lastMasters || masterPopup.numberOfItems != ids.count else { return }
        lastMasters = ids
        masterPopup.removeAllItems()
        for master in font.masters {
            masterPopup.addItem(withTitle: master.name)
            masterPopup.lastItem?.representedObject = master.id
        }
        if !ids.contains(masterID) { masterID = session.currentMasterID }
        masterPopup.selectItem(at: ids.firstIndex(of: masterID) ?? 0)
    }

    private func reload() {
        let vertical = direction == .topToBottom
        table.tableColumns[0].title = vertical ? "Acima" : "Esquerda"
        table.tableColumns[1].title = vertical ? "Abaixo" : "Direita"
        leftField.placeholderString = vertical ? "glifo acima" : "glifo esquerdo"
        rightField.placeholderString = vertical ? "glifo abaixo" : "glifo direito"
        let selected = pairs.indices.contains(table.selectedRow) ? pairs[table.selectedRow] : nil
        pairs = font.kerningPairs(master: masterID, matching: searchField.stringValue, direction: direction)
        lastKerning = font.kerning
        lastRTLKerning = font.extra["kerningRTL"]
        table.reloadData()
        if let selected, let row = pairs.firstIndex(where: { $0.left == selected.left && $0.right == selected.right }) {
            table.selectRowIndexes([row], byExtendingSelection: false)
        }
        updateMembers()
    }

    /// The document changed (here or elsewhere): the list follows, unless a
    /// value is being typed.
    func documentChanged() {
        guard window?.isVisible == true, table.editedRow < 0 else { return }
        reloadMasters()
        if font.kerning != lastKerning || font.extra["kerningRTL"] != lastRTLKerning { reload() }
        else { updateMembers() }
    }

    /// Snapshot hook: filters and selects the first pair.
    func show(filter: String) {
        searchField.stringValue = filter
        reload()
        if !pairs.isEmpty { table.selectRowIndexes([0], byExtendingSelection: false) }
    }

    @objc private func filterChanged() { reload() }

    @objc private func directionChanged() {
        direction = directions[directionPopup.indexOfSelectedItem]
        table.deselectAll(nil)
        resultLabel.stringValue = ""
        reload()
    }

    @objc private func cleanUp() {
        var removed = 0
        session.mutate { removed = $0.cleanUpKerning(master: masterID, direction: direction) }
        resultLabel.stringValue = removed == 0 ? "Nada a limpar." : "\(removed) par(es) removido(s)."
        reload()
    }

    @objc private func compress() {
        var changed = 0
        session.mutate { changed = $0.compressKerning(master: masterID, direction: direction) }
        resultLabel.stringValue = changed == 0 ? "Nada a compactar." : "\(changed) exceção(ões) incorporada(s) aos grupos."
        reload()
    }

    private func label(_ key: String) -> String {
        if key.hasPrefix(FontDocument.topGroupPrefix) { return "@" + FontDocument.kerningKeyName(key) }
        if key.hasPrefix(FontDocument.bottomGroupPrefix) { return FontDocument.kerningKeyName(key) + "@" }
        if key.hasPrefix(FontDocument.leftGroupPrefix) { return "@" + key.dropFirst(FontDocument.leftGroupPrefix.count) }
        if key.hasPrefix(FontDocument.rightGroupPrefix) { return key.dropFirst(FontDocument.rightGroupPrefix.count) + "@" }
        return key
    }

    private func updateMembers() {
        guard pairs.indices.contains(table.selectedRow) else {
            membersLabel.stringValue = "Selecione um par para ver os glifos dos grupos."
            return
        }
        let pair = pairs[table.selectedRow]
        let parts = [pair.left, pair.right].filter { $0.hasPrefix("@") }.map { key -> String in
            let members = font.kerningMembers(of: key)
            return "\(label(key)): " + (members.isEmpty ? "nenhum glifo" : members.joined(separator: " "))
        }
        membersLabel.stringValue = parts.isEmpty ? "Exceção entre glifos." : parts.joined(separator: "   ·   ")
    }

    func numberOfRows(in tableView: NSTableView) -> Int { pairs.count }

    func tableView(_ tableView: NSTableView, objectValueFor column: NSTableColumn?, row: Int) -> Any? {
        guard pairs.indices.contains(row) else { return nil }
        switch column?.identifier.rawValue {
        case "left": return label(pairs[row].left)
        case "right": return label(pairs[row].right)
        default: return GlyphMetricsView.number(pairs[row].value)
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateMembers() }

    func tableView(_ tableView: NSTableView, setObjectValue object: Any?, for column: NSTableColumn?, row: Int) {
        guard pairs.indices.contains(row) else { return }
        let pair = pairs[row]
        let input = "\(object ?? "")".trimmingCharacters(in: .whitespaces)
        let value = Double(input.replacingOccurrences(of: ",", with: "."))
        guard input.isEmpty || value?.isFinite == true else { NSSound.beep(); reload(); return }
        guard value != pair.value else { return }
        session.mutate { $0.editKerningEntry(master: masterID, pair: pair, value: value, direction: direction) }
        reload()
    }

    @objc private func masterChanged() {
        masterID = masterPopup.selectedItem?.representedObject as? String ?? masterID
        resultLabel.stringValue = ""
        reload()
    }

    @objc private func addPair() {
        let left = leftField.stringValue.trimmingCharacters(in: .whitespaces)
        let right = rightField.stringValue.trimmingCharacters(in: .whitespaces)
        guard font.glyph(named: left) != nil, font.glyph(named: right) != nil else {
            NSSound.beep()
            return
        }
        let input = valueField.stringValue.trimmingCharacters(in: .whitespaces)
        let value = Double(input.replacingOccurrences(of: ",", with: "."))
        guard input.isEmpty || value?.isFinite == true else { return NSSound.beep() }
        let exception = exceptionCheck.state == .on
        let master = masterID
        session.mutate { $0.setKerning(master: master, left: left, right: right, value: value, exception: exception, direction: direction) }
        reload()
    }

    @objc private func removePair() {
        guard pairs.indices.contains(table.selectedRow) else { NSSound.beep(); return }
        tableView(table, setObjectValue: "", for: nil, row: table.selectedRow)
    }

    @objc private func openPair() {
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard pairs.indices.contains(row), let text = font.kerningPairText(left: pairs[row].left, right: pairs[row].right, direction: direction)
        else { return NSSound.beep() }
        onOpenText?(text, direction)
    }
}
