import AppKit
import TipusCore

/// Sheet for the font's feature code: prefixes, classes and features in a list,
/// the selected one's code in a highlighted editor; regenerate automatic
/// features and compile with feaLib to find errors.
final class FeaturesSheet: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSTextViewDelegate {
    var onApply: ((FontDocument) -> Void)?

    private enum Item: Equatable { case header(String), prefix(Int), glyphClass(Int), feature(Int) }
    private(set) var font: FontDocument
    private let embedded: Bool
    private var items: [Item] = []
    private let list = NSTableView()
    private let nameField = NSTextField(string: "")
    private let automaticCheck = NSButton(checkboxWithTitle: "Automática", target: nil, action: nil)
    private let disabledCheck = NSButton(checkboxWithTitle: "Desativada", target: nil, action: nil)
    private let contentPicker = NSSegmentedControl(labels: ["Código", "Notas"], trackingMode: .selectOne, target: nil, action: nil)
    private let namesButton = NSButton(title: "Nomes por idioma…", target: nil, action: nil)
    private let codeView = NSTextView()
    private let textUndo = UndoManager()
    private let status = NSTextField(labelWithString: "")
    private var selected: Item? { items.indices.contains(list.selectedRow) ? items[list.selectedRow] : nil }

    init(font: FontDocument, embedded: Bool = false) {
        self.embedded = embedded
        self.font = font
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 560),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.title = "Features"
        super.init(window: window)
        build()
        reload(select: font.features.isEmpty ? nil : .feature(0))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: - Layout

    private func build() {
        guard let content = window?.contentView else { return }
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.width = 180
        list.addTableColumn(column)
        list.headerView = nil
        list.dataSource = self
        list.delegate = self
        let listScroll = NSScrollView()
        listScroll.documentView = list
        listScroll.hasVerticalScroller = true
        listScroll.borderType = .bezelBorder

        codeView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        codeView.isRichText = false
        codeView.isAutomaticQuoteSubstitutionEnabled = false
        codeView.isAutomaticDashSubstitutionEnabled = false
        codeView.isAutomaticTextReplacementEnabled = false
        codeView.allowsUndo = true
        codeView.delegate = self
        codeView.isVerticallyResizable = true
        codeView.autoresizingMask = [.width]
        let codeScroll = NSScrollView()
        codeScroll.documentView = codeView
        codeScroll.hasVerticalScroller = true
        codeScroll.borderType = .bezelBorder

        nameField.target = self
        nameField.action = #selector(nameChanged)
        automaticCheck.target = self
        automaticCheck.action = #selector(featureFlagsChanged)
        disabledCheck.target = self
        disabledCheck.action = #selector(featureFlagsChanged)
        let header = NSStackView(views: [nameField, automaticCheck, disabledCheck])
        nameField.widthAnchor.constraint(equalToConstant: 200).isActive = true
        contentPicker.selectedSegment = 0
        contentPicker.target = self
        contentPicker.action = #selector(showSelected)
        namesButton.target = self
        namesButton.action = #selector(editFeatureNames)
        let controls = NSStackView(views: [contentPicker, namesButton])
        let editor = NSStackView(views: [header, controls, codeScroll])
        editor.orientation = .vertical
        editor.alignment = .leading
        codeScroll.widthAnchor.constraint(equalTo: editor.widthAnchor).isActive = true

        let split = NSStackView(views: [listScroll, editor])
        split.spacing = 10
        split.distribution = .fill
        editor.widthAnchor.constraint(equalTo: split.widthAnchor, constant: -200).isActive = true
        listScroll.widthAnchor.constraint(equalToConstant: 190).isActive = true

        let addMenu = NSPopUpButton(frame: .zero, pullsDown: true)
        addMenu.addItems(withTitles: ["Adicionar", "Prefixo", "Classe", "Recurso", "Classe All (automática)"])
        addMenu.target = self
        addMenu.action = #selector(addItem(_:))
        let remove = NSButton(title: "Remover", target: self, action: #selector(removeItem))
        let update = NSButton(title: "Atualizar automáticas", target: self, action: #selector(updateAutomatic))
        let compile = NSButton(title: "Compilar", target: self, action: #selector(compile))
        let cancel = NSButton(title: "Cancelar", target: self, action: #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"
        let ok = NSButton(title: "OK", target: self, action: #selector(apply))
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let buttons = NSStackView(views: [addMenu, remove, update, compile, status, NSView()])
        if !embedded {
            buttons.addArrangedSubview(cancel)
            buttons.addArrangedSubview(ok)
        }

        let stack = NSStackView(views: [split, buttons])
        stack.orientation = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        for view in [split, buttons] { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
            split.heightAnchor.constraint(greaterThanOrEqualToConstant: 350),
        ])
    }

    // MARK: - List

    private func reload(select: Item?) {
        items = [.header("PREFIXOS")] + font.featurePrefixes.indices.map(Item.prefix)
            + [.header("CLASSES")] + font.classes.indices.map(Item.glyphClass)
            + [.header("RECURSOS")] + font.features.indices.map(Item.feature)
        list.reloadData()
        if let select, let row = items.firstIndex(of: select) {
            list.selectRowIndexes([row], byExtendingSelection: false)
        }
        showSelected()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .header = items[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        !self.tableView(tableView, isGroupRow: row)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let label: String
        var dim = false
        switch items[row] {
        case .header(let title): label = title
        case .prefix(let i): label = font.featurePrefixes[i].name; dim = font.featurePrefixes[i].disabled
        case .glyphClass(let i): label = "@" + font.classes[i].name; dim = font.classes[i].disabled
        case .feature(let i):
            label = font.features[i].tag + (font.features[i].automatic ? "  ⚙︎" : "")
            dim = font.features[i].disabled
        }
        let field = NSTextField(labelWithString: label)
        field.textColor = dim ? .tertiaryLabelColor : .labelColor
        return field
    }

    func tableViewSelectionDidChange(_ notification: Notification) { showSelected() }

    @objc private func showSelected() {
        updateNamesButton()
        let editable = selected != nil
        [nameField, automaticCheck, disabledCheck].forEach { $0.isEnabled = editable }
        codeView.isEditable = editable
        switch selected {
        case .prefix(let i):
            show(name: font.featurePrefixes[i].name, code: font.featurePrefixes[i].code,
                 automatic: font.featurePrefixes[i].automatic, disabled: font.featurePrefixes[i].disabled)
        case .glyphClass(let i):
            show(name: font.classes[i].name, code: font.classes[i].code,
                 automatic: font.classes[i].automatic, disabled: font.classes[i].disabled)
        case .feature(let i):
            show(name: font.features[i].tag, code: font.features[i].code,
                 automatic: font.features[i].automatic, disabled: font.features[i].disabled)
        default:
            show(name: "", code: "", automatic: false, disabled: false)
        }
    }

    func undoManager(for view: NSTextView) -> UndoManager? { textUndo }

    private func show(name: String, code: String, automatic: Bool, disabled: Bool) {
        // The view is reused for different items and for notes. Undo applies
        // only to the text currently displayed.
        codeView.breakUndoCoalescing()
        textUndo.removeAllActions()
        nameField.stringValue = name
        automaticCheck.state = automatic ? .on : .off
        disabledCheck.state = disabled ? .on : .off
        if contentPicker.selectedSegment == 1 {
            var notes: String?
            switch selected {
            case .prefix(let i): notes = font.featurePrefixes[i].extra["notes"]?.string
            case .glyphClass(let i): notes = font.classes[i].extra["notes"]?.string
            case .feature(let i): notes = font.features[i].extra["notes"]?.string
            default: break
            }
            codeView.string = notes ?? ""
            codeView.textColor = .labelColor
        } else {
            codeView.string = code
            FeatureSyntax.highlight(codeView)
        }
    }

    // MARK: - Editing

    private func updateNamesButton() {
        if case .feature(let i) = selected, font.features.indices.contains(i) {
            namesButton.isHidden = !font.features[i].canEditFeatureNames
        } else {
            namesButton.isHidden = true
        }
    }

    @objc private func editFeatureNames() {
        guard case .feature(let i) = selected else { return }
        let feature = font.features[i]
        TranslationsEditor.run(title: feature.tag, rows: feature.nameTranslations, in: codeView.window, includesDefault: true) { [weak self] rows in
            self?.font.features[i].nameTranslations = rows
        }
    }

    func textDidChange(_ notification: Notification) {
        if contentPicker.selectedSegment == 1 {
            let notes: PlistValue? = codeView.string.isEmpty ? nil : .string(codeView.string)
            switch selected {
            case .prefix(let i): font.featurePrefixes[i].extra["notes"] = notes
            case .glyphClass(let i): font.classes[i].extra["notes"] = notes
            case .feature(let i): font.features[i].extra["notes"] = notes
            default: break
            }
            return
        }
        FeatureSyntax.highlight(codeView)
        let code = codeView.string
        // Edited automatic code becomes manual, so regenerating will not replace it.
        switch selected {
        case .prefix(let i): font.featurePrefixes[i].code = code; font.featurePrefixes[i].automatic = false
        case .glyphClass(let i): font.classes[i].code = code; font.classes[i].automatic = false
        case .feature(let i): font.features[i].code = code; font.features[i].automatic = false
        default: return
        }
        updateNamesButton()
        automaticCheck.state = .off
        list.reloadData(forRowIndexes: [list.selectedRow], columnIndexes: [0])
    }

    @objc private func nameChanged() {
        let name = nameField.stringValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        switch selected {
        case .prefix(let i): font.featurePrefixes[i].name = name
        case .glyphClass(let i): font.classes[i].name = name.hasPrefix("@") ? String(name.dropFirst()) : name
        case .feature(let i):
            font.features[i].tag = String(name.prefix(4))
            updateNamesButton()
        default: return
        }
        list.reloadData(forRowIndexes: [list.selectedRow], columnIndexes: [0])
    }

    @objc private func featureFlagsChanged() {
        let automatic = automaticCheck.state == .on, disabled = disabledCheck.state == .on
        switch selected {
        case .prefix(let i): font.featurePrefixes[i].automatic = automatic; font.featurePrefixes[i].disabled = disabled
        case .glyphClass(let i): font.classes[i].automatic = automatic; font.classes[i].disabled = disabled
        case .feature(let i): font.features[i].automatic = automatic; font.features[i].disabled = disabled
        default: return
        }
        list.reloadData(forRowIndexes: [list.selectedRow], columnIndexes: [0])
    }

    @objc private func addItem(_ sender: NSPopUpButton) {
        switch sender.indexOfSelectedItem {
        case 1:
            font.featurePrefixes.append(FeaturePrefix(name: "Prefixo \(font.featurePrefixes.count + 1)", code: ""))
            reload(select: .prefix(font.featurePrefixes.count - 1))
        case 2:
            font.classes.append(GlyphClass(name: "classe\(font.classes.count + 1)", code: ""))
            reload(select: .glyphClass(font.classes.count - 1))
        case 3:
            font.features.append(Feature(tag: "xxxx", code: ""))
            reload(select: .feature(font.features.count - 1))
        case 4:
            font.addAllClass()
            reload(select: font.classes.firstIndex { $0.name == "All" }.map { .glyphClass($0) })
        default:
            break
        }
        nameField.window?.makeFirstResponder(nameField)
    }

    @objc private func removeItem() {
        switch selected {
        case .prefix(let i): font.featurePrefixes.remove(at: i)
        case .glyphClass(let i): font.classes.remove(at: i)
        case .feature(let i): font.features.remove(at: i)
        default: NSSound.beep(); return
        }
        reload(select: nil)
    }

    @objc private func updateAutomatic() {
        font.updateAutomaticFeatures()
        reload(select: font.features.isEmpty ? nil : .feature(0))
        setStatus("Features automáticas atualizadas a partir dos nomes dos glifos.", error: false)
    }

    /// Compiles with feaLib in the background; an error selects its line.
    @objc private func compile() {
        setStatus("Compilando…", error: false)
        let font = self.font
        let preferred = ExportSettings.saved().python
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let outcome: Result<FeatureError?, Error>
            if let python = FeatureCompiler.findPython(preferred: preferred) {
                outcome = Result { try FeatureCompiler.check(font: font, python: python) }
            } else {
                outcome = .failure(FeatureError(message: "Python com fontTools não encontrado", section: nil, line: 0, column: 0))
            }
            DispatchQueue.main.async { [weak self] in self?.showCompileResult(outcome) }
        }
    }

    private func showCompileResult(_ outcome: Result<FeatureError?, Error>) {
        switch outcome {
        case .success(nil):
            setStatus("Compilou sem erros.", error: false)
        case .success(let error?):
            setStatus(error.localizedDescription, error: true)
            if let section = error.section {
                let item: Item? = switch section.kind {
                case .prefix: font.featurePrefixes.firstIndex { $0.name == section.name }.map(Item.prefix)
                case .glyphClass: font.classes.firstIndex { $0.name == section.name }.map(Item.glyphClass)
                case .feature: font.features.firstIndex { $0.tag == section.name }.map(Item.feature)
                case .generated: nil
                }
                if let item, let row = items.firstIndex(of: item) {
                    list.selectRowIndexes([row], byExtendingSelection: false)
                    contentPicker.selectedSegment = 0
                    showSelected()
                    selectLine(error.line)
                }
            }
        case .failure(let error):
            setStatus(error.localizedDescription, error: true)
        }
    }

    private func selectLine(_ line: Int) {
        let lines = codeView.string.components(separatedBy: "\n")
        guard line >= 1, line <= lines.count else { return }
        let start = lines.prefix(line - 1).reduce(0) { $0 + ($1 as NSString).length + 1 }
        let range = NSRange(location: start, length: (lines[line - 1] as NSString).length)
        codeView.setSelectedRange(range)
        codeView.scrollRangeToVisible(range)
        codeView.window?.makeFirstResponder(codeView)
    }

    private func setStatus(_ text: String, error: Bool) {
        status.stringValue = text
        status.textColor = error ? .systemRed : .secondaryLabelColor
        status.toolTip = text
    }

    @objc private func cancel() {
        guard let window else { return }
        window.sheetParent?.endSheet(window)
    }

    @objc private func apply() {
        onApply?(font)
        cancel()
    }
}

/// Colors for AFDKO feature syntax: keywords, @classes, comments and numbers.
enum FeatureSyntax {
    static let keywords = ["feature", "lookup", "sub", "substitute", "by", "from", "pos", "position", "enum",
                           "ignore", "script", "language", "languagesystem", "lookupflag", "markClass", "anchor",
                           "table", "include", "useExtension", "exclude_dflt", "include_dflt", "required",
                           "RightToLeft", "IgnoreMarks", "IgnoreBaseGlyphs", "IgnoreLigatures", "UseMarkFilteringSet",
                           "MarkAttachmentType", "base", "mark", "ligature", "ligComponent", "cursive", "NULL", "rsub",
                           "reversesub", "featureNames", "name", "parameters", "sizemenuname", "contourpoint", "device",
                           "subtable"]
    private static let patterns: [(NSRegularExpression, NSColor)] = [
        (try! NSRegularExpression(pattern: "\\b(" + keywords.joined(separator: "|") + ")\\b"), .systemPink),
        (try! NSRegularExpression(pattern: "@[A-Za-z0-9_.\\-]+"), .systemTeal),
        (try! NSRegularExpression(pattern: "(?<![A-Za-z_.])-?\\d+(\\.\\d+)?(?![A-Za-z_])"), .systemOrange),
        (try! NSRegularExpression(pattern: "#.*$", options: .anchorsMatchLines), .secondaryLabelColor),
    ]

    static func highlight(_ textView: NSTextView) {
        guard let storage = textView.textStorage else { return }
        let text = storage.string
        let all = NSRange(location: 0, length: (text as NSString).length)
        storage.beginEditing()
        storage.setAttributes([.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                               .foregroundColor: NSColor.labelColor], range: all)
        for (regex, color) in patterns {
            for match in regex.matches(in: text, range: all) {
                storage.addAttribute(.foregroundColor, value: color, range: match.range)
            }
        }
        storage.endEditing()
    }
}
