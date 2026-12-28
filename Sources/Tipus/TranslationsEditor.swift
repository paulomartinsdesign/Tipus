import AppKit
import TipusCore

/// A small table of translations (OpenType language tag, text) for one
/// localized font property, shown in a dialog from Font Info.
final class TranslationsEditor: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private(set) var rows: [(language: String, value: String)]
    private let languages: [String]
    private let table = NSTableView()

    init(rows: [(language: String, value: String)], includesDefault: Bool = false) {
        languages = (includesDefault ? ["dflt"] : []) + FontDocument.propertyLanguages
        self.rows = rows
        super.init()
    }

    /// Shows the dialog as a sheet on `window` (modal without one) and hands
    /// the edited rows to `done` when confirmed.
    static func run(title: String, rows: [(language: String, value: String)], in window: NSWindow?,
                    includesDefault: Bool = false, done: @escaping ([(language: String, value: String)]) -> Void) {
        let editor = TranslationsEditor(rows: rows, includesDefault: includesDefault)
        let alert = NSAlert()
        alert.messageText = "Traduções: \(title)"
        alert.informativeText = includesDefault ? "Use dflt para o nome padrão do conjunto estilístico." : "Um texto por idioma (tag de idioma OpenType). O texto padrão fica no campo da aba Fonte."
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancelar")
        alert.accessoryView = editor.makeView()
        alert.window.initialFirstResponder = editor.table
        func finish(_ response: NSApplication.ModalResponse) {
            guard response == .alertFirstButtonReturn else { return }
            editor.table.window?.makeFirstResponder(nil) // ends an edit in progress
            done(editor.rows)
        }
        if let window {
            alert.beginSheetModal(for: window) { finish($0) }
        } else {
            finish(alert.runModal())
        }
    }

    private func makeView() -> NSView {
        for (id, title, width) in [("language", "Idioma", 90.0), ("value", "Texto", 300.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            if id == "language" {
                let cell = NSComboBoxCell()
                cell.isEditable = true
                cell.usesDataSource = false
                cell.addItems(withObjectValues: languages)
                cell.completes = true
                cell.controlSize = .small
                column.dataCell = cell
            } else {
                let cell = NSTextFieldCell()
                cell.isEditable = true
                column.dataCell = cell
            }
            table.addTableColumn(column)
        }
        table.rowHeight = 24
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 28, width: 420, height: 180))
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let add = NSButton(title: "+", target: self, action: #selector(addRow))
        let remove = NSButton(title: "−", target: self, action: #selector(removeRow))
        for (i, button) in [add, remove].enumerated() {
            button.bezelStyle = .smallSquare
            button.frame = NSRect(x: Double(i) * 30, y: 0, width: 28, height: 24)
        }
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 208))
        [scroll, add, remove].forEach(view.addSubview)
        return view
    }

    @objc private func addRow() {
        let used = Set(rows.map(\.language))
        rows.append((languages.first { !used.contains($0) && $0 != "ENG" } ?? "", ""))
        table.reloadData()
        table.editColumn(1, row: rows.count - 1, with: nil, select: true)
    }

    @objc private func removeRow() {
        guard rows.indices.contains(table.selectedRow) else { return NSSound.beep() }
        rows.remove(at: table.selectedRow)
        table.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, objectValueFor column: NSTableColumn?, row: Int) -> Any? {
        column?.identifier.rawValue == "language" ? rows[row].language : rows[row].value
    }

    func tableView(_ tableView: NSTableView, setObjectValue object: Any?, for column: NSTableColumn?, row: Int) {
        guard rows.indices.contains(row) else { return }
        let text = "\(object ?? "")"
        if column?.identifier.rawValue == "language" {
            let language = text.trimmingCharacters(in: .whitespaces)
            if languages.first == "dflt" {
                guard let known = languages.first(where: { $0.caseInsensitiveCompare(language) == .orderedSame }),
                      !rows.indices.contains(where: { $0 != row && rows[$0].language == known }) else {
                    NSSound.beep()
                    return
                }
                rows[row].language = known
            } else {
                rows[row].language = language
            }
        } else {
            rows[row].value = text
        }
    }
}
