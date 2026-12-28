import AppKit

final class SidebarRowButton: NSButton {
    var selectedRow = false {
        didSet { needsDisplay = true }
    }
    var symbolName: String = "circle" {
        didSet { needsDisplay = true }
    }
    var showsChevron = false {
        didSet { needsDisplay = true }
    }

    private var tracking: NSTrackingArea?
    private var hovered = false

    convenience init(title: String, symbol: String, chevron: Bool = false,
                     target: AnyObject?, action: Selector) {
        self.init(frame: .zero)
        self.title = title
        self.symbolName = symbol
        self.showsChevron = chevron
        self.target = target
        self.action = action
        isBordered = false
        bezelStyle = .regularSquare
        alignment = .left
        font = .systemFont(ofSize: 11.5, weight: .regular)
        contentTintColor = .secondaryLabelColor
        setButtonType(.momentaryChange)
        focusRingType = .none
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 22).isActive = true
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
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

    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        if selectedRow {
            NSColor.controlAccentColor.withAlphaComponent(0.14).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 5, yRadius: 5).fill()
        } else if hovered {
            NSColor.labelColor.withAlphaComponent(0.055).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 5, yRadius: 5).fill()
        }

        let iconRect = NSRect(x: 8, y: (bounds.height - 13) / 2, width: 14, height: 13)
        if let image = UI.symbol(symbolName, size: 10.5, weight: .regular) {
            let tinted = image.withSymbolConfiguration(.init(paletteColors: [.controlAccentColor])) ?? image
            tinted.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: selectedRow ? 1 : 0.82,
                       respectFlipped: true, hints: nil)
        }

        let textX: CGFloat = 27
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: selectedRow ? .medium : .regular),
            .foregroundColor: selectedRow ? NSColor.labelColor : NSColor.labelColor.withAlphaComponent(0.82),
        ]
        (title as NSString).draw(in: NSRect(x: textX, y: (bounds.height - 15) / 2,
                                            width: bounds.width - textX - (showsChevron ? 22 : 8),
                                            height: 15),
                                  withAttributes: titleAttrs)

        if showsChevron, let chevron = UI.symbol("chevron.right", size: 7, weight: .semibold) {
            let tinted = chevron.withSymbolConfiguration(.init(paletteColors: [.tertiaryLabelColor])) ?? chevron
            tinted.draw(in: NSRect(x: bounds.width - 15, y: (bounds.height - 8) / 2, width: 5, height: 8),
                         from: .zero, operation: .sourceOver, fraction: 1,
                         respectFlipped: true, hints: nil)
        }
    }
}

final class AccentTagView: NSView {
    var text: String = "" { didSet { needsDisplay = true } }
    var action: (() -> Void)?
    private var tracking: NSTrackingArea?
    private var hovered = false

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        let size = (text as NSString).size(withAttributes: [
            .font: NSFont.systemFont(ofSize: 9, weight: .medium),
        ])
        return NSSize(width: size.width + 12, height: 16)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let color = hovered ? NSColor.controlAccentColor : NSColor.controlAccentColor.withAlphaComponent(0.88)
        color.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        (text as NSString).draw(at: NSPoint(x: (bounds.width - size.width) / 2,
                                           y: (bounds.height - size.height) / 2),
                                withAttributes: attrs)
    }

    override func mouseDown(with event: NSEvent) {
        action?()
    }
}

final class ColorDotView: NSView {
    /// Color labels use the system palette.
    var colors: [NSColor] = [.systemRed, .systemOrange, .systemYellow, .systemGreen, .systemTeal,
                             .systemBlue, .systemPurple, .systemGray]
    var selected = 0
    var onSelect: ((Int) -> Void)?
    override var intrinsicContentSize: NSSize { NSSize(width: 150, height: 20) }

    override func draw(_ dirtyRect: NSRect) {
        let d: CGFloat = 11
        let gap: CGFloat = 5
        var x: CGFloat = 2
        for (i, color) in colors.enumerated() {
            let rect = NSRect(x: x, y: (bounds.height - d) / 2, width: d, height: d)
            color.setFill()
            NSBezierPath(ovalIn: rect).fill()
            if i == selected {
                NSColor.labelColor.withAlphaComponent(0.75).setStroke()
                let ring = NSBezierPath(ovalIn: rect.insetBy(dx: -2, dy: -2))
                ring.lineWidth = 1.2
                ring.stroke()
            }
            x += d + gap
        }
    }

    override func mouseDown(with event: NSEvent) {
        let d: CGFloat = 11
        let gap: CGFloat = 5
        let x = convert(event.locationInWindow, from: nil).x
        let idx = Int(max(0, x) / (d + gap))
        if colors.indices.contains(idx) {
            selected = idx
            needsDisplay = true
            onSelect?(idx)
        }
    }
}

final class SectionHeaderButton: NSButton {
    var collapsed = false {
        didSet { updateImage() }
    }
    private let headerTitle: String
    private var tracking: NSTrackingArea?
    private var hovered = false

    init(title: String, target: AnyObject?, action: Selector?) {
        headerTitle = title
        super.init(frame: .zero)
        setAccessibilityLabel(title)
        self.target = target
        self.action = action
        isBordered = false
        bezelStyle = .regularSquare
        alignment = .left
        focusRingType = .none
        setButtonType(.momentaryChange)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 26).isActive = true
        updateImage()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func updateImage() {
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        if hovered {
            NSColor.labelColor.withAlphaComponent(0.035).setFill()
            bounds.fill()
        }
        if let chevron = UI.symbol(collapsed ? "chevron.right" : "chevron.down",
                                   size: 8, weight: .bold) {
            let tinted = chevron.withSymbolConfiguration(.init(paletteColors: [.secondaryLabelColor])) ?? chevron
            tinted.draw(in: NSRect(x: 7, y: (bounds.height - 9) / 2, width: 9, height: 9),
                         from: .zero, operation: .sourceOver, fraction: 1,
                         respectFlipped: true, hints: nil)
        }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
        ]
        let textRect = NSRect(x: 22, y: (bounds.height - 15) / 2, width: bounds.width - 30, height: 15)
        (headerTitle as NSString).draw(in: textRect, withAttributes: attrs)
    }
}
