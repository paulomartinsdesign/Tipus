import AppKit
import TipusCore

/// Edit → Select Sample Text (⌥⌘F): a list of sample strings (kept in the
/// preferences, editable here); the chosen one is inserted into the active
/// Edit View tab. The default list is Tipus's own.
final class SampleStringsSheet: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    static let defaultsKey = "SampleStrings"
    static let defaults = [
        "Hamburgefonstiv",
        "HHOHOOHO nnonoono",
        "The quick brown fox jumps over the lazy dog",
        "Um pequeno jabuti xereta viu dez cegonhas felizes",
        "0123456789 ½ ¼ ¾",
    ]
    static var saved: [String] {
        get { UserDefaults.standard.stringArray(forKey: defaultsKey) ?? defaults }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }

    var onInsert: ((String) -> Void)?
    private var strings = SampleStringsSheet.saved
    private let table = NSTableView()

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 320),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.title = "Textos de exemplo"
        super.init(window: window)
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func build() {
        guard let content = window?.contentView else { return }
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("text"))
        column.title = "Texto"
        column.width = 420
        let cell = NSTextFieldCell()
        cell.isEditable = true
        column.dataCell = cell
        table.addTableColumn(column)
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(insert)
        if !strings.isEmpty { table.selectRowIndexes([0], byExtendingSelection: false) }
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let add = NSButton(title: "+", target: self, action: #selector(addString))
        let remove = NSButton(title: "−", target: self, action: #selector(removeString))
        let cancel = NSButton(title: "Cancelar", target: self, action: #selector(close(_:)))
        cancel.keyEquivalent = "\u{1b}"
        let insertButton = NSButton(title: "Inserir", target: self, action: #selector(insert))
        insertButton.keyEquivalent = "\r"
        let buttons = NSStackView(views: [add, remove, NSView(), cancel, insertButton])
        let stack = NSStackView(views: [scroll, buttons])
        stack.orientation = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 200),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    func numberOfRows(in tableView: NSTableView) -> Int { strings.count }

    func tableView(_ tableView: NSTableView, objectValueFor column: NSTableColumn?, row: Int) -> Any? { strings[row] }

    func tableView(_ tableView: NSTableView, setObjectValue object: Any?, for column: NSTableColumn?, row: Int) {
        guard strings.indices.contains(row), let text = object as? String, !text.isEmpty else { return }
        strings[row] = text
        Self.saved = strings
    }

    @objc private func addString() {
        strings.append("Novo texto")
        Self.saved = strings
        table.reloadData()
        table.selectRowIndexes([strings.count - 1], byExtendingSelection: false)
        table.editColumn(0, row: strings.count - 1, with: nil, select: true)
    }

    @objc private func removeString() {
        guard strings.indices.contains(table.selectedRow) else { return NSSound.beep() }
        strings.remove(at: table.selectedRow)
        Self.saved = strings
        table.reloadData()
    }

    @objc func insert() {
        window?.makeFirstResponder(nil)
        guard strings.indices.contains(table.selectedRow) else { return NSSound.beep() }
        let text = strings[table.selectedRow]
        close(nil)
        onInsert?(text)
    }

    @objc private func close(_ sender: Any?) {
        guard let window else { return }
        window.sheetParent?.endSheet(window)
    }
}
