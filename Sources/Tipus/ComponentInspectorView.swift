import AppKit
import TipusCore

/// Inspector → Component: the selected component's base glyph, position,
/// scale and rotation, and whether it is aligned automatically.
final class ComponentInspectorView: NSView {
    /// A field was changed: the edited component.
    var onChange: ((Component) -> Void)?
    /// "Abrir": the base glyph to open.
    var onOpenBase: ((String) -> Void)?
    private let details = NSStackView()

    private var component: Component?
    private let title = UI.label("Nenhum componente selecionado", size: 11, color: .secondaryLabelColor)
    private let baseField = NSTextField(string: "")
    private let xField = NSTextField(string: "")
    private let yField = NSTextField(string: "")
    private let scaleXField = NSTextField(string: "")
    private let scaleYField = NSTextField(string: "")
    private let angleField = NSTextField(string: "")
    private let alignCheck = NSButton(checkboxWithTitle: "Alinhamento automático", target: nil, action: nil)
    private let openButton = NSButton(title: "Abrir", target: nil, action: nil)
    /// Smart component axes: a slider and a field per axis.
    private let axesStack = NSStackView()
    private var axes: [SmartAxis] = []
    private var axisControls: [(slider: NSSlider, field: NSTextField)] = []
    private var controls: [NSControl] { [baseField, xField, yField, scaleXField, scaleYField, angleField, alignCheck, openButton] }

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        for field in [baseField, xField, yField, scaleXField, scaleYField, angleField] {
            field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            field.controlSize = .small
            field.bezelStyle = .roundedBezel
            field.target = self
            field.action = #selector(commit)
            field.translatesAutoresizingMaskIntoConstraints = false
            field.heightAnchor.constraint(equalToConstant: 20).isActive = true
            if field !== baseField {
                field.alignment = .right
                field.widthAnchor.constraint(equalToConstant: 69).isActive = true
            }
        }
        baseField.toolTip = "Glifo base do componente (troque o nome para usar outro glifo)"
        alignCheck.controlSize = .small
        alignCheck.font = .systemFont(ofSize: 11)
        alignCheck.target = self
        alignCheck.action = #selector(commit)
        openButton.controlSize = .small
        openButton.bezelStyle = .rounded
        openButton.font = .systemFont(ofSize: 11)
        openButton.target = self
        openButton.action = #selector(openBase)
        openButton.toolTip = "Abre o glifo base numa aba"

        func row(_ name: String, _ views: [NSView]) -> NSStackView {
            let label = UI.label(name, size: 11, color: .secondaryLabelColor)
            label.translatesAutoresizingMaskIntoConstraints = false
            label.widthAnchor.constraint(equalToConstant: 48).isActive = true
            let r = NSStackView(views: [label] + views)
            r.spacing = 4
            r.alignment = .centerY
            return r
        }
        let rows: [NSView] = [
            row("Glifo", [baseField, openButton]),
            row("Posição", [xField, yField]),
            row("Escala", [scaleXField, scaleYField, UI.label("%", size: 9, color: .tertiaryLabelColor)]),
            row("Girar", [angleField, UI.label("°", size: 9, color: .tertiaryLabelColor)]),
            alignCheck,
            axesStack,
        ]
        details.orientation = .vertical
        details.spacing = 5
        details.alignment = .leading
        for row in rows { details.addArrangedSubview(row) }
        let stack = NSStackView(views: [title, details])
        axesStack.orientation = .vertical
        axesStack.alignment = .leading
        axesStack.spacing = 5
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            baseField.widthAnchor.constraint(equalToConstant: 112),
        ])
        show(nil, count: 0)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func number(_ v: Double) -> String {
        let r = (v * 100).rounded() / 100
        return r == r.rounded() ? String(Int(r)) : String(r)
    }

    /// Shows a component (nil with `count` selected components: none or several)
    /// and, for a smart component, its glyph's axes.
    func show(_ component: Component?, count: Int, axes: [SmartAxis] = []) {
        self.component = component
        details.isHidden = component == nil
        title.isHidden = component != nil && axes.isEmpty
        axesStack.isHidden = axes.isEmpty
        if axes != self.axes { rebuildAxes(axes) }
        let editing = window?.firstResponder as? NSText
        for (axis, controls) in zip(axes, axisControls) {
            let value = component?.pieceValues[axis.name] ?? axis.bottom
            controls.slider.doubleValue = value
            if editing?.delegate as? NSTextField !== controls.field { controls.field.stringValue = Self.number(value) }
        }
        for control in controls { control.isEnabled = component != nil }
        guard let component else {
            title.stringValue = count > 1 ? "\(count) componentes selecionados" : "Nenhum componente selecionado"
            for field in [baseField, xField, yField, scaleXField, scaleYField, angleField] { field.stringValue = "" }
            alignCheck.state = .off
            return
        }
        title.stringValue = "Componente inteligente"
        let f = component.fields
        for (field, value) in [(xField, f.x), (yField, f.y), (scaleXField, f.scaleX * 100),
                               (scaleYField, f.scaleY * 100), (angleField, f.angle)]
        where editing?.delegate as? NSTextField !== field {
            field.stringValue = Self.number(value)
        }
        if editing?.delegate as? NSTextField !== baseField { baseField.stringValue = component.ref }
        alignCheck.state = component.automaticAlignment ? .on : .off
    }

    @objc private func commit() {
        guard var c = component else { return }
        func value(_ field: NSTextField) -> Double? { Double(field.stringValue.replacingOccurrences(of: ",", with: ".")) }
        var f = c.fields
        let old = f
        f.x = value(xField) ?? f.x
        f.y = value(yField) ?? f.y
        f.scaleX = (value(scaleXField) ?? f.scaleX * 100) / 100
        f.scaleY = (value(scaleYField) ?? f.scaleY * 100) / 100
        f.angle = value(angleField) ?? f.angle
        if f != old { c.fields = f }
        // Typing a position or scale takes the component out of automatic alignment.
        let moved = f.x != old.x || f.y != old.y || f.scaleX != old.scaleX || f.scaleY != old.scaleY || f.angle != old.angle
        c.automaticAlignment = moved ? false : alignCheck.state == .on
        let base = baseField.stringValue.trimmingCharacters(in: .whitespaces)
        if !base.isEmpty { c.ref = base }
        guard c != component else { return }
        onChange?(c)
    }

    private func rebuildAxes(_ axes: [SmartAxis]) {
        self.axes = axes
        for view in axesStack.arrangedSubviews { axesStack.removeArrangedSubview(view); view.removeFromSuperview() }
        axisControls = axes.enumerated().map { i, axis in
            let low = min(axis.bottom, axis.top), high = max(axis.bottom, axis.top)
            let slider = NSSlider(value: axis.bottom, minValue: low, maxValue: high, target: self, action: #selector(axisChanged(_:)))
            slider.controlSize = .small
            slider.tag = i
            slider.isContinuous = false
            slider.widthAnchor.constraint(equalToConstant: 90).isActive = true
            let field = NSTextField(string: "")
            field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            field.controlSize = .small
            field.bezelStyle = .roundedBezel
            field.alignment = .right
            field.tag = i
            field.target = self
            field.action = #selector(axisChanged(_:))
            field.widthAnchor.constraint(equalToConstant: 44).isActive = true
            let label = UI.label(axis.name, size: 11, color: .secondaryLabelColor)
            label.lineBreakMode = .byTruncatingTail
            label.toolTip = axis.name
            label.widthAnchor.constraint(equalToConstant: 44).isActive = true
            let row = NSStackView(views: [label, slider, field])
            row.spacing = 4
            row.alignment = .centerY
            axesStack.addArrangedSubview(row)
            return (slider, field)
        }
    }

    /// A smart axis slider or field moved: the component's value on that axis.
    @objc private func axisChanged(_ sender: NSControl) {
        guard var c = component, axes.indices.contains(sender.tag) else { return }
        let controls = axisControls[sender.tag]
        let value = sender is NSSlider ? controls.slider.doubleValue.rounded()
            : Double(controls.field.stringValue.replacingOccurrences(of: ",", with: ".")) ?? controls.slider.doubleValue
        c.setPieceValue(value, for: axes[sender.tag].name)
        guard c != component else { return }
        onChange?(c)
    }

    @objc private func openBase() {
        guard let component else { return }
        onOpenBase?(component.ref)
    }
}
