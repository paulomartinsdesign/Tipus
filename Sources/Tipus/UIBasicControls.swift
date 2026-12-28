import AppKit

final class HairlineView: NSView {
    var color: NSColor = UI.hairline
    var vertical = false

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        if vertical {
            NSRect(x: 0, y: 0, width: 1 / (window?.backingScaleFactor ?? 2),
                   height: bounds.height).fill()
        } else {
            NSRect(x: 0, y: 0, width: bounds.width,
                   height: 1 / (window?.backingScaleFactor ?? 2)).fill()
        }
    }
}

/// Small toolbar/panel button with hover and active states.
class HoverIconButton: NSButton {
    var active = false {
        didSet { updateAppearance() }
    }
    var compact = false {
        didSet { updateAppearance() }
    }
    var hovered = false {
        didSet { needsDisplay = true }
    }

    private var tracking: NSTrackingArea?

    convenience init(symbol: String, tooltip: String, target: AnyObject? = nil,
                     action: Selector? = nil, width: CGFloat = 24) {
        self.init(frame: .zero)
        image = UI.symbol(symbol, size: 14, weight: .regular)
        imagePosition = .imageOnly
        isBordered = false
        bezelStyle = .regularSquare
        setButtonType(.momentaryChange)
        self.target = target
        self.action = action
        toolTip = tooltip
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: width).isActive = true
        heightAnchor.constraint(equalToConstant: 24).isActive = true
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        focusRingType = .none
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
    }

    private func updateAppearance() {
        contentTintColor = active ? .controlAccentColor : .secondaryLabelColor
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 1, dy: max(1, (bounds.height - 22) / 2))
        if active {
            NSColor.controlAccentColor.withAlphaComponent(0.16).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
        } else if hovered, isEnabled {
            NSColor.labelColor.withAlphaComponent(0.07).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
        }
        super.draw(dirtyRect)
    }
}

/// Compact tabs share the available width even with long proof strings.
final class ToolbarTabButton: NSButton {
    var selectedTab = false { didSet { needsDisplay = true } }
    private var titleText = ""

    convenience init(title: String, target: AnyObject?, action: Selector) {
        self.init(frame: .zero)
        self.target = target
        self.action = action
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setTitle(title)
    }

    func setTitle(_ title: String) {
        titleText = title
        setAccessibilityLabel(title)
        needsDisplay = true
    }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 24) }

    override func draw(_ dirtyRect: NSRect) {
        (selectedTab ? NSColor.textBackgroundColor : NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.12 : 0.055)).setFill()
        bounds.fill()
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: selectedTab ? .medium : .regular),
            .foregroundColor: selectedTab ? NSColor.labelColor : NSColor.secondaryLabelColor,
            .paragraphStyle: style
        ]
        (titleText as NSString).draw(in: NSRect(x: 4, y: bounds.midY - 7.5, width: max(0, bounds.width - 8), height: 15),
                                    withAttributes: attributes)
    }
}
