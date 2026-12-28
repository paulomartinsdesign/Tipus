import AppKit

// MARK: - Floating pills

/// Floating white pill container with subtle shadow and border.
open class FloatingPillContainer: NSView {
    public var cornerRadius: CGFloat?
    public var customBackgroundColor: NSColor?

    public override var isFlipped: Bool { true }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    open override func draw(_ dirtyRect: NSRect) {
        let r = cornerRadius ?? (bounds.height / 2)
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)

        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let bg = customBackgroundColor ?? Tokens.graphite0
        let border = Tokens.graphite2

        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(isDark ? 0.35 : 0.07)
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 2.5

        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        bg.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()

        border.setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }
}

/// Circular or capsule floating button (e.g. checkerboard toggle, fill 'F' toggle).
final class PillIconButton: NSButton {
    var circular = true
    var active = false { didSet { needsDisplay = true } }
    private var hovered = false
    private var tracking: NSTrackingArea?

    convenience init(symbol: String? = nil, title: String = "", size: CGFloat = 26, tooltip: String = "", target: AnyObject? = nil, action: Selector? = nil) {
        self.init(frame: .zero)
        self.title = title
        if let symbol {
            self.image = UI.symbol(symbol, size: 12, weight: .regular)
            self.imagePosition = .imageOnly
        } else {
            self.imagePosition = .noImage
        }
        self.font = .systemFont(ofSize: 11, weight: .bold)
        self.target = target
        self.action = action
        self.toolTip = tooltip
        self.isBordered = false
        self.bezelStyle = .regularSquare
        self.setButtonType(.momentaryChange)
        self.focusRingType = .none
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: size).isActive = true
        heightAnchor.constraint(equalToConstant: size).isActive = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let r = circular ? (bounds.height / 2) : 6
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)

        let bg = Tokens.graphite0
        let border = Tokens.graphite2

        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(isDark ? 0.35 : 0.07)
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 2.5

        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        bg.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()

        if active {
            NSColor.labelColor.withAlphaComponent(isDark ? 0.20 : 0.00).setFill()
            path.fill()
        } else if hovered {
            NSColor.labelColor.withAlphaComponent(0.05).setFill()
            path.fill()
        }

        border.setStroke()
        path.lineWidth = 0.5
        path.stroke()

        // Plain pills with label-colored ink; inactive ones are dimmed.
        let tintColor: NSColor = active ? .labelColor : .labelColor.withAlphaComponent(0.45)
        if let img = image {
            let imgSize = img.size
            let imgRect = NSRect(x: (bounds.width - imgSize.width) / 2, y: (bounds.height - imgSize.height) / 2, width: imgSize.width, height: imgSize.height)
            img.isTemplate = true
            tintColor.set()
            img.draw(in: imgRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
        } else if !title.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? NSFont.systemFont(ofSize: 11, weight: .bold),
                .foregroundColor: tintColor,
            ]
            let size = (title as NSString).size(withAttributes: attrs)
            (title as NSString).draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2), withAttributes: attrs)
        }
    }
}

/// Floating capsule menu button (e.g. "Show All Instances ▾").
final class PillMenuButton: NSButton {
    var titleText: String = "" {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    /// When set, the pill draws an SF Symbol instead of `titleText`
    /// (e.g. the text-direction pill shows three stacked lines).
    var symbolName: String? {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    /// Draws a small check next to the label (used by the features pill).
    var showsCheckmark = false {
        didSet { needsDisplay = true }
    }
    var menuProvider: (() -> NSMenu?)?
    private var hovered = false
    private var tracking: NSTrackingArea?

    init(title: String, target: AnyObject? = nil, action: Selector? = nil) {
        self.titleText = title
        super.init(frame: .zero)
        self.target = target
        self.action = action
        self.isBordered = false
        self.bezelStyle = .regularSquare
        self.setButtonType(.momentaryChange)
        self.focusRingType = .none
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 26).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize {
        if let symbolName {
            let iconWidth = UI.symbol(symbolName, size: 11, weight: .semibold)?.size.width ?? 14
            return NSSize(width: max(56, iconWidth + 34), height: 26)
        }
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .regular),
        ]
        let size = (titleText as NSString).size(withAttributes: titleAttrs)
        return NSSize(width: max(72, size.width + 34 + (showsCheckmark ? 12 : 0)), height: 26)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let r = bounds.height / 2
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)

        let bg = Tokens.graphite0
        let border = Tokens.graphite2

        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(isDark ? 0.35 : 0.07)
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 2.5

        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        bg.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()

        if hovered {
            NSColor.labelColor.withAlphaComponent(0.05).setFill()
            path.fill()
        }

        border.setStroke()
        path.lineWidth = 0.5
        path.stroke()

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor.labelColor.withAlphaComponent(0.9),
        ]
        let textX: CGFloat = 12
        var contentWidth: CGFloat = 0
        if let symbolName, let icon = UI.symbol(symbolName, size: 11, weight: .semibold) {
            icon.isTemplate = true
            NSColor.labelColor.withAlphaComponent(0.85).set()
            let size = icon.size
            icon.draw(in: NSRect(x: textX, y: (bounds.height - size.height) / 2,
                                 width: size.width, height: size.height),
                      from: .zero, operation: .sourceOver, fraction: 1.0,
                      respectFlipped: true, hints: nil)
            contentWidth = size.width
        } else {
            let titleSize = (titleText as NSString).size(withAttributes: titleAttrs)
            (titleText as NSString).draw(at: NSPoint(x: textX, y: (bounds.height - titleSize.height) / 2), withAttributes: titleAttrs)
            contentWidth = titleSize.width
        }
        if showsCheckmark, let check = UI.symbol("checkmark", size: 7.5, weight: .bold) {
            check.isTemplate = true
            UI.accentGreen.set()
            let size = check.size
            check.draw(in: NSRect(x: textX + contentWidth - 3, y: bounds.midY - 1.5,
                                  width: size.width, height: size.height),
                       from: .zero, operation: .sourceOver, fraction: 1.0,
                       respectFlipped: true, hints: nil)
        }

        if let chevron = UI.symbol("chevron.down", size: 8, weight: .medium) {
            chevron.isTemplate = true
            NSColor.secondaryLabelColor.set()
            let chevronX = bounds.width - 16
            let chevronRect = NSRect(x: chevronX, y: (bounds.height - 8) / 2, width: 8, height: 8)
            chevron.draw(in: chevronRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
        }
    }

    override func mouseDown(with event: NSEvent) {
        if let menu = menuProvider?() {
            let point = NSPoint(x: 0, y: bounds.height + 2)
            menu.popUp(positioning: nil, at: point, in: self)
            return
        }
        super.mouseDown(with: event)
    }
}

/// Floating capsule stepper containing `—` `label` `+` (e.g. `— 240 pt +`).
final class PillStepperView: FloatingPillContainer {
    var text: String = "100%" { didSet { label.stringValue = text } }
    var onMinus: (() -> Void)?
    var onPlus: (() -> Void)?

    private let minusButton = NSButton()
    private let label = NSTextField(labelWithString: "100%")
    private let plusButton = NSButton()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 26).isActive = true

        minusButton.isBordered = false
        minusButton.bezelStyle = .regularSquare
        minusButton.setButtonType(.momentaryChange)
        minusButton.image = UI.symbol("minus", size: 9, weight: .medium)
        minusButton.imagePosition = .imageOnly
        minusButton.target = self
        minusButton.action = #selector(minusAction)
        minusButton.focusRingType = .none
        minusButton.translatesAutoresizingMaskIntoConstraints = false
        minusButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        addSubview(minusButton)

        label.font = .systemFont(ofSize: 11, weight: .regular)
        label.textColor = .labelColor.withAlphaComponent(0.85)
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        plusButton.isBordered = false
        plusButton.bezelStyle = .regularSquare
        plusButton.setButtonType(.momentaryChange)
        plusButton.image = UI.symbol("plus", size: 9, weight: .medium)
        plusButton.imagePosition = .imageOnly
        plusButton.target = self
        plusButton.action = #selector(plusAction)
        plusButton.focusRingType = .none
        plusButton.translatesAutoresizingMaskIntoConstraints = false
        plusButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        addSubview(plusButton)

        NSLayoutConstraint.activate([
            minusButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            minusButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            minusButton.heightAnchor.constraint(equalToConstant: 22),

            label.leadingAnchor.constraint(equalTo: minusButton.trailingAnchor, constant: 2),
            label.trailingAnchor.constraint(equalTo: plusButton.leadingAnchor, constant: -2),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),

            plusButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            plusButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            plusButton.heightAnchor.constraint(equalToConstant: 22),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func minusAction() { onMinus?() }
    @objc private func plusAction() { onPlus?() }
}

/// Floating capsule container housing a slider with sleek padding.
final class PillSliderContainer: FloatingPillContainer {
    let slider = NSSlider()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 26).isActive = true

        slider.controlSize = .mini
        slider.isContinuous = true
        slider.trackFillColor = .controlAccentColor
        slider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(slider)

        NSLayoutConstraint.activate([
            slider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            slider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
            slider.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
