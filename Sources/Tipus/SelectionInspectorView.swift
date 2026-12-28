import AppKit
import TipusCore

/// Inspector → Selection: position and size of what is selected in the
/// editor (nodes, anchors, components); typing moves or scales it. With a
/// single anchor selected, its name can be changed here too.
final class SelectionInspectorView: NSView {
    /// The box the selection should take.
    var onChange: ((SelectionBox) -> Void)?
    /// A new name typed for the selected anchor.
    var onRenameAnchor: ((String) -> Void)?
    private let values = NSStackView()
    private let nameRow = NSStackView()

    private var box: SelectionBox?
    private let xField = NSTextField(string: "")
    private let yField = NSTextField(string: "")
    private let wField = NSTextField(string: "")
    private let hField = NSTextField(string: "")
    private let nameField = NSTextField(string: "")
    private var anchorName: String?
    private let note = UI.label("Nada selecionado", size: 11, color: .secondaryLabelColor)

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        for field in [xField, yField, wField, hField] {
            field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            field.controlSize = .small
            field.bezelStyle = .roundedBezel
            field.alignment = .right
            field.target = self
            field.action = #selector(commit)
            field.translatesAutoresizingMaskIntoConstraints = false
            field.widthAnchor.constraint(equalToConstant: 85).isActive = true
            field.heightAnchor.constraint(equalToConstant: 20).isActive = true
        }
        func row(_ a: String, _ fa: NSTextField, _ b: String, _ fb: NSTextField) -> NSStackView {
            let la = UI.label(a, size: 11, color: .secondaryLabelColor), lb = UI.label(b, size: 11, color: .secondaryLabelColor)
            la.widthAnchor.constraint(equalToConstant: 14).isActive = true
            lb.widthAnchor.constraint(equalToConstant: 14).isActive = true
            let r = NSStackView(views: [la, fa, lb, fb])
            r.spacing = 4
            r.alignment = .centerY
            return r
        }
        wField.toolTip = "Largura da seleção (muda a escala na horizontal)"
        hField.toolTip = "Altura da seleção (muda a escala na vertical)"
        nameField.font = .systemFont(ofSize: 11)
        nameField.controlSize = .small
        nameField.bezelStyle = .roundedBezel
        nameField.placeholderString = "âncora"
        nameField.toolTip = "Nome da âncora selecionada (único na camada)"
        nameField.target = self
        nameField.action = #selector(commitName)
        nameField.translatesAutoresizingMaskIntoConstraints = false
        nameField.widthAnchor.constraint(equalToConstant: 176).isActive = true
        nameField.heightAnchor.constraint(equalToConstant: 20).isActive = true
        let nameLabel = UI.label("Nome", size: 11, color: .secondaryLabelColor)
        nameRow.addArrangedSubview(nameLabel)
        nameRow.addArrangedSubview(nameField)
        nameRow.spacing = 4
        nameRow.alignment = .centerY
        xField.setAccessibilityLabel("Posição X da seleção")
        yField.setAccessibilityLabel("Posição Y da seleção")
        wField.setAccessibilityLabel("Largura da seleção")
        hField.setAccessibilityLabel("Altura da seleção")
        values.orientation = .vertical
        values.spacing = 5
        values.alignment = .leading
        values.addArrangedSubview(row("X", xField, "Y", yField))
        values.addArrangedSubview(row("L", wField, "A", hField))
        let stack = NSStackView(views: [values, nameRow, note])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
        ])
        show(nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func number(_ v: Double) -> String {
        let r = (v * 100).rounded() / 100
        return r == r.rounded() ? String(Int(r)) : String(r)
    }

    /// Shows the selection's box (nil: nothing selected) and, for a single
    /// selected anchor, its name.
    func show(_ box: SelectionBox?, anchorName: String? = nil) {
        self.box = box
        self.anchorName = anchorName
        let editing = (window?.firstResponder as? NSText)?.delegate as? NSTextField
        values.isHidden = box == nil
        nameRow.isHidden = anchorName == nil
        nameField.isEnabled = anchorName != nil
        if nameField !== editing { nameField.stringValue = anchorName ?? "" }
        for field in [xField, yField, wField, hField] { field.isEnabled = box != nil }
        note.isHidden = box != nil
        let values: [(NSTextField, Double?)] = [(xField, box?.minX), (yField, box?.minY), (wField, box?.width), (hField, box?.height)]
        for (field, value) in values where field !== editing {
            field.stringValue = value.map(Self.number) ?? ""
        }
        // A single point has no size to change.
        wField.isEnabled = (box?.width ?? 0) > 0
        hField.isEnabled = (box?.height ?? 0) > 0
    }

    @objc private func commitName() {
        let name = nameField.stringValue.trimmingCharacters(in: .whitespaces)
        guard let anchorName, name != anchorName else { return }
        onRenameAnchor?(name)
    }

    @objc private func commit() {
        guard let box else { return }
        func value(_ f: NSTextField, _ fallback: Double) -> Double {
            Double(f.stringValue.replacingOccurrences(of: ",", with: ".")) ?? fallback
        }
        let x = value(xField, box.minX), y = value(yField, box.minY)
        let w = max(0, value(wField, box.width)), h = max(0, value(hField, box.height))
        let target = SelectionBox(minX: x, minY: y, maxX: x + (box.width == 0 ? 0 : w), maxY: y + (box.height == 0 ? 0 : h))
        guard target != box else { return }
        onChange?(target)
    }
}
