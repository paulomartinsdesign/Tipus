import AppKit
import TipusCore

final class FontOverviewView: NSView, NSTableViewDataSource, NSTableViewDelegate {

    enum Mode { case grid, list }
    enum GridOrder: Int, CaseIterable {
        case document, name, unicode

        var title: String {
            switch self {
            case .document: return "Ordem da fonte"
            case .name: return "Nome"
            case .unicode: return "Unicode"
            }
        }
    }

    private(set) var gridOrder: GridOrder = .document

    var onSelectGlyph: ((Int) -> Void)?
    var onOpenGlyph: ((Int) -> Void)?
    var onToggleExport: ((Int) -> Void)?

    private(set) var mode: Mode = .grid
    private var font = FontDocument()
    private var masterID = ""
    /// Glyphs whose metrics keys give other sidebearings than they have.
    private var outdatedMetrics: Set<Int> = []
    private var entries: [Int] = []
    private var listEntries: [Int] = []
    private var selectedIndex: Int?
    private var selection: Set<Int> = []
    private var rangeAnchor: Int?
    var selectedGlyphs: [Int] { glyphIndicesInDisplayOrder.filter(selection.contains) }
    var onRename: ((Int, String) -> Void)?
    var onGlyphInfo: (() -> Void)?
    var onOpenSelected: (() -> Void)?
    var onCutGlyphs: ((NSPasteboard) -> Void)?
    var onCopyGlyphs: ((NSPasteboard) -> Void)?
    var onPasteGlyphs: ((NSPasteboard) -> Void)?
    private var renameField: NSTextField?
    private var sectionTitle = "All, All"

    private let gridScroll = NSScrollView()
    private let gridView = FontGridView()
    /// The color palette color glyphs are drawn with.
    var paletteIndex = 0 {
        didSet { if paletteIndex != oldValue { gridView.paletteIndex = paletteIndex; gridView.needsDisplay = true } }
    }
    private let listContainer = NSView()
    private let previewStrip = FontPreviewStrip()
    private let tableScroll = NSScrollView()
    private let tableView = NSTableView()
    private let bottomBar = NSView()
    private let countLabel = UI.label("", size: 9.5, color: .secondaryLabelColor)
    private let zoomSlider = NSSlider(value: 1.0, minValue: 0.65, maxValue: 1.55,
                                     target: nil, action: nil)
    private let zoomLabel = UI.label("100%", size: 9, color: .tertiaryLabelColor)
    private var isSyncingSelection = false

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        UI.contentBackground.setFill()
        bounds.fill()
    }

    private func build() {
        gridScroll.translatesAutoresizingMaskIntoConstraints = false
        gridScroll.hasVerticalScroller = true
        gridScroll.autohidesScrollers = true
        gridScroll.drawsBackground = true
        gridScroll.backgroundColor = UI.gridBackground
        gridScroll.borderType = .noBorder
        gridScroll.automaticallyAdjustsContentInsets = false
        gridScroll.contentInsets = NSEdgeInsets()
        gridScroll.documentView = gridView
        gridView.onPress = { [weak self] index, event, caption in
            guard let self else { return }
            self.window?.makeFirstResponder(self)
            if event.clickCount == 2 && event.modifierFlags.contains(.command) {
                if !self.selection.contains(index) { self.pick(index, flags: [.command]) }
                self.onOpenSelected?()
                return
            }
            self.pick(index, flags: event.modifierFlags)
            if event.clickCount == 2 { self.onOpenGlyph?(index) }
            else if caption && event.modifierFlags.isDisjoint(with: [.command, .shift]) { self.beginRename() }
        }
        gridView.onInfo = { [weak self] index in
            self?.pick(index, flags: [])
            self?.onGlyphInfo?()
        }
        gridView.onOpen = { [weak self] index in self?.select(index: index, open: true) }
        addSubview(gridScroll)

        listContainer.translatesAutoresizingMaskIntoConstraints = false
        listContainer.isHidden = true
        addSubview(listContainer)

        previewStrip.translatesAutoresizingMaskIntoConstraints = false
        previewStrip.onSelect = { [weak self] index in self?.select(index: index, open: false) }
        previewStrip.onOpen = { [weak self] index in self?.select(index: index, open: true) }
        listContainer.addSubview(previewStrip)

        buildTable()
        listContainer.addSubview(tableScroll)

        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bottomBar)
        buildBottomBar()

        NSLayoutConstraint.activate([
            gridScroll.topAnchor.constraint(equalTo: topAnchor),
            gridScroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            gridScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            gridScroll.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),

            listContainer.topAnchor.constraint(equalTo: topAnchor),
            listContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            listContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            listContainer.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),

            previewStrip.topAnchor.constraint(equalTo: listContainer.topAnchor),
            previewStrip.leadingAnchor.constraint(equalTo: listContainer.leadingAnchor),
            previewStrip.trailingAnchor.constraint(equalTo: listContainer.trailingAnchor),
            previewStrip.heightAnchor.constraint(equalToConstant: 188),

            tableScroll.topAnchor.constraint(equalTo: previewStrip.bottomAnchor),
            tableScroll.leadingAnchor.constraint(equalTo: listContainer.leadingAnchor),
            tableScroll.trailingAnchor.constraint(equalTo: listContainer.trailingAnchor),
            tableScroll.bottomAnchor.constraint(equalTo: listContainer.bottomAnchor),

            bottomBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: bottomAnchor),
            bottomBar.heightAnchor.constraint(equalToConstant: UI.statusBarHeight),
        ])
    }

    private func buildBottomBar() {
        let hairline = UI.hairlineView()
        bottomBar.addSubview(hairline)
        countLabel.alignment = .center
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addSubview(countLabel)

        zoomSlider.translatesAutoresizingMaskIntoConstraints = false
        zoomSlider.controlSize = .small
        zoomSlider.isContinuous = true
        zoomSlider.target = self
        zoomSlider.action = #selector(zoomChanged(_:))
        zoomSlider.toolTip = "Tamanho da visualização"
        zoomSlider.trackFillColor = .controlAccentColor
        bottomBar.addSubview(zoomSlider)

        zoomLabel.alignment = .right
        zoomLabel.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addSubview(zoomLabel)

        NSLayoutConstraint.activate([
            hairline.topAnchor.constraint(equalTo: bottomBar.topAnchor),
            hairline.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor),

            countLabel.centerXAnchor.constraint(equalTo: bottomBar.centerXAnchor),
            countLabel.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),

            zoomLabel.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor, constant: -10),
            zoomLabel.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),
            zoomLabel.widthAnchor.constraint(equalToConstant: 30),

            zoomSlider.trailingAnchor.constraint(equalTo: zoomLabel.leadingAnchor, constant: -5),
            zoomSlider.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),
            zoomSlider.widthAnchor.constraint(equalToConstant: 126),
        ])
    }

    private func buildTable() {
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 22
        tableView.intercellSpacing = NSSize(width: 0, height: 0)
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.backgroundColor = UI.contentBackground
        tableView.style = .fullWidth
        tableView.allowsMultipleSelection = true
        tableView.focusRingType = .none
        tableView.target = self
        tableView.doubleAction = #selector(tableDoubleClicked(_:))

        let columns: [(String, String, CGFloat, NSTextAlignment)] = [
            ("index", "#", 34, .right),
            ("export", "", 28, .center),
            ("name", "Nome", 118, .left),
            ("unicode", "Unicode", 66, .left),
            ("script", "Script", 62, .left),
            ("category", "Categoria", 72, .left),
            ("subcategory", "Subcategoria", 88, .left),
            ("width", "Largura", 54, .right),
            ("lsb", "LSB", 44, .right),
            ("rsb", "RSB", 44, .right),
            ("left", "Esq.", 44, .right),
            ("right", "Dir.", 44, .right),
        ]
        for (identifier, title, width, alignment) in columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
            column.title = title
            column.width = width
            column.minWidth = width
            column.headerCell.alignment = alignment
            column.resizingMask = .userResizingMask
            if identifier != "export" {
                column.sortDescriptorPrototype = NSSortDescriptor(key: identifier, ascending: true)
            }
            tableView.addTableColumn(column)
        }
        tableView.columnAutoresizingStyle = .noColumnAutoresizing

        tableScroll.translatesAutoresizingMaskIntoConstraints = false
        tableScroll.documentView = tableView
        tableScroll.hasVerticalScroller = true
        tableScroll.hasHorizontalScroller = true
        tableScroll.autohidesScrollers = true
        tableScroll.drawsBackground = true
        tableScroll.backgroundColor = UI.contentBackground
        tableScroll.borderType = .noBorder
        tableScroll.automaticallyAdjustsContentInsets = false
        tableScroll.contentInsets = NSEdgeInsets()
    }

    // MARK: - Configuration

    func configure(font: FontDocument, masterID: String, entries: [Int],
                   selectedIndex: Int?, sectionTitle: String, mode: Mode) {
        if font != self.font || masterID != self.masterID {
            outdatedMetrics = font.outdatedMetricsGlyphs(masterID: masterID)
        }
        if self.entries != entries || self.selectedIndex != selectedIndex || self.font.glyphs.count != font.glyphs.count {
            selection = Set([selectedIndex].compactMap { $0 }.filter(entries.contains))
            rangeAnchor = selectedIndex
        }
        self.font = font
        self.masterID = masterID
        self.entries = entries
        self.selectedIndex = selectedIndex
        self.sectionTitle = sectionTitle
        self.mode = mode
        applyMode()
        reload()
    }

    func setMode(_ mode: Mode) {
        guard self.mode != mode else { return }
        self.mode = mode
        applyMode()
        reload()
    }

    func needsListRefresh(font: FontDocument, masterID: String) -> Bool {
        mode == .list && (masterID != self.masterID || font != self.font)
    }

    func updateSelection(index: Int?) {
        if index != selectedIndex || index.map({ !selection.contains($0) }) == true {
            selection = Set([index].compactMap { $0 }.filter(entries.contains))
            rangeAnchor = index
        }
        selectedIndex = index
        gridView.additionalSelection = selection
        gridView.selectedIndex = selection.isEmpty ? nil : index
        gridView.needsDisplay = true
        previewStrip.selectedIndex = index
        syncTableSelection()
        updateCountLabel()
    }

    var glyphIndicesInDisplayOrder: [Int] {
        mode == .grid ? gridView.glyphIndicesInDisplayOrder : listEntries
    }

    func revealSelection() {
        guard mode == .grid, let selectedIndex else { return }
        layoutSubtreeIfNeeded()
        gridView.reveal(selectedIndex)
    }

    var hasListSort: Bool { !tableView.sortDescriptors.isEmpty }

    func resetListOrder() {
        tableView.sortDescriptors = []
    }

    func setGridOrder(_ order: GridOrder) {
        guard gridOrder != order else { return }
        gridOrder = order
        reloadGrid()
    }

    func reload() {
        reloadGrid()
        reloadList()
        updateCountLabel()
    }

    private func reloadGrid() {
        gridView.font = font
        gridView.masterID = masterID
        gridView.outdatedMetrics = outdatedMetrics
        let ordered: [Int]
        switch gridOrder {
        case .document: ordered = entries
        case .name: ordered = sortedEntries { font.glyphs[$0].name }
        case .unicode: ordered = sortedEntries { font.glyphs[$0].unicode }
        }
        gridView.entries = font.glyphIndicesWithAdjacentAlternates(ordered)
        gridView.additionalSelection = selection
        gridView.selectedIndex = selection.isEmpty ? nil : selectedIndex
        gridView.sectionTitle = sectionTitle
        gridView.tileScale = CGFloat(zoomSlider.doubleValue)
        gridView.needsDisplay = true
        gridView.updateFrame(width: max(gridScroll.contentSize.width, 100))
    }

    private func reloadList() {
        listEntries = sortedListEntries()
        previewStrip.font = font
        previewStrip.masterID = masterID
        previewStrip.entries = listEntries
        previewStrip.selectedIndex = selectedIndex
        previewStrip.needsDisplay = true

        syncTableSelection(reloadData: true)
    }

    /// Compute each key once. Missing values go last, with source order breaking ties.
    private func sortedEntries<Key: Comparable>(ascending: Bool = true, by key: (Int) -> Key?) -> [Int] {
        let keyed = entries.map { (index: $0, key: key($0)) }
        return keyed.sorted { lhs, rhs in
            switch (lhs.key, rhs.key) {
            case let (left?, right?) where left != right:
                return ascending ? left < right : right < left
            case (.some, nil):
                return true
            case (nil, .some):
                return false
            default:
                return lhs.index < rhs.index
            }
        }.map(\.index)
    }

    private func sortedListEntries() -> [Int] {
        guard let descriptor = tableView.sortDescriptors.first else {
            return font.glyphIndicesWithAdjacentAlternates(entries)
        }
        let ascending = descriptor.ascending
        switch descriptor.key {
        case "index": return descriptor.ascending ? entries : Array(entries.reversed())
        case "name": return sortedEntries(ascending: ascending) { font.glyphs[$0].name }
        case "unicode": return sortedEntries(ascending: ascending) { font.glyphs[$0].unicode }
        case "script": return sortedEntries(ascending: ascending) { GlyphClassifier.scriptLabel(for: font.glyphs[$0]) }
        case "category": return sortedEntries(ascending: ascending) { GlyphClassifier.category(for: font.glyphs[$0]).rawValue }
        case "subcategory": return sortedEntries(ascending: ascending) { subcategory(of: font.glyphs[$0]) }
        case "width": return sortedEntries(ascending: ascending) { font.glyphs[$0].layer(for: masterID)?.width ?? 0 }
        case "lsb": return sortedEntries(ascending: ascending) { GlyphMetrics.lsb(font, font.glyphs[$0], masterID) }
        case "rsb": return sortedEntries(ascending: ascending) { GlyphMetrics.rsb(font, font.glyphs[$0], masterID) }
        case "left": return sortedEntries(ascending: ascending) { font.glyphs[$0].leftKerningGroup }
        case "right": return sortedEntries(ascending: ascending) { font.glyphs[$0].rightKerningGroup }
        default: return entries
        }
    }

    private func subcategory(of glyph: Glyph) -> String? {
        guard let dot = glyph.name.firstIndex(of: ".") else { return nil }
        return String(glyph.name[glyph.name.index(after: dot)...])
    }

    private func applyMode() {
        gridScroll.isHidden = mode != .grid
        listContainer.isHidden = mode != .list
    }

    private func syncTableSelection(reloadData: Bool = false) {
        isSyncingSelection = true
        defer { isSyncingSelection = false }
        if reloadData { tableView.reloadData() }
        if let selectedIndex, let row = listEntries.firstIndex(of: selectedIndex) {
            let rows = IndexSet(listEntries.indices.filter { selection.contains(listEntries[$0]) })
            tableView.selectRowIndexes(rows, byExtendingSelection: false)
            tableView.scrollRowToVisible(row)
        } else {
            tableView.deselectAll(nil)
        }
    }

    private func updateCountLabel() {
        let total = font.glyphs.count
        let selected = selection.count
        let label = selected == 1 ? "1 selecionado" : selected == 0 ? "Nenhum selecionado" : "\(selected) selecionados"
        countLabel.stringValue = "\(label)  ·  \(entries.count)/\(total) glifos"
    }

    func setSelection(_ indices: Set<Int>, primary: Int?) {
        selection = indices.intersection(entries)
        selectedIndex = primary.flatMap { selection.contains($0) ? $0 : nil } ?? selection.min()
        if let selectedIndex { onSelectGlyph?(selectedIndex) }
        updateSelection(index: selectedIndex)
    }

    func pick(_ index: Int, flags: NSEvent.ModifierFlags) {
        guard entries.contains(index) else { return }
        let order = glyphIndicesInDisplayOrder
        if flags.contains(.shift), let a = rangeAnchor.flatMap(order.firstIndex), let b = order.firstIndex(of: index) {
            setSelection(Set(order[min(a,b)...max(a,b)]), primary: index)
        } else {
            rangeAnchor = index
            var chosen: Set<Int> = [index]
            if flags.contains(.command) {
                chosen = selection
                chosen.formSymmetricDifference([index])
            }
            setSelection(chosen, primary: index)
        }
    }

    func selectAllVisible() { setSelection(Set(entries), primary: selectedIndex ?? entries.first) }

    @objc func cut(_ sender: Any?) { onCutGlyphs?(.general) }
    @objc func copy(_ sender: Any?) { onCopyGlyphs?(.general) }
    @objc func paste(_ sender: Any?) { onPasteGlyphs?(.general) }

    var shortcutBindings: ShortcutBindings?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self || window?.firstResponder === tableView {
            let key = ShortcutKey(event)
            if key != .none && key == (shortcutBindings?.rename ?? ShortcutKey("\r")) {
                beginRename()
                return true
            }
            if key != .none && key == (shortcutBindings?.openSelection ?? ShortcutKey("\u{f701}", .command)) {
                onOpenSelected?()
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let key = ShortcutKey(event)
        if key != .none && key == (shortcutBindings?.rename ?? ShortcutKey("\r")) { return beginRename() }
        super.keyDown(with: event)
    }

    func beginRename() {
        guard selection.count == 1, let index = selectedIndex, font.glyphs.indices.contains(index) else { return }
        let field = NSTextField(string: font.glyphs[index].name)
        let host: NSView
        if mode == .grid, let tile = gridView.tileRects[index] {
            gridView.reveal(index)
            host = gridView
            field.frame = NSRect(x: tile.minX, y: tile.maxY - 21, width: tile.width, height: 22)
        } else if let row = listEntries.firstIndex(of: index) {
            tableView.scrollRowToVisible(row)
            host = tableView
            field.frame = tableView.frameOfCell(atColumn: tableView.column(withIdentifier: .init("name")), row: row)
        } else { return }
        renameField?.removeFromSuperview()
        field.tag = index
        field.alignment = .center
        field.delegate = self
        renameField = field
        host.addSubview(field)
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    private func select(index: Int, open: Bool) {
        pick(index, flags: [])
        if open { onOpenGlyph?(index) }
    }

    override func layout() {
        super.layout()
        let width = gridScroll.contentSize.width
        if width > 10 {
            gridView.updateFrame(width: width)
        }
    }

    @objc private func zoomChanged(_ sender: NSSlider) {
        let value = CGFloat(sender.doubleValue)
        gridView.tileScale = value
        previewStrip.zoom = value
        zoomLabel.stringValue = "\(Int(value * 100))%"
        gridView.updateFrame(width: max(gridScroll.contentSize.width, 100))
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int { listEntries.count }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        reloadList()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let tableColumn, listEntries.indices.contains(row) else { return nil }
        let id = tableColumn.identifier.rawValue
        let glyphIndex = listEntries[row]
        let glyph = font.glyphs[glyphIndex]
        let layer = glyph.layer(for: masterID)

        if id == "export" {
            let identifier = NSUserInterfaceItemIdentifier("ExportCell")
            var cell = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView
            if cell == nil {
                let c = NSTableCellView()
                c.identifier = identifier
                let check = NSButton(checkboxWithTitle: "", target: self,
                                     action: #selector(exportToggled(_:)))
                check.controlSize = .small
                check.translatesAutoresizingMaskIntoConstraints = false
                c.addSubview(check)
                NSLayoutConstraint.activate([
                    check.centerXAnchor.constraint(equalTo: c.centerXAnchor),
                    check.centerYAnchor.constraint(equalTo: c.centerYAnchor),
                ])
                cell = c
            }
            let check = cell?.subviews.compactMap { $0 as? NSButton }.first
            check?.tag = glyphIndex
            check?.state = glyph.export ? .on : .off
            return cell
        }

        let identifier = NSUserInterfaceItemIdentifier("TextCell-\(id)")
        var cell = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView
        if cell == nil {
            let c = NSTableCellView()
            c.identifier = identifier
            let field = UI.label("", size: 10.5, color: .labelColor)
            field.translatesAutoresizingMaskIntoConstraints = false
            field.lineBreakMode = .byTruncatingTail
            c.addSubview(field)
            c.textField = field
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 5),
                field.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -5),
                field.centerYAnchor.constraint(equalTo: c.centerYAnchor),
            ])
            cell = c
        }
        let field = cell?.textField
        field?.alignment = tableColumn.headerCell.alignment
        field?.font = .systemFont(ofSize: 10.5,
                                  weight: id == "name" ? .medium : .regular)
        field?.textColor = .labelColor
        if id == "index" {
            field?.stringValue = String(glyphIndex)
        } else if id == "name" {
            field?.stringValue = glyph.name
        } else if id == "unicode" {
            field?.stringValue = glyph.displayUnicode
            field?.font = .monospacedDigitSystemFont(ofSize: 9.5, weight: .regular)
        } else if id == "script" {
            field?.stringValue = GlyphClassifier.scriptLabel(for: glyph)
        } else if id == "category" {
            field?.stringValue = GlyphClassifier.category(for: glyph).rawValue
        } else if id == "subcategory" {
            field?.stringValue = subcategory(of: glyph) ?? "—"
        } else if id == "width" {
            field?.stringValue = String(format: "%.0f", layer?.width ?? 0)
            field?.font = .monospacedDigitSystemFont(ofSize: 9.5, weight: .regular)
        } else if id == "lsb" {
            field?.stringValue = String(format: "%.0f", GlyphMetrics.lsb(font, glyph, masterID))
            field?.font = .monospacedDigitSystemFont(ofSize: 9.5, weight: .regular)
        } else if id == "rsb" {
            field?.stringValue = String(format: "%.0f", GlyphMetrics.rsb(font, glyph, masterID))
            field?.font = .monospacedDigitSystemFont(ofSize: 9.5, weight: .regular)
        } else {
            let group = id == "left" ? glyph.leftKerningGroup : glyph.rightKerningGroup
            field?.stringValue = group ?? "—"
        }
        // Metrics keys out of date: the sidebearing and width columns in amber.
        if ["width", "lsb", "rsb"].contains(id), outdatedMetrics.contains(glyphIndex) {
            field?.textColor = Tokens.amber
            field?.toolTip = "As metrics keys dão outro valor (Fonte → Verificar métricas…)."
        } else {
            field?.toolTip = nil
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isSyncingSelection else { return }
        let row = tableView.selectedRow
        guard listEntries.indices.contains(row) else { return }
        let indexes = Set(tableView.selectedRowIndexes.compactMap { listEntries.indices.contains($0) ? listEntries[$0] : nil })
        setSelection(indexes, primary: listEntries[row])
    }

    @objc private func tableDoubleClicked(_ sender: Any?) {
        let row = tableView.clickedRow
        guard listEntries.indices.contains(row) else { return }
        onOpenGlyph?(listEntries[row])
    }

    @objc private func exportToggled(_ sender: NSButton) {
        guard font.glyphs.indices.contains(sender.tag) else { return }
        onToggleExport?(sender.tag)
    }
}

// MARK: - Grid

extension FontOverviewView: NSTextFieldDelegate {
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard control === renameField, selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        let field = renameField
        renameField = nil
        field?.abortEditing()
        field?.removeFromSuperview()
        window?.makeFirstResponder(self)
        return true
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = renameField, notification.object as? NSTextField === field else { return }
        let cancelled = (notification.userInfo?["NSTextMovement"] as? Int) == NSTextMovement.cancel.rawValue
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        renameField = nil
        field.removeFromSuperview()
        if !cancelled, !name.isEmpty { onRename?(field.tag, name) }
        if !isHidden, window?.firstResponder is NSTextView { window?.makeFirstResponder(self) }
    }
}

final class FontGridView: NSView {
    var font = FontDocument()
    var masterID = ""
    var outdatedMetrics: Set<Int> = []
    var entries: [Int] = []
    var selectedIndex: Int?
    var additionalSelection: Set<Int> = []
    var onPress: ((Int, NSEvent, Bool) -> Void)?
    var onInfo: ((Int) -> Void)?
    var sectionTitle = "All, All"
    var tileScale: CGFloat = 1.0
    var paletteIndex = 0
    var onSelect: ((Int) -> Void)?
    var onOpen: ((Int) -> Void)?

    private struct GridSection {
        var title: String
        var category: GlyphCategory
        var script: GlyphScript
        var indices: [Int]
    }

    private var hoveredIndex: Int?
    private var tracking: NSTrackingArea?
    private(set) var tileRects: [Int: NSRect] = [:]
    private var headers: [(String, CGFloat)] = []
    private static let headerHeight: CGFloat = 40
    private static let margin: CGFloat = 10

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    var glyphIndicesInDisplayOrder: [Int] { makeSections().flatMap(\.indices) }

    private func makeSections() -> [GridSection] {
        var order: [String] = []
        var groups: [String: GridSection] = [:]
        var baseSections: [String: (GlyphCategory, GlyphScript)] = [:]
        let keepsAlternatesTogether = font.keepsAlternatesTogether
        for index in entries {
            guard font.glyphs.indices.contains(index) else { continue }
            let glyph = font.glyphs[index]
            let baseName = keepsAlternatesTogether ? glyph.alternateBaseName : nil
            let baseSection = baseName.flatMap { baseSections[$0] }
            let category = baseSection?.0 ?? GlyphClassifier.category(for: glyph)
            let script = baseSection?.1 ?? GlyphClassifier.script(for: glyph)
            if keepsAlternatesTogether, baseName == nil {
                baseSections[glyph.name] = (category, script)
            }
            let title = category.sectionTitle(script: script)
            if groups[title] == nil {
                order.append(title)
                groups[title] = GridSection(title: title, category: category,
                                            script: script, indices: [])
            }
            groups[title]?.indices.append(index)
        }
        let categoryOrder = Dictionary(uniqueKeysWithValues:
            GlyphCategory.allCases.enumerated().map { ($1, $0) })
        let scriptOrder: [GlyphScript: Int] = [
            .latin: 0, .greek: 1, .cyrillic: 2, .arabic: 3,
            .hebrew: 4, .devanagari: 5, .cjk: 6, .other: 7, .unknown: 8,
        ]
        return order.compactMap { groups[$0] }.sorted { lhs, rhs in
            let lc = categoryOrder[lhs.category] ?? 99
            let rc = categoryOrder[rhs.category] ?? 99
            if lc != rc { return lc < rc }
            let ls = scriptOrder[lhs.script] ?? 99
            let rs = scriptOrder[rhs.script] ?? 99
            if ls != rs { return ls < rs }
            return lhs.title < rhs.title
        }
    }

    /// Zoom controls both axes. A wider window fits more columns without
    /// changing the type size or stretching the selection under the cursor.
    func updateFrame(width: CGFloat) {
        let available = max(1, floor(width - Self.margin * 2))
        let side = max(65, min(available, (100 * tileScale).rounded()))
        let gap: CGFloat = 1
        let step = side + gap
        let columns = max(1, Int((available + gap) / step))
        headers.removeAll(keepingCapacity: true)
        tileRects.removeAll(keepingCapacity: true)
        var y: CGFloat = 0
        for section in makeSections() {
            if !headers.isEmpty { y += 25 }
            headers.append((section.title, y))
            y += Self.headerHeight
            for (position, fontIndex) in section.indices.enumerated() {
                let row = position / columns
                let col = position % columns
                tileRects[fontIndex] = NSRect(x: Self.margin + CGFloat(col) * step,
                                             y: y + CGFloat(row) * step,
                                             width: side, height: side)
            }
            let rows = (section.indices.count + columns - 1) / columns
            y += CGFloat(rows) * step - gap
        }
        let height = max(y + Self.margin, enclosingScrollView?.contentSize.height ?? 0)
        if frame.width != width || frame.height != height {
            frame = NSRect(x: 0, y: 0, width: width, height: height)
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        UI.gridBackground.setFill()
        dirtyRect.fill()

        let headerAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 24, weight: NSFont.Weight(-0.15)),
            .foregroundColor: NSColor.textColor,
        ]
        for (title, y) in headers where y < dirtyRect.maxY && y + Self.headerHeight > dirtyRect.minY {
            (title as NSString).draw(at: NSPoint(x: Self.margin + 10, y: y + 8), withAttributes: headerAttrs)
        }

        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let master = font.masters.first { $0.id == masterID } ?? font.primaryMaster
        let ascender = master?.ascender ?? 800
        let descender = master?.descender ?? -200
        let span = max(1, ascender - descender)
        let capHeight = max(1, master?.capHeight ?? 700)
        let em = Double(max(1, font.unitsPerEm))
        for fontIndex in entries {
            guard let inner = tileRects[fontIndex], inner.intersects(dirtyRect) else { continue }

            let selected = fontIndex == selectedIndex || additionalSelection.contains(fontIndex)
            if selected || fontIndex == hoveredIndex {
                (selected ? UI.selectedTile : UI.hoverTile).setFill()
                NSBezierPath(roundedRect: inner, xRadius: 5, yRadius: 5).fill()
            }

            guard font.glyphs.indices.contains(fontIndex) else { continue }
            let glyph = font.glyphs[fontIndex]
            guard let layer = glyph.layer(for: masterID) else { continue }
            // Keep the full ascender/descender span above the caption.
            let box = inner.insetBy(dx: 4, dy: 3).divided(atDistance: 13, from: .maxYEdge).remainder
            let scale = min(box.height / span, inner.height * 0.5 / capHeight,
                            box.width / max(layer.width, em * 0.42))
            let baseline = min(box.maxY + descender * scale,
                               max(box.minY + ascender * scale, inner.minY + inner.height * 0.70))
            let x = inner.midX - CGFloat(layer.width) * scale / 2

            let empty = layer.paths.isEmpty && layer.components.isEmpty
            context.saveGState()
            context.clip(to: box)
            context.translateBy(x: x, y: baseline)
            context.scaleBy(x: scale, y: -scale)
            let stroke = selected ? UI.glyphPreviewSelected : UI.glyphPreview
            let colored = GlyphPathBuilder.drawColors(for: glyph, font: font, masterID: masterID,
                                                       paletteIndex: paletteIndex, in: context, fallback: stroke.cgColor)
            if !colored && !empty {
                context.addPath(GlyphPathBuilder.path(for: layer, font: font, masterID: masterID))
                context.setStrokeColor(stroke.cgColor)
                context.setLineWidth(1.0 / scale)
                context.setLineJoin(.round)
                context.strokePath()
            }
            context.restoreGState()
            if empty && !colored {
                drawPlaceholder(for: glyph, in: box, baseline: baseline, selected: selected, context: context)
            }

            drawCaption(glyph, in: inner)

            if outdatedMetrics.contains(fontIndex) {
                // A short amber bar under the name: metrics keys out of date.
                Tokens.amber.setFill()
                NSBezierPath(roundedRect: NSRect(x: inner.midX - 8, y: inner.maxY - 2, width: 16, height: 2),
                             xRadius: 1.25, yRadius: 1.25).fill()
            }

            if !glyph.export {
                NSColor.tertiaryLabelColor.withAlphaComponent(0.5).setFill()
                NSBezierPath(ovalIn: NSRect(x: inner.minX + 4, y: inner.maxY - 10,
                                            width: 4, height: 4)).fill()
            }
        }
    }

    private func drawCaption(_ glyph: Glyph, in tile: CGRect) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        let label = CGRect(x: tile.minX + 10, y: tile.maxY - 15, width: tile.width - 22, height: 15)
        (glyph.name as NSString).draw(in: label, withAttributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.textColor, .paragraphStyle: style,
        ])
        guard glyph.unicode != nil else { return }
        let badge = CGRect(x: tile.maxX - 12, y: tile.maxY - 11, width: 8, height: 8)
        NSColor.labelColor.withAlphaComponent(0.16).setFill()
        NSBezierPath(roundedRect: badge, xRadius: 1.5, yRadius: 1.5).fill()
        ("U" as NSString).draw(in: badge, withAttributes: [
            .font: NSFont.systemFont(ofSize: 6, weight: .bold),
            .foregroundColor: UI.gridBackground.withAlphaComponent(0.7), .paragraphStyle: style,
        ])
    }

    // Share the editor's reference face while keeping the grid's fixed baseline.
    private func drawPlaceholder(for glyph: Glyph, in box: CGRect, baseline: CGFloat, selected: Bool, context: CGContext) {
        guard let line = GlyphGuide.line(for: glyph, size: box.width * 0.74, opacity: selected ? 0.22 : 0.18) else { return }
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        guard !bounds.isEmpty else { return }
        let factor = min(1, box.width / bounds.width, box.height / bounds.height)
        let y = min(box.maxY + bounds.minY * factor, max(box.minY + bounds.maxY * factor, baseline))
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: box)
        context.translateBy(x: box.midX - bounds.midX * factor, y: y)
        context.scaleBy(x: factor, y: -factor)
        context.textMatrix = .identity
        context.textPosition = .zero
        CTLineDraw(line, context)
    }

    func reveal(_ index: Int) {
        guard let tile = tileRects[index] else { return }
        // Include the heading when the newly added glyph starts a section.
        scrollToVisible(tile.union(tile.offsetBy(dx: 0, dy: -Self.headerHeight)))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseMoved, .mouseEnteredAndExited,
                                            .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let hit = tileRects.first { $0.value.contains(p) }?.key
        if hit != hoveredIndex {
            if let previous = hoveredIndex, let rect = tileRects[previous] { setNeedsDisplay(rect) }
            hoveredIndex = hit
            if let hit, let rect = tileRects[hit] { setNeedsDisplay(rect) }
        }
    }

    override func mouseExited(with event: NSEvent) {
        if let previous = hoveredIndex, let rect = tileRects[previous] { setNeedsDisplay(rect) }
        hoveredIndex = nil
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let hit = tileRects.first(where: { $0.value.contains(p) })?.key else { return }
        if let onPress, let tile = tileRects[hit] {
            return onPress(hit, event, p.y >= tile.maxY - 15 && abs(p.x - tile.midX) < tile.width * 0.36)
        }
        onSelect?(hit)
        if event.clickCount >= 2 { onOpen?(hit) }
    }

    override func rightMouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let hit = tileRects.first(where: { $0.value.contains(p) })?.key { onInfo?(hit) }
    }
}

// MARK: - Preview strip

final class FontPreviewStrip: NSView {
    var font = FontDocument()
    var masterID = ""
    var entries: [Int] = []
    var selectedIndex: Int?
    var zoom: CGFloat = 1.0
    var onSelect: ((Int) -> Void)?
    var onOpen: ((Int) -> Void)?

    private var cellRects: [Int: NSRect] = [:]
    private var hoveredIndex: Int?
    private var tracking: NSTrackingArea?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        UI.previewPanelGray.setFill()
        bounds.fill()

        let stripe: CGFloat = 116
        NSColor.black.withAlphaComponent(0.035).setFill()
        var x: CGFloat = 0
        while x < bounds.width {
            NSRect(x: x, y: 0, width: 1, height: bounds.height).fill()
            x += stripe
        }

        guard !entries.isEmpty, let context = NSGraphicsContext.current?.cgContext else { return }
        let centerPosition = max(0, entries.firstIndex(of: selectedIndex ?? -1) ?? entries.count / 2)
        let visible = max(3, min(7, Int(bounds.width / 150)))
        let half = visible / 2
        let start = max(0, min(entries.count - visible, centerPosition - half))
        let end = min(entries.count, start + visible)
        let count = max(1, end - start)
        let cellWidth = bounds.width / CGFloat(count)
        let cardWidth = min(210, cellWidth - 18)
        let cardHeight = bounds.height - 12

        var rects: [Int: NSRect] = [:]
        for (offset, position) in (start..<end).enumerated() {
            let index = entries[position]
            let cell = NSRect(x: CGFloat(offset) * cellWidth, y: 0,
                              width: cellWidth, height: bounds.height)
            rects[index] = cell
            let isSelected = index == selectedIndex
            if isSelected {
                let card = NSRect(x: cell.midX - cardWidth / 2, y: 6,
                                  width: cardWidth, height: cardHeight)
                NSColor.textBackgroundColor.setFill()
                let path = NSBezierPath(roundedRect: card, xRadius: 2, yRadius: 2)
                path.fill()
                NSColor.black.withAlphaComponent(0.16).setStroke()
                path.lineWidth = 0.6
                path.stroke()
            }

            guard font.glyphs.indices.contains(index) else { continue }
            let glyph = font.glyphs[index]
            guard let layer = glyph.layer(for: masterID) else { continue }
            let master = font.masters.first { $0.id == masterID } ?? font.primaryMaster
            let em = Double(max(1, font.unitsPerEm))
            let span = max(1.0, (master?.ascender ?? 800) - (master?.descender ?? -200))
            let boxHeight = bounds.height - 40
            let s = min(boxHeight / span,
                        (cellWidth - 24) / max(layer.width, em * 0.35))
            let scale = CGFloat(max(0.02, s)) * (isSelected ? 1.0 : 0.96)
            let baseline = bounds.height - 27
            let gx = cell.midX - CGFloat(layer.width) * scale / 2

            context.saveGState()
            context.clip(to: cell.insetBy(dx: 2, dy: 3))
            context.translateBy(x: gx, y: baseline)
            context.scaleBy(x: scale, y: -scale)
            let path = GlyphPathBuilder.path(for: layer, font: font, masterID: masterID)
            context.addPath(path)
            let alpha: CGFloat = isSelected ? 0.62 : 0.34
            context.setStrokeColor(NSColor.white.withAlphaComponent(alpha).cgColor)
            context.setLineWidth(1.0 / scale)
            context.setLineJoin(.round)
            context.strokePath()
            context.restoreGState()
        }
        cellRects = rects
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseMoved, .mouseEnteredAndExited,
                                            .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let hit = cellRects.first { $0.value.contains(p) }?.key
        if hit != hoveredIndex {
            hoveredIndex = hit
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let hit = cellRects.first(where: { $0.value.contains(p) })?.key else { return }
        onSelect?(hit)
        if event.clickCount >= 2 { onOpen?(hit) }
    }
}
