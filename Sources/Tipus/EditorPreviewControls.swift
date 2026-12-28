import AppKit

/// A wide hit area around a thin rule. Track in window coordinates so the
/// separator can move under the pointer without feeding its motion back in.
final class PreviewDivider: NSView {
    var vertical = false {
        didSet {
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
    }
    var onResize: ((CGFloat) -> Void)?
    var onReset: (() -> Void)?
    private var start: (point: CGPoint, extent: CGFloat)?
    var extent: CGFloat = 0

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: vertical ? .resizeLeftRight : .resizeUpDown)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            start = nil
            onReset?()
        } else {
            start = (event.locationInWindow, extent)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let p = event.locationInWindow
        onResize?(start.extent + (vertical ? start.point.x - p.x : p.y - start.point.y))
    }

    override func mouseUp(with event: NSEvent) { start = nil }

    override func draw(_ dirtyRect: NSRect) {
        UI.canvasBackground.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        let line = vertical ? NSRect(x: floor(bounds.midX), y: 0, width: 1, height: bounds.height)
                            : NSRect(x: 0, y: floor(bounds.midY), width: bounds.width, height: 1)
        line.fill()
        let grip = vertical ? NSRect(x: bounds.midX - 1.5, y: bounds.midY - 30, width: 3, height: 60)
                            : NSRect(x: bounds.midX - 30, y: bounds.midY - 1.5, width: 60, height: 3)
        NSColor.tertiaryLabelColor.setFill()
        NSBezierPath(roundedRect: grip, xRadius: 1.5, yRadius: 1.5).fill()
    }
}

/// Native borderless controls with an explicit accent in both appearances.
final class EditBarButton: NSButton {
    var active = false { didSet { if oldValue != active { refresh() } } }
    var caption = "" { didSet { if oldValue != caption { refresh() } } }
    var menuProvider: (() -> NSMenu?)?

    init(_ help: String, symbol: String? = nil, title: String = "") {
        super.init(frame: .zero)
        isBordered = false
        bezelStyle = .regularSquare
        setButtonType(.momentaryChange)
        toolTip = help
        setAccessibilityLabel(help)
        if let symbol {
            image = UI.symbol(symbol, size: 13, weight: .medium)
            imagePosition = .imageOnly
        }
        caption = title
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func refresh() {
        let color: NSColor = active ? .controlAccentColor : .secondaryLabelColor
        contentTintColor = color
        if !caption.isEmpty {
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.lineBreakMode = .byTruncatingTail
            let bold = caption == "To" || caption == "F"
            attributedTitle = NSAttributedString(string: caption, attributes: [
                .foregroundColor: color, .font: NSFont.systemFont(ofSize: bold ? 14 : 11, weight: bold ? .bold : .medium),
                .paragraphStyle: style, .kern: bold ? -0.65 : 0,
            ])
        }
        needsDisplay = true
    }

    func useMenu(_ provider: @escaping () -> NSMenu?) {
        menuProvider = provider
        target = self
        action = #selector(openMenu)
    }

    @objc private func openMenu() {
        menuProvider?()?.popUp(positioning: nil, at: NSPoint(x: 0, y: -3), in: self)
    }
}

final class EditorBottomBarView: NSView {
    let eye = EditBarButton("Mostrar prévia", symbol: "eye")
    let source = EditBarButton("Escolher mestra ou instância da prévia", symbol: "chevron.down", title: "–")
    let invert = EditBarButton("Inverter contraste da prévia", symbol: "circle.lefthalf.filled")
    let flip = EditBarButton("Virar prévia de cabeça para baixo", title: "F")
    let slider = NSSlider(value: 0, minValue: 0, maxValue: 8, target: nil, action: nil)
    let fill = EditBarButton("Preenchimento do desenho", symbol: "square.fill")
    let text = NSTextField(string: "")
    let kerning = EditBarButton("Kerning", title: "To")
    let features = EditBarButton("Recursos OpenType", symbol: "switch.2")
    let automatic = EditBarButton("Direção automática para texto misto", symbol: "arrow.left.arrow.right")
    let ltr = EditBarButton("Da esquerda para a direita", symbol: "text.alignleft")
    let rtl = EditBarButton("Da direita para a esquerda", symbol: "text.alignright")
    let vertical = EditBarButton("De cima para baixo", symbol: "arrow.down.to.line")
    let minus = EditBarButton("Diminuir zoom do editor", symbol: "minus")
    let zoom = EditBarButton("Ajustar à janela", title: "100 pt")
    let plus = EditBarButton("Aumentar zoom do editor", symbol: "plus")

    override init(frame: NSRect) {
        super.init(frame: frame)
        source.imagePosition = .imageTrailing
        source.image = UI.symbol("chevron.down", size: 8, weight: .semibold)
        source.cell?.lineBreakMode = .byTruncatingTail
        slider.controlSize = .small
        slider.isContinuous = true
        slider.toolTip = "Desfoque da prévia"
        slider.setAccessibilityLabel("Desfoque da prévia")
        text.placeholderString = "Texto da prévia"
        text.toolTip = "Texto da prévia (ex.: AVATAR, /a.sc)"
        text.setAccessibilityLabel("Texto da prévia")
        text.controlSize = .small
        text.font = .systemFont(ofSize: 11)
        text.bezelStyle = .roundedBezel
        for view: NSView in [eye, source, invert, flip, slider, text, fill, kerning, features,
                             automatic, ltr, rtl, vertical, minus, zoom, plus] {
            addSubview(view)
        }
        showPreview(false)
    }

    required init?(coder: NSCoder) { fatalError() }

    func showPreview(_ visible: Bool) {
        eye.active = visible
        let title = visible ? "Ocultar prévia" : "Mostrar prévia"
        eye.toolTip = title
        eye.setAccessibilityLabel(title)
        for view: NSView in [source, invert, flip, slider, text] { view.isHidden = !visible }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let compact = bounds.width < 690
        let side: CGFloat = compact ? 22 : 26
        func put(_ v: NSView, _ x: CGFloat, _ w: CGFloat, _ h: CGFloat = 26) {
            v.frame = NSRect(x: x, y: floor((bounds.height - h) / 2), width: max(0, w), height: h)
        }
        var right = bounds.width - 5
        func trailing(_ v: NSView, _ width: CGFloat) {
            right -= width
            put(v, right, width)
        }
        trailing(plus, side)
        trailing(zoom, 54)
        trailing(minus, side)
        right -= 5
        for button in [vertical, rtl, ltr, automatic] { trailing(button, side) }
        right -= 5
        trailing(features, side)
        trailing(kerning, 36)
        trailing(fill, side)
        put(eye, 4, 29)
        var left: CGFloat = 36
        if eye.active {
            let width: CGFloat = compact ? 72 : 110
            put(source, left, width)
            left += width + 3
            put(invert, left, side)
            left += side
            put(flip, left, side)
            left += side + 5
            let sliderWidth: CGFloat = compact ? 52 : 80
            put(slider, left, sliderWidth, 20)
            left += sliderWidth + 9
            put(text, left, min(224, right - left - 6), 21)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        UI.bottomBarBackground.setFill()
        bounds.fill()
    }
}
