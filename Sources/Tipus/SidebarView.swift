import AppKit
import TipusCore

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

final class SidebarView: NSView, NSSearchFieldDelegate,
    NSTableViewDataSource, NSTableViewDelegate {

    enum Mode { case font, edit }
    enum EditTab { case glyphs, layers }

    var onFilterChange: ((GlyphFilter) -> Void)?
    var onSelectGlyph: ((Int) -> Void)?
    var onOpenGlyph: ((Int) -> Void)?
    var onSelectMaster: ((String) -> Void)?
    var onAddGlyph: (() -> Void)?
    var onDeleteGlyph: (() -> Void)?
    var onToggleExport: ((Int) -> Void)?
    var onUnicodeTagClick: ((String) -> Void)?

    private(set) var mode: Mode = .font
    private var filter = GlyphFilter()
    private var font = FontDocument()
    private var masterID = ""
    private var currentGlyphIndex = 0
    private var editTab: EditTab = .glyphs

    private let searchField = NSSearchField()
    private let fontContent = NSView()
    private let editContent = NSView()
    private let fontScroll = NSScrollView()
    private let editScroll = NSScrollView()
    private let filterPanel = NSView()
    private let footer = NSView()
    private let segmented = NSSegmentedControl(labels: ["Glifos", "Camadas"],
                                              trackingMode: .selectOne,
                                              target: nil, action: nil)
    private let glyphTable = NSTableView()
    private let layerTable = NSTableView()
    private let glyphScroll = NSScrollView()
    private let layerScroll = NSScrollView()

    private var allRow: SidebarRowButton!
    private var categoryRows: [SidebarRowButton] = []
    private var scriptRows: [SidebarRowButton] = []
    private var selectedCategory: GlyphCategory?
    private var selectedScript: GlyphScript?
    private var filteredGlyphIndices: [Int] = []
    private var masterIDs: [String] = []
    private var isSyncing = false

    private let selectedGlyphName = UI.label("—", size: 11, weight: .semibold)
    private let selectedGlyphWidth = UI.label("", size: 10, color: .secondaryLabelColor)
    /// Sidebearings, width and kerning groups of the selected glyph.
    let metricsView = GlyphMetricsView()
    private let exportCheck = NSButton(checkboxWithTitle: "Export", target: nil, action: nil)
    private let colorDots = ColorDotView()
    private let unicodeTag = AccentTagView()
    private let unicodeRow = NSStackView()
    private let emptySelectionLabel = UI.label("Nenhum glifo selecionado", size: 10,
                                                color: .tertiaryLabelColor)
    private var filterContent = NSStackView()

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        UI.sidebarBackground.setFill()
        bounds.fill()
    }

    // MARK: - Construction

    private func build() {
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholderString = "Search"
        searchField.font = .systemFont(ofSize: 11)
        searchField.controlSize = .small
        searchField.focusRingType = .exterior
        searchField.delegate = self
        searchField.sendsSearchStringImmediately = true
        addSubview(searchField)

        fontContent.translatesAutoresizingMaskIntoConstraints = false
        editContent.translatesAutoresizingMaskIntoConstraints = false
        addSubview(fontContent)
        addSubview(editContent)
        editContent.isHidden = true

        footer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(footer)

        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            searchField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            searchField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            searchField.heightAnchor.constraint(equalToConstant: 24),

            fontContent.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 7),
            fontContent.leadingAnchor.constraint(equalTo: leadingAnchor),
            fontContent.trailingAnchor.constraint(equalTo: trailingAnchor),
            fontContent.bottomAnchor.constraint(equalTo: footer.topAnchor),

            editContent.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 7),
            editContent.leadingAnchor.constraint(equalTo: leadingAnchor),
            editContent.trailingAnchor.constraint(equalTo: trailingAnchor),
            editContent.bottomAnchor.constraint(equalTo: footer.topAnchor),

            footer.leadingAnchor.constraint(equalTo: leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: bottomAnchor),
            footer.heightAnchor.constraint(equalToConstant: 27),
        ])

        buildFontContent()
        buildEditContent()
        buildFooter()
    }

    private func buildFontContent() {
        fontScroll.translatesAutoresizingMaskIntoConstraints = false
        fontScroll.hasVerticalScroller = true
        fontScroll.autohidesScrollers = true
        fontScroll.drawsBackground = false
        fontScroll.borderType = .noBorder
        fontScroll.automaticallyAdjustsContentInsets = false
        fontScroll.contentInsets = NSEdgeInsets()
        fontContent.addSubview(fontScroll)

        filterPanel.translatesAutoresizingMaskIntoConstraints = false
        fontContent.addSubview(filterPanel)

        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stack)
        fontScroll.documentView = doc

        NSLayoutConstraint.activate([
            fontScroll.topAnchor.constraint(equalTo: fontContent.topAnchor),
            fontScroll.leadingAnchor.constraint(equalTo: fontContent.leadingAnchor),
            fontScroll.trailingAnchor.constraint(equalTo: fontContent.trailingAnchor),
            fontScroll.bottomAnchor.constraint(equalTo: filterPanel.topAnchor),

            filterPanel.leadingAnchor.constraint(equalTo: fontContent.leadingAnchor),
            filterPanel.trailingAnchor.constraint(equalTo: fontContent.trailingAnchor),
            filterPanel.bottomAnchor.constraint(equalTo: fontContent.bottomAnchor),
            filterPanel.heightAnchor.constraint(equalToConstant: 236),

            doc.leadingAnchor.constraint(equalTo: fontScroll.contentView.leadingAnchor),
            doc.trailingAnchor.constraint(equalTo: fontScroll.contentView.trailingAnchor),
            doc.topAnchor.constraint(equalTo: fontScroll.contentView.topAnchor),
            doc.widthAnchor.constraint(equalTo: fontScroll.contentView.widthAnchor),
            doc.heightAnchor.constraint(greaterThanOrEqualTo: fontScroll.contentView.heightAnchor),

            stack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 3),
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -6),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -8),
        ])

        allRow = SidebarRowButton(title: "Todos", symbol: "square.grid.2x2",
                                  target: self, action: #selector(allTapped(_:)))
        allRow.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(allRow)
        allRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        allRow.selectedRow = true

        addSectionTitle("CATEGORIAS", to: stack)

        for (index, category) in GlyphCategory.allCases.enumerated() {
            let symbols: [GlyphCategory: String] = [
                .letter: "character", .number: "number", .separator: "arrow.left.and.right",
                .punctuation: "text.quote", .symbol: "star", .mark: "circle.dashed",
                .other: "ellipsis",
            ]
            let row = SidebarRowButton(title: category.title,
                                       symbol: symbols[category] ?? "circle",
                                       chevron: true,
                                       target: self, action: #selector(categoryTapped(_:)))
            row.tag = index
            row.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            categoryRows.append(row)
        }

        addSectionTitle("IDIOMAS", to: stack)
        for (index, item) in scripts.enumerated() {
            let row = SidebarRowButton(title: item.title, symbol: "globe",
                                       chevron: true,
                                       target: self, action: #selector(scriptTapped(_:)))
            row.tag = 100 + index
            row.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            scriptRows.append(row)
        }

        buildFilterPanel()
    }

    private func addSectionTitle(_ text: String, to stack: NSStackView) {
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.heightAnchor.constraint(equalToConstant: 8).isActive = true
        stack.addArrangedSubview(spacer)
        let label = UI.sectionLabel(text)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.heightAnchor.constraint(equalToConstant: 16).isActive = true
        stack.addArrangedSubview(label)
        label.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: 8).isActive = true
    }

    private func buildFilterPanel() {
        let topLine = UI.hairlineView()
        filterPanel.addSubview(topLine)
        NSLayoutConstraint.activate([
            topLine.topAnchor.constraint(equalTo: filterPanel.topAnchor),
            topLine.leadingAnchor.constraint(equalTo: filterPanel.leadingAnchor),
            topLine.trailingAnchor.constraint(equalTo: filterPanel.trailingAnchor),
        ])

        let header = NSStackView()
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 6
        header.translatesAutoresizingMaskIntoConstraints = false
        let filterTitle = UI.sectionLabel("FILTROS")
        header.addArrangedSubview(filterTitle)
        let plus = HoverIconButton(symbol: "plus", tooltip: "Novo filtro",
                                   target: nil, action: nil)
        plus.isEnabled = false
        header.addArrangedSubview(plus)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        header.addArrangedSubview(spacer)
        let sort = HoverIconButton(symbol: "arrow.up.arrow.down", tooltip: "Ordenar",
                                   target: nil, action: nil)
        sort.isEnabled = false
        header.addArrangedSubview(sort)
        filterPanel.addSubview(header)

        selectedGlyphName.translatesAutoresizingMaskIntoConstraints = false
        selectedGlyphWidth.translatesAutoresizingMaskIntoConstraints = false
        let nameRow = NSStackView(views: [selectedGlyphName, selectedGlyphWidth])
        nameRow.orientation = .horizontal
        nameRow.alignment = .firstBaseline
        nameRow.spacing = 8
        nameRow.translatesAutoresizingMaskIntoConstraints = false
        filterPanel.addSubview(nameRow)

        metricsView.translatesAutoresizingMaskIntoConstraints = false
        filterPanel.addSubview(metricsView)

        exportCheck.target = self
        exportCheck.action = #selector(exportToggled(_:))
        exportCheck.controlSize = .small
        exportCheck.font = .systemFont(ofSize: 10.5)
        exportCheck.translatesAutoresizingMaskIntoConstraints = false
        filterPanel.addSubview(exportCheck)

        colorDots.translatesAutoresizingMaskIntoConstraints = false
        filterPanel.addSubview(colorDots)

        let tagsLabel = UI.label("Tags", size: 9.5, color: .secondaryLabelColor)
        let tagsPlus = UI.label("＋", size: 10, color: .tertiaryLabelColor)
        let tagsRow = NSStackView(views: [tagsLabel, tagsPlus])
        tagsRow.orientation = .horizontal
        tagsRow.spacing = 6
        tagsRow.translatesAutoresizingMaskIntoConstraints = false
        filterPanel.addSubview(tagsRow)

        let unicodeLabel = UI.label("Unicode", size: 9.5, color: .secondaryLabelColor)
        unicodeLabel.translatesAutoresizingMaskIntoConstraints = false
        unicodeTag.text = "0041"
        unicodeTag.translatesAutoresizingMaskIntoConstraints = false
        unicodeTag.action = { [weak self] in
            guard let self else { return }
            self.onUnicodeTagClick?(self.unicodeTag.text)
        }
        unicodeRow.orientation = .horizontal
        unicodeRow.alignment = .centerY
        unicodeRow.spacing = 7
        unicodeRow.addArrangedSubview(unicodeLabel)
        unicodeRow.addArrangedSubview(unicodeTag)
        unicodeRow.translatesAutoresizingMaskIntoConstraints = false
        filterPanel.addSubview(unicodeRow)

        emptySelectionLabel.translatesAutoresizingMaskIntoConstraints = false
        filterPanel.addSubview(emptySelectionLabel)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: filterPanel.topAnchor, constant: 9),
            header.leadingAnchor.constraint(equalTo: filterPanel.leadingAnchor, constant: 14),
            header.trailingAnchor.constraint(equalTo: filterPanel.trailingAnchor, constant: -10),

            nameRow.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 7),
            nameRow.leadingAnchor.constraint(equalTo: filterPanel.leadingAnchor, constant: 14),

            metricsView.topAnchor.constraint(equalTo: nameRow.bottomAnchor, constant: 6),
            metricsView.leadingAnchor.constraint(equalTo: filterPanel.leadingAnchor, constant: 12),
            metricsView.trailingAnchor.constraint(equalTo: filterPanel.trailingAnchor, constant: -12),

            exportCheck.topAnchor.constraint(equalTo: metricsView.bottomAnchor, constant: 5),
            exportCheck.leadingAnchor.constraint(equalTo: filterPanel.leadingAnchor, constant: 12),

            colorDots.topAnchor.constraint(equalTo: exportCheck.bottomAnchor, constant: 4),
            colorDots.leadingAnchor.constraint(equalTo: filterPanel.leadingAnchor, constant: 14),
            colorDots.trailingAnchor.constraint(lessThanOrEqualTo: filterPanel.trailingAnchor, constant: -10),
            colorDots.heightAnchor.constraint(equalToConstant: 20),

            tagsRow.topAnchor.constraint(equalTo: colorDots.bottomAnchor, constant: 3),
            tagsRow.leadingAnchor.constraint(equalTo: filterPanel.leadingAnchor, constant: 14),

            unicodeRow.topAnchor.constraint(equalTo: tagsRow.bottomAnchor, constant: 4),
            unicodeRow.leadingAnchor.constraint(equalTo: filterPanel.leadingAnchor, constant: 14),
            unicodeRow.bottomAnchor.constraint(lessThanOrEqualTo: filterPanel.bottomAnchor, constant: -6),

            emptySelectionLabel.centerYAnchor.constraint(equalTo: filterPanel.centerYAnchor),
            emptySelectionLabel.centerXAnchor.constraint(equalTo: filterPanel.centerXAnchor),
        ])
    }

    private func buildEditContent() {
        segmented.target = self
        segmented.action = #selector(editTabChanged(_:))
        segmented.selectedSegment = 0
        segmented.controlSize = .small
        segmented.translatesAutoresizingMaskIntoConstraints = false
        editContent.addSubview(segmented)

        for table in [glyphTable, layerTable] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("item"))
            column.resizingMask = .autoresizingMask
            table.addTableColumn(column)
            table.headerView = nil
            table.rowHeight = 25
            table.intercellSpacing = NSSize(width: 0, height: 1)
            table.backgroundColor = .clear
            table.focusRingType = .none
            table.allowsEmptySelection = true
            table.dataSource = self
            table.delegate = self
            table.style = .plain
            table.target = self
            table.doubleAction = #selector(glyphTableDoubleClicked(_:))
        }

        glyphScroll.translatesAutoresizingMaskIntoConstraints = false
        glyphScroll.documentView = glyphTable
        glyphScroll.hasVerticalScroller = true
        glyphScroll.autohidesScrollers = true
        glyphScroll.drawsBackground = false
        glyphScroll.borderType = .noBorder
        glyphScroll.automaticallyAdjustsContentInsets = false

        layerScroll.translatesAutoresizingMaskIntoConstraints = false
        layerScroll.documentView = layerTable
        layerScroll.hasVerticalScroller = true
        layerScroll.autohidesScrollers = true
        layerScroll.drawsBackground = false
        layerScroll.borderType = .noBorder
        layerScroll.automaticallyAdjustsContentInsets = false
        layerScroll.isHidden = true

        editContent.addSubview(glyphScroll)
        editContent.addSubview(layerScroll)

        let add = HoverIconButton(symbol: "plus", tooltip: "Novo glifo",
                                  target: self, action: #selector(addGlyphTapped(_:)))
        let remove = HoverIconButton(symbol: "minus", tooltip: "Excluir glifo",
                                     target: self, action: #selector(deleteGlyphTapped(_:)))
        let footerSpacer = NSView()
        let footerRow = NSStackView(views: [add, remove, footerSpacer])
        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.spacing = 2
        footerRow.translatesAutoresizingMaskIntoConstraints = false
        editContent.addSubview(footerRow)

        NSLayoutConstraint.activate([
            segmented.topAnchor.constraint(equalTo: editContent.topAnchor, constant: 2),
            segmented.leadingAnchor.constraint(equalTo: editContent.leadingAnchor, constant: 10),
            segmented.trailingAnchor.constraint(equalTo: editContent.trailingAnchor, constant: -10),
            segmented.heightAnchor.constraint(equalToConstant: 23),

            glyphScroll.topAnchor.constraint(equalTo: segmented.bottomAnchor, constant: 7),
            glyphScroll.leadingAnchor.constraint(equalTo: editContent.leadingAnchor, constant: 5),
            glyphScroll.trailingAnchor.constraint(equalTo: editContent.trailingAnchor, constant: -5),
            glyphScroll.bottomAnchor.constraint(equalTo: footerRow.topAnchor, constant: -5),

            layerScroll.topAnchor.constraint(equalTo: segmented.bottomAnchor, constant: 7),
            layerScroll.leadingAnchor.constraint(equalTo: editContent.leadingAnchor, constant: 5),
            layerScroll.trailingAnchor.constraint(equalTo: editContent.trailingAnchor, constant: -5),
            layerScroll.bottomAnchor.constraint(equalTo: footerRow.topAnchor, constant: -5),

            footerRow.leadingAnchor.constraint(equalTo: editContent.leadingAnchor, constant: 8),
            footerRow.trailingAnchor.constraint(equalTo: editContent.trailingAnchor, constant: -8),
            footerRow.bottomAnchor.constraint(equalTo: editContent.bottomAnchor, constant: -3),
            footerRow.heightAnchor.constraint(equalToConstant: 24),
        ])
    }

    private func buildFooter() {
        let hairline = UI.hairlineView()
        footer.addSubview(hairline)
        let help = HoverIconButton(symbol: "questionmark.circle", tooltip: "Ajuda",
                                   target: nil, action: nil)
        help.isEnabled = false
        let settings = HoverIconButton(symbol: "gearshape", tooltip: "Configurações",
                                       target: nil, action: nil)
        settings.isEnabled = false
        let version = UI.label("\(ProductIdentity.name) \(ProductIdentity.version)", size: 9, color: .tertiaryLabelColor)
        let spacer = NSView()
        let row = NSStackView(views: [help, settings, spacer, version])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 2
        row.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(row)

        NSLayoutConstraint.activate([
            hairline.topAnchor.constraint(equalTo: footer.topAnchor),
            hairline.leadingAnchor.constraint(equalTo: footer.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: footer.trailingAnchor),

            row.topAnchor.constraint(equalTo: footer.topAnchor, constant: 1),
            row.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -9),
            row.bottomAnchor.constraint(equalTo: footer.bottomAnchor, constant: -1),
        ])
    }

    // MARK: - Public state

    func configure(mode: Mode, font: FontDocument, masterID: String,
                   currentGlyphIndex: Int, filter: GlyphFilter) {
        self.font = font
        self.masterID = masterID
        self.currentGlyphIndex = currentGlyphIndex
        self.filter = filter
        selectedCategory = filter.category
        selectedScript = filter.script
        self.mode = mode
        fontContent.isHidden = mode != .font
        editContent.isHidden = mode != .edit
        if mode == .edit {
            reloadEditTables()
        } else {
            updateFilterRows()
            updateFilterPanel()
        }
        if searchField.stringValue != filter.query {
            searchField.stringValue = filter.query
        }
    }

    func updateSelection(currentGlyphIndex: Int, masterID: String) {
        self.currentGlyphIndex = currentGlyphIndex
        self.masterID = masterID
        if mode == .font {
            updateFilterPanel()
        } else {
            selectCurrentRows()
        }
    }

    func refreshFont(_ font: FontDocument, masterID: String, currentGlyphIndex: Int) {
        self.font = font
        self.masterID = masterID
        self.currentGlyphIndex = currentGlyphIndex
        if mode == .edit { reloadEditTables() }
        updateFilterPanel()
    }

    func focusSearch() {
        window?.makeFirstResponder(searchField)
    }

    func resetFilter() {
        selectedCategory = nil
        selectedScript = nil
        filter = GlyphFilter()
        searchField.stringValue = ""
        updateFilterRows()
        updateFilterPanel()
        if mode == .edit { reloadEditTables() }
    }

    // MARK: - Data

    private func reloadEditTables() {
        filteredGlyphIndices = font.glyphs.indices.filter { filter.matches(font.glyphs[$0]) }
        masterIDs = font.masters.map(\.id)
        glyphTable.reloadData()
        layerTable.reloadData()
        selectCurrentRows()
        glyphScroll.isHidden = editTab != .glyphs
        layerScroll.isHidden = editTab != .layers
    }

    private func selectCurrentRows() {
        isSyncing = true
        if editTab == .glyphs, let row = filteredGlyphIndices.firstIndex(of: currentGlyphIndex) {
            glyphTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            glyphTable.scrollRowToVisible(row)
        }
        if editTab == .layers, let row = masterIDs.firstIndex(of: masterID) {
            layerTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            layerTable.scrollRowToVisible(row)
        }
        isSyncing = false
    }

    private func updateFilterRows() {
        allRow.selectedRow = selectedCategory == nil && selectedScript == nil && filter.query.isEmpty
        for (index, row) in categoryRows.enumerated() {
            row.selectedRow = GlyphCategory.allCases[index] == selectedCategory
        }
        for (index, row) in scriptRows.enumerated() {
            row.selectedRow = scripts[index] == selectedScript
        }
    }

    private let scripts: [GlyphScript] = [.arabic, .cjk, .cyrillic, .devanagari, .greek, .hebrew, .latin]

    private func updateFilterPanel() {
        guard font.glyphs.indices.contains(currentGlyphIndex) else {
            selectedGlyphName.stringValue = "—"
            selectedGlyphWidth.stringValue = ""
            exportCheck.state = .off
            exportCheck.isEnabled = false
            emptySelectionLabel.isHidden = false
            unicodeRow.isHidden = true
            return
        }
        let glyph = font.glyphs[currentGlyphIndex]
        let layer = glyph.layer(for: masterID)
        emptySelectionLabel.isHidden = true
        unicodeRow.isHidden = false
        selectedGlyphName.stringValue = glyph.name
        selectedGlyphName.textColor = .labelColor
        selectedGlyphWidth.stringValue = layer.map { String(format: "%.0f", $0.width) } ?? ""
        exportCheck.isEnabled = true
        exportCheck.state = glyph.export ? .on : .off
        unicodeTag.text = glyph.displayUnicode
        if let unicode = glyph.unicode {
            unicodeTag.text = String(format: "%04X", unicode)
        } else {
            unicodeTag.text = "—"
        }
    }

    // MARK: - Actions

    @objc private func allTapped(_ sender: Any?) {
        selectedCategory = nil
        selectedScript = nil
        filter.category = nil
        filter.script = nil
        updateFilterRows()
        onFilterChange?(filter)
    }

    @objc private func categoryTapped(_ sender: SidebarRowButton) {
        let categories = GlyphCategory.allCases
        guard categories.indices.contains(sender.tag) else { return }
        let category = categories[sender.tag]
        if selectedCategory == category {
            selectedCategory = nil
        } else {
            selectedCategory = category
        }
        filter.category = selectedCategory
        updateFilterRows()
        onFilterChange?(filter)
    }

    @objc private func scriptTapped(_ sender: SidebarRowButton) {
        let list = scripts
        let index = sender.tag - 100
        guard list.indices.contains(index) else { return }
        let script = list[index]
        if selectedScript == script {
            selectedScript = nil
        } else {
            selectedScript = script
        }
        filter.script = selectedScript
        updateFilterRows()
        onFilterChange?(filter)
    }

    @objc private func editTabChanged(_ sender: NSSegmentedControl) {
        editTab = sender.selectedSegment == 0 ? .glyphs : .layers
        glyphScroll.isHidden = editTab != .glyphs
        layerScroll.isHidden = editTab != .layers
        selectCurrentRows()
    }

    @objc private func exportToggled(_ sender: NSButton) {
        guard font.glyphs.indices.contains(currentGlyphIndex) else { return }
        onToggleExport?(currentGlyphIndex)
    }

    @objc private func addGlyphTapped(_ sender: Any?) { onAddGlyph?() }
    @objc private func deleteGlyphTapped(_ sender: Any?) { onDeleteGlyph?() }

    @objc private func glyphTableDoubleClicked(_ sender: Any?) {
        let row = glyphTable.clickedRow
        guard filteredGlyphIndices.indices.contains(row) else { return }
        onOpenGlyph?(filteredGlyphIndices[row])
    }

    // MARK: - Search

    func controlTextDidChange(_ notification: Notification) {
        guard notification.object as? NSSearchField === searchField else { return }
        filter.query = searchField.stringValue
        if mode == .edit { reloadEditTables() }
        updateFilterRows()
        onFilterChange?(filter)
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int {
        tableView === glyphTable ? filteredGlyphIndices.count : masterIDs.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier(tableView === glyphTable ? "GlyphSidebarCell" : "LayerSidebarCell")
        var cell = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView
        if cell == nil {
            let c = NSTableCellView()
            c.identifier = identifier
            let name = UI.label("", size: 11.5)
            name.translatesAutoresizingMaskIntoConstraints = false
            c.addSubview(name)
            c.textField = name
            let detail = UI.label("", size: 9.5, color: .tertiaryLabelColor)
            detail.alignment = .right
            detail.translatesAutoresizingMaskIntoConstraints = false
            c.addSubview(detail)
            NSLayoutConstraint.activate([
                name.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 8),
                name.centerYAnchor.constraint(equalTo: c.centerYAnchor),
                name.trailingAnchor.constraint(lessThanOrEqualTo: detail.leadingAnchor, constant: -5),
                detail.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -8),
                detail.centerYAnchor.constraint(equalTo: c.centerYAnchor),
                detail.widthAnchor.constraint(greaterThanOrEqualToConstant: 30),
            ])
            c.subviews.last?.identifier = NSUserInterfaceItemIdentifier("detail")
            cell = c
        }
        guard let cell else { return nil }
        if tableView === glyphTable {
            guard filteredGlyphIndices.indices.contains(row) else { return cell }
            let glyph = font.glyphs[filteredGlyphIndices[row]]
            cell.textField?.stringValue = glyph.name
            cell.textField?.font = .systemFont(ofSize: 11.5,
                                               weight: glyph.export ? .regular : .light)
            for sub in cell.subviews where sub.identifier?.rawValue == "detail" {
                (sub as? NSTextField)?.stringValue = glyph.unicode == nil ? "" : glyph.displayUnicode
            }
        } else {
            guard masterIDs.indices.contains(row) else { return cell }
            let id = masterIDs[row]
            cell.textField?.stringValue = font.masters.first { $0.id == id }?.name ?? "Master"
            cell.textField?.font = .systemFont(ofSize: 11.5)
            for sub in cell.subviews where sub.identifier?.rawValue == "detail" {
                (sub as? NSTextField)?.stringValue = id == masterID ? "●" : ""
            }
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isSyncing, let table = notification.object as? NSTableView else { return }
        let row = table.selectedRow
        if table === glyphTable {
            guard filteredGlyphIndices.indices.contains(row) else { return }
            onSelectGlyph?(filteredGlyphIndices[row])
        } else if table === layerTable {
            guard masterIDs.indices.contains(row) else { return }
            onSelectMaster?(masterIDs[row])
        }
    }
}
