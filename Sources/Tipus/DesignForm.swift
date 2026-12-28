import AppKit
import TipusCore

/// A flipped scroll document. Numeric inputs align vertically, including
/// positions, signed overshoots, axis coordinates and named values.
final class DesignForm: NSView, NSTextFieldDelegate {
    override var isFlipped: Bool { true }
    private var y: CGFloat = 2
    private let left: CGFloat = 198
    private var changes: [ObjectIdentifier: (String) -> Bool] = [:]
    private var clicks: [ObjectIdentifier: (NSButton) -> Void] = [:]

    init(width: CGFloat) { super.init(frame: NSRect(x: 0, y: 0, width: width, height: 480)) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func finish() { setFrameSize(NSSize(width: bounds.width, height: y + 18)) }

    private func label(_ title: String, x: CGFloat, width: CGFloat, align: NSTextAlignment = .left,
                       size: CGFloat = 12, weight: NSFont.Weight = .regular, dim: Bool = false) {
        let text = NSTextField(labelWithString: title)
        text.alignment = align
        text.font = .systemFont(ofSize: size, weight: weight)
        text.textColor = dim ? .secondaryLabelColor : .labelColor
        text.lineBreakMode = .byTruncatingTail
        text.frame = NSRect(x: x, y: y + 3, width: width, height: 19)
        text.toolTip = title
        addSubview(text)
    }

    func heading(_ title: String, plus: (() -> Void)? = nil) {
        y += 12
        label(title, x: 20, width: 310, weight: .semibold)
        if let plus { symbol("plus", help: "Adicionar em \(title)", run: plus) }
        y += 26
    }

    func hint(_ text: String) {
        label(text, x: 20, width: bounds.width - 34, size: 11, dim: true)
        subviews.last?.autoresizingMask = [.width]
        y += 22
    }

    func columns() {
        label("Posição", x: left, width: 74, align: .center, size: 11, weight: .medium, dim: true)
        label("Overshoot", x: left + 84, width: 76, align: .center, size: 11, weight: .medium, dim: true)
        y += 22
    }

    private func symbol(_ name: String, help: String, run: @escaping () -> Void) {
        let button = NSButton(image: NSImage(systemSymbolName: name, accessibilityDescription: help)!,
                              target: self, action: #selector(clicked(_:)))
        button.isBordered = false
        button.toolTip = help
        button.frame = NSRect(x: bounds.width - 46, y: y, width: 24, height: 22)
        button.autoresizingMask = [.minXMargin]
        clicks[ObjectIdentifier(button)] = { _ in run() }
        addSubview(button)
    }

    @objc private func clicked(_ sender: NSButton) {
        guard window?.makeFirstResponder(nil) != false else { return }
        clicks[ObjectIdentifier(sender)]?(sender)
    }

    func toggle(_ title: String, on: Bool, action: @escaping (Bool) -> Void) {
        let button = NSButton(checkboxWithTitle: title, target: self, action: #selector(clicked(_:)))
        button.state = on ? .on : .off
        button.frame = NSRect(x: left, y: y, width: 280, height: 22)
        clicks[ObjectIdentifier(button)] = { action($0.state == .on) }
        addSubview(button)
        y += 26
    }

    func action(_ title: String, target: AnyObject, selector: Selector) {
        let button = NSButton(title: title, target: target, action: selector)
        button.sizeToFit()
        button.setFrameOrigin(NSPoint(x: left - 4, y: y))
        addSubview(button)
        y += 31
    }

    private func field(_ id: String, text: String, x: CGFloat, width: CGFloat, label: String,
                       change: @escaping (String) -> Bool) -> NSTextField {
        let field = NSTextField(string: text)
        field.identifier = NSUserInterfaceItemIdentifier(id)
        field.setAccessibilityLabel(label)
        field.toolTip = label
        field.font = .systemFont(ofSize: 12)
        field.frame = NSRect(x: x, y: y, width: width, height: 22)
        field.delegate = self
        field.lineBreakMode = .byTruncatingTail
        changes[ObjectIdentifier(field)] = change
        addSubview(field)
        return field
    }

    func text(_ title: String, id: String, value: String, optional: Bool = false,
              placeholder: String = "", validate: @escaping (String) -> Bool = { _ in true },
              change: @escaping (String) -> Void) {
        label(title, x: 14, width: left - 24, align: .right)
        let edit = field(id, text: value, x: left, width: bounds.width - left - 42, label: title) { input in
            let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard value.isEmpty ? optional : validate(value) else { return false }
            change(value)
            return true
        }
        edit.placeholderString = placeholder
        edit.autoresizingMask = [.width]
        y += 27
    }

    private func numeric(_ id: String, label: String, value: Double, x: CGFloat, limit: Double = 1_000_000,
                         change: @escaping (Double) -> Void) {
        let edit = field(id, text: GlyphsFile.number(value), x: x, width: 76, label: label) { input in
            let normalized = input.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            guard let n = Double(normalized), n.isFinite, abs(n) <= limit else { return false }
            change(n)
            return true
        }
        edit.alignment = .right
        edit.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    }

    func number(_ title: String, id: String, value: Double, limit: Double = 1_000_000,
                remove: (() -> Void)? = nil, change: @escaping (Double) -> Void) {
        label(title, x: 14, width: left - 24, align: .right)
        numeric(id, label: title, value: value, x: left, limit: limit, change: change)
        if let remove { symbol("minus", help: "Remover \(title) de todas as mestras", run: remove) }
        y += 27
    }

    func metric(_ title: String, row: DesignMetric, change: @escaping (Double?, Double?) -> Void,
                remove: @escaping () -> Void) {
        label(title, x: 12, width: left - 22, align: .right)
        numeric("position.\(row.slot)", label: "Posição · \(title)", value: row.position, x: left) { change($0, nil) }
        numeric("over.\(row.slot)", label: "Overshoot · \(title)", value: row.overshoot, x: left + 84) { change(nil, $0) }
        if row.custom { symbol("minus", help: "Remover \(title) de todas as mestras", run: remove) }
        y += 27
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, let update = changes[ObjectIdentifier(field)] else { return }
        field.textColor = update(field.stringValue) ? .labelColor : .systemRed
    }

    func control(_ control: NSControl, textShouldEndEditing fieldEditor: NSText) -> Bool {
        guard let update = changes[ObjectIdentifier(control)] else { return true }
        return update(fieldEditor.string)
    }
}
