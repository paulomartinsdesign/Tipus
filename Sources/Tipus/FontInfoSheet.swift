import AppKit
import TipusCore

/// A movable document editor. Only the metrics are previewed on the canvas.
/// The draft, including OpenType code and notes, commits in one undo step.
final class FontInfoSheet: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    var onApply: ((FontDocument) -> Void)?
    var onPreview: ((FontDocument?, String?) -> Void)?
    var onClose: (() -> Void)?
    var font: FontDocument
    let axesTable = NSTableView()
    private let section = NSSegmentedControl(labels: ["Fonte", "Mestra", "Estilos", "Recursos", "Outros", "Notas"],
                                             trackingMode: .selectOne, target: nil, action: nil)
    private let pages = NSTabView()
    private let sourcePages = NSTabView()
    private let otherPages = NSTabView()
    private let sourcePicker = NSSegmentedControl(labels: ["Geral", "Eixos", "Parâmetros personalizados"],
                                                  trackingMode: .selectOne, target: nil, action: nil)
    private let otherPicker = NSSegmentedControl(labels: ["Edição", "Paletas"],
                                                 trackingMode: .selectOne, target: nil, action: nil)
    private(set) lazy var masters = DesignList(owner: self, isMaster: true)
    private(set) lazy var styles = DesignList(owner: self, isMaster: false)
    private lazy var paletteEditor = PaletteEditorView(palettes: font.colorPalettes)
    private lazy var generalView = FontInfoGeneralView(font: font)
    private lazy var parametersView = CustomParametersView(parameters: font.customParameters)
    private lazy var resources = FeaturesSheet(font: font, embedded: true)
    private let notes = NSTextView()
    private let initialParameters: [CustomParameter]
    private let initialPalettes: [[PaletteColor]]
    private let initialLocations: [[Double]]
    private let initialNotes: String

    init(font: FontDocument, activeMaster: String? = nil) {
        self.font = font
        initialParameters = font.customParameters
        initialPalettes = font.colorPalettes
        initialLocations = font.masters.map(\.axesValues)
        initialNotes = font.extra["note"]?.text ?? ""
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 868, height: 590),
                            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        panel.title = "Dados da fonte — \(font.familyName)"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.contentMinSize = NSSize(width: 775, height: 555)
        super.init(window: panel)
        panel.delegate = self
        build()
        masters.reload(at: font.masters.firstIndex { $0.id == activeMaster } ?? 0)
        styles.reload(at: 0)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func present(over parent: NSWindow) {
        guard let window else { return }
        let area = parent.screen?.visibleFrame ?? parent.frame
        // Start to the right of the drawing. The title bar can be dragged out
        // of the way while watching alignment zones change behind the panel.
        let right = min(area.maxX - window.frame.width - 12, parent.frame.midX + 48)
        window.setFrameOrigin(NSPoint(x: max(area.minX, right),
            y: max(area.minY, min(area.maxY - window.frame.height, parent.frame.midY - window.frame.height / 2))))
        window.makeKeyAndOrderFront(nil)
        // Enter via the run loop so asynchronous compiler completions can run.
        perform(#selector(beginEditing), with: nil, afterDelay: 0)
    }

    @objc private func beginEditing() {
        guard let window, window.isVisible else { return }
        NSApp.runModal(for: window)
    }

    private func add(_ title: String, _ view: NSView, to group: NSTabView) {
        let item = NSTabViewItem(identifier: title)
        item.label = title
        item.view = view
        group.addTabViewItem(item)
    }

    private func subgroup(_ tabs: NSTabView, _ picker: NSSegmentedControl) -> NSView {
        let host = NSView()
        tabs.tabViewType = .noTabsNoBorder
        picker.segmentStyle = .rounded
        picker.controlSize = .small
        picker.selectedSegment = 0
        picker.target = self
        picker.action = #selector(changeGroup(_:))
        for view in [tabs as NSView, picker] {
            view.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(view)
        }
        NSLayoutConstraint.activate([
            picker.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            picker.topAnchor.constraint(equalTo: host.topAnchor, constant: 2),
            tabs.topAnchor.constraint(equalTo: picker.bottomAnchor, constant: 8),
            tabs.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 10),
            tabs.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -10),
            tabs.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -2)
        ])
        return host
    }

    @objc private func changeGroup(_ picker: NSSegmentedControl) {
        let tabs = picker === sourcePicker ? sourcePages : otherPages
        guard window?.makeFirstResponder(nil) != false else {
            picker.selectedSegment = tabs.indexOfTabViewItem(tabs.selectedTabViewItem!)
            return
        }
        tabs.selectTabViewItem(at: picker.selectedSegment)
    }

    private func build() {
        guard let content = window?.contentView else { return }
        section.target = self
        section.action = #selector(changeSection)
        section.selectedSegment = 0
        section.segmentStyle = .rounded
        for i in 0..<section.segmentCount { section.setWidth(90, forSegment: i) }
        pages.tabViewType = .noTabsNoBorder
        add("Geral", generalView, to: sourcePages)
        add("Eixos", axisView(), to: sourcePages)
        add("Parâmetros personalizados", parametersView, to: sourcePages)
        add("Fonte", subgroup(sourcePages, sourcePicker), to: pages)
        add("Mestra", masters, to: pages)
        add("Estilos", styles, to: pages)
        let featureView = resources.window!.contentView!
        resources.window?.contentView = nil
        add("Recursos", featureView, to: pages)
        add("Edição", generalView.options, to: otherPages)
        add("Paletas", paletteEditor, to: otherPages)
        add("Outros", subgroup(otherPages, otherPicker), to: pages)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        notes.isRichText = false
        notes.allowsUndo = true
        notes.isVerticallyResizable = true
        notes.isHorizontallyResizable = false
        notes.autoresizingMask = [.width]
        notes.textContainer?.widthTracksTextView = true
        notes.textContainerInset = NSSize(width: 14, height: 12)
        notes.font = .systemFont(ofSize: 14)
        notes.string = initialNotes
        notes.identifier = NSUserInterfaceItemIdentifier("font.notes")
        scroll.documentView = notes
        add("Notas", scroll, to: pages)
        let cancel = NSButton(title: "Cancelar", target: self, action: #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"
        let ok = NSButton(title: "OK", target: self, action: #selector(apply))
        ok.keyEquivalent = "\r"
        let buttons = NSStackView(views: [cancel, ok])
        for view in [section as NSView, pages, buttons] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            section.topAnchor.constraint(equalTo: content.topAnchor, constant: 8),
            section.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            pages.topAnchor.constraint(equalTo: section.bottomAnchor, constant: 12),
            pages.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            pages.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            buttons.topAnchor.constraint(equalTo: pages.bottomAnchor, constant: 8),
            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10),
        ])
    }

    @objc private func changeSection() {
        guard window?.makeFirstResponder(nil) != false else {
            section.selectedSegment = pages.indexOfTabViewItem(pages.selectedTabViewItem!)
            return
        }
        let page = section.selectedSegment
        pages.selectTabViewItem(at: page)
        if page == 1 { masters.refresh() } else { preview() }
        if page == 2 { styles.refresh() }
        if page == 5 { window?.makeFirstResponder(notes) }
    }

    func showTranslations(_ property: Int) { generalView.showTranslations(property) }

    /// Stable snapshot IDs, including the previous entry points.
    func selectTab(_ index: Int) {
        section.selectedSegment = [2: 1, 3: 2, 4: 4, 6: 3, 7: 4, 8: 5][index] ?? 0
        changeSection()
        if section.selectedSegment == 0 {
            sourcePicker.selectedSegment = index == 1 ? 1 : index == 5 ? 2 : 0
            changeGroup(sourcePicker)
        }
        if section.selectedSegment == 4 {
            otherPicker.selectedSegment = index == 4 ? 1 : 0
            changeGroup(otherPicker)
        }
    }

    private func axisView() -> NSView {
        for (id, title, width) in [("name", "Nome", 300.0), ("tag", "Tag", 140.0), ("hidden", "Oculto", 80.0)] {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            c.title = title
            c.width = width
            if id == "hidden" {
                let cell = NSButtonCell()
                cell.setButtonType(.switch)
                cell.title = ""
                c.dataCell = cell
            } else {
                let cell = NSTextFieldCell()
                cell.isEditable = true
                c.dataCell = cell
            }
            axesTable.addTableColumn(c)
        }
        axesTable.usesAlternatingRowBackgroundColors = true
        axesTable.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        axesTable.dataSource = self
        axesTable.delegate = self
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.documentView = axesTable
        let label = NSTextField(labelWithString: "Cada mestra e estilo tem uma coordenada por eixo.")
        label.textColor = .secondaryLabelColor
        label.font = .systemFont(ofSize: 11)
        let bar = NSStackView(views: [NSButton(title: "+", target: self, action: #selector(addAxis)),
                                      NSButton(title: "−", target: self, action: #selector(removeAxis)), label])
        let host = NSView()
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        bar.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(scroll)
        host.addSubview(bar)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: host.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -8),
            bar.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            bar.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
        return host
    }

    func numberOfRows(in tableView: NSTableView) -> Int { font.axes.count }

    func tableView(_ tableView: NSTableView, objectValueFor column: NSTableColumn?, row: Int) -> Any? {
        let axis = font.axes[row]
        switch column?.identifier.rawValue {
        case "name": return axis.name
        case "tag": return axis.tag
        default: return axis.hidden ? 1 : 0
        }
    }

    func tableView(_ tableView: NSTableView, setObjectValue object: Any?, for column: NSTableColumn?, row: Int) {
        guard font.axes.indices.contains(row) else { return }
        switch column?.identifier.rawValue {
        case "name": font.axes[row].name = object as? String ?? ""
        case "tag": font.axes[row].tag = String((object as? String ?? "").prefix(4))
        default: font.axes[row].hidden = (object as? NSNumber)?.boolValue ?? false
        }
    }

    private func number(_ v: Double) -> String { GlyphsFile.number(v) }

    @objc func editMasterParameters() {
        let row = masters.selectedRow
        guard font.masters.indices.contains(row) else { return NSSound.beep() }
        editParameters(font.masters[row].customParameters, title: "Parâmetros da mestra \(font.masters[row].name)") {
            self.font.masters[row].customParameters = $0
        }
    }

    @objc func editStyleTranslations() {
        let row = styles.selectedRow
        guard font.instances.indices.contains(row), let window else { return NSSound.beep() }
        let instance = font.instances[row]
        TranslationsEditor.run(title: instance.name, rows: instance.styleTranslations, in: window) { [weak self] rows in
            self?.font.instances[row].styleTranslations = rows
        }
    }

    /// Stem values of the selected master; names can be changed (an empty
    /// name removes the stem from every master), and a name typed in the last
    /// row adds a stem.
    @objc func editMasterStems() {
        let row = masters.selectedRow
        guard font.masters.indices.contains(row), let window else { return NSSound.beep() }
        let stems = font.stems
        let fields = font.stemValues(ofMaster: row).map { NSTextField(string: number($0)) }
        let names = stems.map { NSTextField(string: $0.name) }
        let newName = NSTextField(string: "")
        newName.placeholderString = "nova haste (nome)"
        let newHorizontal = NSButton(checkboxWithTitle: "Horizontal", target: nil, action: nil)
        var rows: [[NSView]] = [[NSTextField(labelWithString: "Haste"), NSTextField(labelWithString: "Valor"), NSGridCell.emptyContentView]]
        for (i, stem) in stems.enumerated() {
            fields[i].widthAnchor.constraint(equalToConstant: 70).isActive = true
            names[i].widthAnchor.constraint(equalToConstant: 160).isActive = true
            names[i].toolTip = "Apague o nome para remover a haste de todas as mestras"
            rows.append([names[i], fields[i], NSTextField(labelWithString: stem.horizontal ? "horizontal" : "vertical")])
        }
        rows.append([newName, newHorizontal, NSGridCell.emptyContentView])
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 6
        grid.frame = NSRect(origin: .zero, size: grid.fittingSize)
        let alert = NSAlert()
        alert.messageText = "Hastes — \(font.masters[row].name)"
        alert.informativeText = "Espessura de cada haste nesta mestra (usada no hinting PostScript). "
            + "Nomes valem para todas as mestras; nome vazio remove a haste."
        alert.accessoryView = grid
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancelar")
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            let values = fields.map { Double($0.stringValue.replacingOccurrences(of: ",", with: ".")) ?? 0 }
            self.font.setStemValues(values, master: row)
            // Renames first, then removals from the end so indices hold.
            for (i, field) in names.enumerated() {
                let name = field.stringValue.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty, name != stems[i].name { self.font.renameStem(at: i, to: name) }
            }
            for i in names.indices.reversed() where names[i].stringValue.trimmingCharacters(in: .whitespaces).isEmpty {
                self.font.removeStem(at: i)
            }
            let name = newName.stringValue.trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { self.font.addStem(name: name, horizontal: newHorizontal.state == .on) }
            self.masters.refresh()
        }
    }

    @objc func editInstanceParameters() {
        let row = styles.selectedRow
        guard font.instances.indices.contains(row) else { return NSSound.beep() }
        editParameters(font.instances[row].customParameters, title: "Parâmetros da instância \(font.instances[row].name)") {
            self.font.instances[row].customParameters = $0
        }
    }

    /// The parameter table of one master or instance, in an alert over the sheet.
    private func editParameters(_ parameters: [CustomParameter], title: String,
                                apply: @escaping ([CustomParameter]) -> Void) {
        guard let window else { return }
        let view = CustomParametersView(parameters: parameters)
        view.frame = NSRect(x: 0, y: 0, width: 600, height: 300)
        let alert = NSAlert()
        alert.messageText = title
        alert.accessoryView = view
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancelar")
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            view.window?.makeFirstResponder(nil)
            apply(view.parameters)
        }
    }

    @objc private func addAxis() {
        let tags = Set(font.axes.map(\.tag))
        let (name, tag, value) = !tags.contains("wght") ? ("Weight", "wght", 400.0)
            : !tags.contains("wdth") ? ("Width", "wdth", 100.0) : ("Custom", "XXX\(font.axes.count)", 0.0)
        font.addAxis(Axis(name: name, tag: tag), value: value)
        axesTable.reloadData()
    }

    @objc private func removeAxis() {
        guard axesTable.selectedRow >= 0 else { NSSound.beep(); return }
        font.removeAxis(at: axesTable.selectedRow)
        axesTable.reloadData()
    }


    func preview() {
        guard let onPreview else { return }
        let row = masters.selectedRow
        let id = section.selectedSegment == 1 && font.masters.indices.contains(row) ? font.masters[row].id : nil
        onPreview(font, id)
    }

    func message(_ title: String, _ problem: String) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = problem
        alert.beginSheetModal(for: window)
    }

    @objc func cancel() { window?.close() }
    @objc func apply() { if commit() { window?.close() } }

    func windowShouldClose(_ sender: NSWindow) -> Bool { commit() }

    func windowWillClose(_ notification: Notification) {
        if NSApp.modalWindow === window { NSApp.stopModal() }
        onPreview?(nil, nil)
        onClose?()
    }

    private func commit() -> Bool {
        guard window?.makeFirstResponder(nil) != false else { return false }
        if font.masters.count > 1, font.masters.map(\.axesValues) != initialLocations,
           (try? VariationModel(locations: font.masters.map { font.normalize($0.axesValues) })) == nil {
            message("Posições das mestras", "Escolha coordenadas distintas para cada mestra e mantenha uma delas na origem.")
            return false
        }
        if let problem = generalView.problem {
            message("Dados da fonte", problem)
            return false
        }
        generalView.apply(to: &font)
        if parametersView.parameters != initialParameters { font.customParameters = parametersView.parameters }
        if paletteEditor.palettes != initialPalettes { font.setColorPalettes(paletteEditor.palettes) }
        if notes.string != initialNotes { font.extra["note"] = notes.string.isEmpty ? nil : .string(notes.string) }
        font.featurePrefixes = resources.font.featurePrefixes
        font.classes = resources.font.classes
        font.features = resources.font.features
        onApply?(font)
        return true
    }
}
