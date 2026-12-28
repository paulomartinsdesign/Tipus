import AppKit
import TipusCore

/// Font Info → Parameters: the font's custom parameters as a table (on,
/// name, value). Values are typed as text: arrays and dictionaries in OpenStep
/// notation, e.g. `(1252, 1250)`.
final class CustomParametersView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private(set) var parameters: [CustomParameter]
    private let table = NSTableView()

    init(parameters: [CustomParameter]) {
        self.parameters = parameters
        super.init(frame: .zero)
        for (id, title, width) in [("on", "Ativo", 44.0), ("name", "Nome", 190.0), ("value", "Valor", 330.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            if id == "on" {
                let cell = NSButtonCell()
                cell.setButtonType(.switch)
                cell.title = ""
                column.dataCell = cell
            } else if id == "name" {
                // Known parameter names to pick from; any other name can be typed.
                let cell = NSComboBoxCell()
                cell.isEditable = true
                cell.completes = true
                cell.addItems(withObjectValues: CustomParameter.knownNames)
                cell.numberOfVisibleItems = 14
                cell.isBordered = false
                cell.lineBreakMode = .byTruncatingTail
                column.dataCell = cell
            } else {
                let cell = NSTextFieldCell()
                cell.isEditable = true
                cell.lineBreakMode = .byTruncatingTail
                column.dataCell = cell
            }
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 26
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let add = NSButton(title: "+", target: self, action: #selector(addParameter))
        let remove = NSButton(title: "−", target: self, action: #selector(removeParameter))
        let note = NSTextField(wrappingLabelWithString:
            "Escolha o nome na lista (ou digite outro). Listas e dicionários em notação OpenStep, "
            + "por exemplo (1252, 1250) ou {wght = {400 = 100;};}.")
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        let bar = NSStackView(views: [add, remove, note])
        let stack = NSStackView(views: [scroll, bar])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 240),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func numberOfRows(in tableView: NSTableView) -> Int { parameters.count }

    func tableView(_ tableView: NSTableView, objectValueFor column: NSTableColumn?, row: Int) -> Any? {
        let p = parameters[row]
        switch column?.identifier.rawValue {
        case "on": return p.disabled ? 0 : 1
        case "name": return p.name
        default: return p.value.editingText
        }
    }

    func tableView(_ tableView: NSTableView, setObjectValue object: Any?, for column: NSTableColumn?, row: Int) {
        guard parameters.indices.contains(row) else { return }
        switch column?.identifier.rawValue {
        case "on": parameters[row].disabled = (object as? NSNumber)?.intValue == 0
        case "name": parameters[row].name = (object as? String ?? "").trimmingCharacters(in: .whitespaces)
        default:
            guard let text = object as? String, text != parameters[row].value.editingText else { return }
            parameters[row].value = PlistValue(editingText: text)
        }
        table.reloadData()
    }

    @objc private func addParameter() {
        parameters.append(CustomParameter(name: "Novo parâmetro", value: .string("")))
        table.reloadData()
        table.selectRowIndexes([parameters.count - 1], byExtendingSelection: false)
        table.editColumn(1, row: parameters.count - 1, with: nil, select: true)
    }

    @objc private func removeParameter() {
        guard parameters.indices.contains(table.selectedRow) else { return NSSound.beep() }
        parameters.remove(at: table.selectedRow)
        table.reloadData()
    }
}
