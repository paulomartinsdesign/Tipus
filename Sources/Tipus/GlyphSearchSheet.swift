import AppKit
import TipusCore

/// Find glyphs to insert into the Edit View text (⌘F): results update while
/// typing, Return (or double click) inserts the selected ones — the first
/// result when none is selected.
final class GlyphSearchSheet: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    var onInsert: (([String]) -> Void)?

    private let font: FontDocument
    private var results: [Int] = []
    private let searchField = NSSearchField()
    private let scopeControl = NSSegmentedControl(labels: ["Todos", "Nome", "Unicode"], trackingMode: .selectOne,
                                                  target: nil, action: nil)
    private let table = NSTableView()

    init(font: FontDocument) {
        self.font = font
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 360),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.title = "Buscar glifos"
        super.init(window: window)
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var scope: GlyphSearchScope {
        [GlyphSearchScope.all, .name, .unicode][max(0, scopeControl.selectedSegment)]
    }

    private func build() {
        guard let content = window?.contentView else { return }
        searchField.placeholderString = "Nome, Unicode ou caractere (ex.: \"ha cy\")"
        searchField.delegate = self
        searchField.sendsSearchStringImmediately = true
        searchField.target = self
        searchField.action = #selector(searchChanged)
        scopeControl.selectedSegment = 0
        scopeControl.target = self
        scopeControl.action = #selector(searchChanged)

        for (id, title, width) in [("name", "Glifo", 200.0), ("unicode", "Unicode", 90.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = true
        table.usesAlternatingRowBackgroundColors = true
        table.target = self
        table.doubleAction = #selector(insert)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        let cancel = NSButton(title: "Cancelar", target: self, action: #selector(close(_:)))
        cancel.keyEquivalent = "\u{1b}"
        let insertButton = NSButton(title: "Inserir", target: self, action: #selector(insert))
        insertButton.keyEquivalent = "\r"
        let buttons = NSStackView(views: [NSView(), cancel, insertButton])

        let stack = NSStackView(views: [searchField, scopeControl, scroll, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        for view in [searchField, scroll, buttons] {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 200),
        ])
        window?.initialFirstResponder = searchField
    }

    /// Snapshot hook: searches for `text` as if typed.
    func search(_ text: String) {
        searchField.stringValue = text
        searchChanged()
    }

    @objc private func searchChanged() {
        results = font.searchGlyphs(searchField.stringValue, scope: scope)
        table.reloadData()
        if !results.isEmpty { table.selectRowIndexes([0], byExtendingSelection: false) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableView(_ tableView: NSTableView, objectValueFor column: NSTableColumn?, row: Int) -> Any? {
        let glyph = font.glyphs[results[row]]
        if column?.identifier.rawValue == "unicode" {
            return glyph.unicodes.map { String(format: "%04X", $0) }.joined(separator: " ")
        }
        return glyph.name
    }

    /// ↑/↓ in the search field move through the results.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        let row = table.selectedRow
        switch selector {
        case #selector(NSResponder.moveDown(_:)) where row + 1 < results.count:
            table.selectRowIndexes([row + 1], byExtendingSelection: false)
        case #selector(NSResponder.moveUp(_:)) where row > 0:
            table.selectRowIndexes([row - 1], byExtendingSelection: false)
        case #selector(NSResponder.insertNewline(_:)):
            insert()
        default:
            return false
        }
        table.scrollRowToVisible(table.selectedRow)
        return true
    }

    @objc func insert() {
        let rows = table.selectedRowIndexes.isEmpty ? IndexSet(results.indices.prefix(1)) : table.selectedRowIndexes
        let names = rows.filter(results.indices.contains).map { font.glyphs[results[$0]].name }
        guard !names.isEmpty else { return NSSound.beep() }
        close(nil)
        onInsert?(names)
    }

    @objc private func close(_ sender: Any?) {
        guard let window else { return }
        window.sheetParent?.endSheet(window)
    }
}
