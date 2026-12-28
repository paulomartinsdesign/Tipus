import AppKit
import TipusCore

/// A stepper edits the setting. Only Return or a direction button edits the glyph.
private final class TransformNumber: NSStackView, NSTextFieldDelegate {
    let field = NSTextField(string: "")
    private let stepper = NSStepper()
    var onChange: ((Double) -> Void)?
    var onReturn: (() -> Void)?

    var value: Double? {
        let input = field.stringValue.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: ".")
        guard let number = Double(input), number.isFinite,
              number >= stepper.minValue, number <= stepper.maxValue else { return nil }
        return number
    }

    init(_ label: String, _ initial: Double, unit: String, range: ClosedRange<Double>) {
        super.init(frame: .zero)
        alignment = .centerY
        spacing = 3
        field.controlSize = .small
        field.bezelStyle = .roundedBezel
        field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        field.alignment = .right
        field.setAccessibilityLabel(label)
        field.toolTip = label
        field.widthAnchor.constraint(equalToConstant: 66).isActive = true
        field.heightAnchor.constraint(equalToConstant: 21).isActive = true
        field.delegate = self
        field.cell?.sendsActionOnEndEditing = false
        field.target = self
        field.action = #selector(commit)
        addArrangedSubview(field)
        if !unit.isEmpty {
            stepper.controlSize = .small
            stepper.target = self
            stepper.action = #selector(step)
            stepper.setAccessibilityLabel("Ajustar " + label.lowercased())
            stepper.toolTip = "Ajustar " + label.lowercased()
            let suffix = UI.label(unit, size: 11, color: .secondaryLabelColor)
            suffix.widthAnchor.constraint(equalToConstant: 12).isActive = true
            addArrangedSubview(stepper)
            addArrangedSubview(suffix)
        }
        stepper.minValue = range.lowerBound
        stepper.maxValue = range.upperBound
        set(initial)
    }

    required init?(coder: NSCoder) { fatalError() }

    func set(_ number: Double) {
        stepper.doubleValue = number
        let text = number == number.rounded() ? String(Int(number)) : String(number)
        field.stringValue = text.replacingOccurrences(of: ".", with: Locale.current.decimalSeparator ?? ".")
        field.textColor = field.isEnabled ? .labelColor : .disabledControlTextColor
    }

    func setEnabled(_ enabled: Bool) {
        field.isEnabled = enabled
        stepper.isEnabled = enabled
        field.textColor = enabled ? .labelColor : .disabledControlTextColor
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let value else { field.textColor = .systemRed; return }
        field.textColor = .labelColor
        stepper.doubleValue = value
        onChange?(value)
    }

    @objc private func step() {
        set(stepper.doubleValue)
        onChange?(stepper.doubleValue)
    }

    @objc private func commit() { onReturn?() }
}

final class TransformPaletteView: NSStackView {
    enum Action {
        case flip(horizontal: Bool)
        case scale(Double, Double)
        case rotate(Double)
        case slant(x: Double, y: Double)
        case move(Double, Double)
        case align(AlignEdge)
        case distribute(horizontal: Bool)
        case combine(PathBoolean)
    }

    var onAction: ((Action) -> Void)?
    let originPicker = TransformOriginPicker()
    private let x = TransformNumber("Escala X", 110, unit: "%", range: 0.01...10000)
    private let y = TransformNumber("Escala Y", 110, unit: "%", range: 0.01...10000)
    private let rotation = TransformNumber("Rotação", 30, unit: "°", range: -360...360)
    private let slantX = TransformNumber("Inclinação horizontal", 5, unit: "°", range: -89.99...89.99)
    private let slantY = TransformNumber("Inclinação vertical", 5, unit: "°", range: -89.99...89.99)
    private let dx = TransformNumber("Deslocamento X", 0, unit: "", range: -100000...100000)
    private let dy = TransformNumber("Deslocamento Y", 0, unit: "", range: -100000...100000)
    private var linked = true
    private lazy var lock = button("lock.fill", "Manter proporções") { [weak self] in
        self?.linked.toggle()
        self?.updateLock()
    }

    private final class Tool: HoverIconButton {
        var run: (() -> Void)?
        @objc func performTool() { run?() }
    }

    private func button(_ symbol: String, _ label: String, width: CGFloat = 24,
                        _ run: @escaping () -> Void) -> Tool {
        let tool = Tool(symbol: symbol, tooltip: label, width: width)
        tool.target = tool
        tool.action = #selector(Tool.performTool)
        tool.run = run
        tool.active = false
        tool.setAccessibilityLabel(label)
        return tool
    }

    private func tool(_ symbol: String, _ label: String, _ action: Action, width: CGFloat = 24) -> Tool {
        button(symbol, label, width: width) { [weak self] in self?.onAction?(action) }
    }

    private func row(_ views: [NSView], gap: CGFloat = 4) -> NSStackView {
        let line = NSStackView(views: views)
        line.alignment = .centerY
        line.spacing = gap
        return line
    }

    private func title(_ text: String, width: CGFloat = 58) -> NSTextField {
        let label = UI.label(text, size: 11, color: .secondaryLabelColor)
        label.widthAnchor.constraint(equalToConstant: width).isActive = true
        return label
    }

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .centerX
        spacing = 2
        addArrangedSubview(row([originPicker, originPicker.reference,
            tool("arrow.left.and.right.righttriangle.left.righttriangle.right", "Espelhar na horizontal", .flip(horizontal: true)),
            tool("arrow.up.and.down.righttriangle.up.righttriangle.down", "Espelhar na vertical", .flip(horizontal: false))], gap: 3))

        let values = NSStackView(views: [x, y])
        values.orientation = .vertical
        values.spacing = 2
        let scale = NSStackView(views: [title("Escala"), lock])
        scale.orientation = .vertical
        scale.alignment = .leading
        scale.spacing = 1
        addArrangedSubview(row([scale,
            button("arrow.down.right.and.arrow.up.left", "Aplicar escala inversa") { [weak self] in self?.applyScale(inverse: true) },
            values,
            button("arrow.up.left.and.arrow.down.right", "Aplicar escala") { [weak self] in self?.applyScale(inverse: false) }]))
        x.onChange = { [weak self] value in
            guard let self, linked else { return }
            y.set(value)
        }
        x.onReturn = { [weak self] in self?.applyScale(inverse: false) }
        y.onReturn = x.onReturn
        updateLock()
        angleRow("Girar", rotation, "Girar à esquerda", "Girar à direita") { .rotate($0) }
        angleRow("Inclinar X", slantX, "Inclinar à esquerda", "Inclinar à direita") { .slant(x: $0, y: 0) }
        angleRow("Inclinar Y", slantY, "Inclinar para baixo", "Inclinar para cima") { .slant(x: 0, y: $0) }
        dx.onReturn = { [weak self] in self?.moveSelection() }
        dy.onReturn = dx.onReturn
        addArrangedSubview(row([title("Mover", width: 34), UI.label("X", size: 10, color: .secondaryLabelColor), dx,
            UI.label("Y", size: 10, color: .secondaryLabelColor), dy,
            button("arrow.forward", "Mover em X e Y") { [weak self] in self?.moveSelection() }]))
        let divider = NSBox()
        divider.boxType = .separator
        divider.widthAnchor.constraint(equalToConstant: 220).isActive = true
        addArrangedSubview(divider)
        addArrangedSubview(row([
            tool("align.horizontal.left", "Alinhar à esquerda", .align(.left), width: 32),
            tool("align.horizontal.center", "Centralizar na horizontal", .align(.centerX), width: 32),
            tool("align.horizontal.right", "Alinhar à direita", .align(.right), width: 32),
            tool("align.vertical.top", "Alinhar ao topo", .align(.top), width: 32),
            tool("align.vertical.center", "Centralizar na vertical", .align(.centerY), width: 32),
            tool("align.vertical.bottom", "Alinhar à base", .align(.bottom), width: 32)]))
        let operations: [(String, PathBoolean)] = [("Unir contornos", .union), ("Subtrair contornos", .subtract),
                                                   ("Interseção de contornos", .intersect)]
        let shapes = operations.map { label, op in
            let b = tool("square.on.square", label, .combine(op), width: 32)
            b.image = Self.shapeIcon(op)
            if #unavailable(macOS 14) { b.isEnabled = false; b.toolTip = "Requer macOS 14 ou posterior" }
            return b
        }
        let bar = NSBox()
        bar.boxType = .separator
        bar.widthAnchor.constraint(equalToConstant: 1).isActive = true
        bar.heightAnchor.constraint(equalToConstant: 15).isActive = true
        addArrangedSubview(row(shapes + [bar,
            tool("distribute.horizontal.center", "Distribuir na horizontal", .distribute(horizontal: true), width: 32),
            tool("distribute.vertical.center", "Distribuir na vertical", .distribute(horizontal: false), width: 32)], gap: 9))
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateLock() {
        lock.image = UI.symbol(linked ? "lock.fill" : "lock.open", size: 12)
        lock.active = linked
        lock.setAccessibilityValue(linked ? "Ativado" : "Desativado")
        if linked, let value = x.value { y.set(value) }
        y.setEnabled(!linked)
    }

    private func applyScale(inverse: Bool) {
        guard let sx = x.value, let sy = linked ? x.value : y.value else { NSSound.beep(); return }
        guard sx != 100 || sy != 100 else { return }
        onAction?(.scale(inverse ? 10000 / sx : sx, inverse ? 10000 / sy : sy))
    }

    private func moveSelection() {
        guard let x = dx.value, let y = dy.value else { NSSound.beep(); return }
        if x != 0 || y != 0 { onAction?(.move(x, y)) }
    }

    private func angleRow(_ name: String, _ number: TransformNumber, _ left: String, _ right: String,
                          action: @escaping (Double) -> Action) {
        let rotate = number === rotation
        func direction(_ reverse: Bool) -> Tool {
            let label = reverse ? left : right
            let b = button(reverse ? "rotate.left" : "rotate.right", label) { [weak self, weak number] in
                guard let value = number?.value else { NSSound.beep(); return }
                let amount = rotate && NSEvent.modifierFlags.contains(.option) ? 90 : value
                let positive = rotate ? reverse : !reverse
                if amount != 0 { self?.onAction?(action(positive ? amount : -amount)) }
            }
            if rotate { b.toolTip = label + " (⌥ para 90°)" }
            else { b.image = Self.slantIcon(vertical: number === slantY, reverse: reverse) }
            return b
        }
        let back = direction(true), forward = direction(false)
        number.onReturn = rotate ? back.run : forward.run
        addArrangedSubview(row([title(name), back, number, forward]))
    }

    // Template images use the same adaptive tint as the system symbols.
    private static func slantIcon(vertical: Bool, reverse: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let path = NSBezierPath()
            for (i, p) in [(1, 3), (12, 3), (17, 15), (6, 15)].enumerated() {
                let x = CGFloat(reverse ? 18 - p.0 : p.0), y = CGFloat(p.1)
                let point = vertical ? NSPoint(x: y, y: x) : NSPoint(x: x, y: y)
                if i == 0 { path.move(to: point) } else { path.line(to: point) }
            }
            path.close()
            path.lineJoinStyle = .round
            path.lineWidth = 1.5
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func shapeIcon(_ operation: PathBoolean) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let a = NSRect(x: 1, y: 6, width: 11, height: 11)
            let b = NSRect(x: 6, y: 1, width: 11, height: 11)
            let overlap = a.intersection(b)
            NSColor.black.withAlphaComponent(0.45).setStroke()
            NSBezierPath(rect: a).stroke()
            NSBezierPath(rect: b).stroke()
            NSColor.black.setFill()
            switch operation {
            case .union: a.fill(); b.fill()
            case .subtract:
                let path = NSBezierPath(rect: a)
                path.append(NSBezierPath(rect: overlap))
                path.windingRule = .evenOdd
                path.fill()
            case .intersect: overlap.fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
