import AppKit
import TipusCore

/// Nine positions in the selection bounds, laid out in the same order as the canvas.
final class TransformOriginPicker: NSStackView {
    private(set) var origin = SelectionBox.Origin.center
    let reference = NSPopUpButton()
    private var point: CGPoint?
    private(set) var metric: MetricReference?
    var freePoint: CGPoint? {
        get { point }
        set {
            point = newValue
            metric = nil
            updateControls()
        }
    }
    var hasReference: Bool { point != nil || metric != nil }

    func chooseMetric(_ selection: MetricReference?) {
        point = nil
        metric = selection
        updateControls()
    }

    func referencePoint(master: FontMaster?, width: Double) -> CGPoint? {
        if let point { return point }
        guard let metric, let master else { return nil }
        return CGPoint(x: width / 2, y: metric.y(in: master))
    }

    private func updateControls() {
        for button in buttons {
            button.state = !hasReference && button.tag == origin.rawValue ? .on : .off
            button.contentTintColor = button.state == .on ? .controlAccentColor : .secondaryLabelColor
        }
        if let metric, let i = MetricReference.allCases.firstIndex(of: metric) {
            reference.selectItem(at: i + 1)
        } else { reference.selectItem(at: point == nil ? 0 : reference.numberOfItems - 1) }
        onChange?()
    }

    @objc private func changeReference() {
        let index = reference.indexOfSelectedItem - 1
        chooseMetric(MetricReference.allCases.indices.contains(index) ? MetricReference.allCases[index] : nil)
    }

    var onChange: (() -> Void)?
    private var buttons: [NSButton] = []

    init() {
        super.init(frame: .zero)
        reference.controlSize = .small
        reference.addItems(withTitles: ["Seleção"] + MetricReference.allCases.map(\.label) + ["Ponto livre"])
        reference.autoenablesItems = false
        reference.lastItem?.isEnabled = false
        reference.target = self
        reference.action = #selector(changeReference)
        reference.setAccessibilityLabel("Origem da transformação")
        reference.toolTip = "Use os nove pontos da seleção ou uma métrica do master. Para um ponto livre, clique com Girar ou Escala."
        reference.widthAnchor.constraint(equalToConstant: 132).isActive = true
        orientation = .vertical
        spacing = 1
        let rows: [[(SelectionBox.Origin, String)]] = [
            [(.topLeft, "Superior esquerdo"), (.top, "Superior"), (.topRight, "Superior direito")],
            [(.left, "Esquerdo"), (.center, "Centro"), (.right, "Direito")],
            [(.bottomLeft, "Inferior esquerdo"), (.bottom, "Inferior"), (.bottomRight, "Inferior direito")],
        ]
        for positions in rows {
            let row = NSStackView()
            row.spacing = 1
            for (position, label) in positions {
                let button = NSButton(title: "", target: self, action: #selector(choose(_:)))
                button.setButtonType(.toggle)
                button.isBordered = false
                button.imagePosition = .imageOnly
                button.image = UI.symbol("circle.fill", size: 5)
                button.alternateImage = UI.symbol("circle.fill", size: 9)
                button.tag = position.rawValue
                button.state = position == origin ? .on : .off
                button.toolTip = "Pivô · " + label
                button.setAccessibilityLabel("Pivô · " + label)
                button.widthAnchor.constraint(equalToConstant: 12).isActive = true
                button.heightAnchor.constraint(equalToConstant: 12).isActive = true
                row.addArrangedSubview(button)
                buttons.append(button)
            }
            addArrangedSubview(row)
        }
        updateControls()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSColor.separatorColor.setStroke()
        let frame = bounds.insetBy(dx: 6, dy: 6)
        NSBezierPath(rect: frame).stroke()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func choose(_ sender: NSButton) {
        guard let position = SelectionBox.Origin(rawValue: sender.tag) else { return }
        origin = position
        freePoint = nil
    }
}


extension MetricReference {
    var label: String {
        switch self {
        case .baseline: return "Linha de base"
        case .xHeight: return "Altura-x"
        case .halfXHeight: return "½ altura-x"
        case .capHeight: return "Altura de caixa alta"
        case .halfCapHeight: return "½ caixa alta"
        case .ascender: return "Ascendente"
        case .descender: return "Descendente"
        case .layerCenter: return "Centro da camada"
        }
    }
}
