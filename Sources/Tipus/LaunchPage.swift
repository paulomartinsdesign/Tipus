import AppKit

/// The same canvas hosts recent files and the writing-system picker. A project
/// opened from a document uses a sheet with the very same content.
final class LaunchWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { sheetParent == nil }

    init(page: LaunchPage) {
        super.init(contentRect: page.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        tabbingMode = .disallowed
        contentView = page
        center()
    }

    override func performClose(_ sender: Any?) {
        guard attachedSheet == nil else { return }
        (contentView as? LaunchPage)?.onDismiss?()
    }

    override func cancelOperation(_ sender: Any?) { performClose(sender) }

    // The main menu binds ⌘A and ⌘Z to the drawing editor. While a project
    // field has focus those commands belong to its field editor.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let text = firstResponder as? NSTextView, text.isFieldEditor {
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            switch (flags, event.charactersIgnoringModifiers?.lowercased()) {
            case (.command, "a"): text.selectAll(nil); return true
            case (.command, "z"): text.undoManager?.undo(); return true
            case ([.command, .shift], "z"): text.undoManager?.redo(); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

class LaunchPage: NSView {
    static let size = NSSize(width: 920, height: 520)
    let sidebar = FlippedView(frame: NSRect(x: 650, y: 0, width: 270, height: 520))
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 650, height: 520))
    let grid = FlippedView()
    var onDismiss: (() -> Void)?
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }

    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        let glass = NSVisualEffectView(frame: scroll.frame)
        glass.material = .sidebar
        glass.blendingMode = .behindWindow
        glass.state = .active
        addSubview(glass)
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = grid
        addSubview(scroll)
        addSubview(sidebar)
        let close = NSButton(image: UI.symbol("xmark", size: 13, weight: .semibold) ?? NSImage(),
                             target: self, action: #selector(dismiss))
        close.frame = NSRect(x: 4, y: 4, width: 24, height: 24)
        close.isBordered = false
        close.contentTintColor = .secondaryLabelColor
        close.setAccessibilityLabel("Fechar")
        close.toolTip = "Fechar"
        addSubview(close)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        Tokens.color(0xECEEF1, 0x25262A).setFill()
        sidebar.frame.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: sidebar.frame.minX, y: 0, width: 1, height: bounds.height).fill()
    }

    @objc func dismiss() { onDismiss?() }

    func arrange(_ tiles: [LaunchTile], columns: Int, pitch: NSSize, inset: NSPoint) {
        grid.subviews.forEach { $0.removeFromSuperview() }
        let rows = (tiles.count + columns - 1) / columns
        let height = max(bounds.height, inset.y + CGFloat(rows) * pitch.height + 8)
        grid.frame = NSRect(x: 0, y: 0, width: 630, height: height)
        for (i, tile) in tiles.enumerated() {
            tile.frame = NSRect(x: inset.x + CGFloat(i % columns) * pitch.width,
                                y: inset.y + CGFloat(i / columns) * pitch.height,
                                width: pitch.width, height: pitch.height).insetBy(dx: 4, dy: 3)
            grid.addSubview(tile)
        }
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }
}

/// Own the drawing rects rather than letting NSButtonCell shrink the icon to
/// make room for a two-line caption. Outlines stay in font coordinates.
final class LaunchTile: NSButton {
    enum Artwork {
        case newDocument
        case recent
        case script(String)
    }
    let artwork: Artwork
    let subtitle: String?
    var outline: CGPath? { didSet { needsDisplay = true } }
    var selected = false {
        didSet {
            setAccessibilityValue(selected)
            needsDisplay = true
        }
    }
    private var hovered = false { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }

    init(_ title: String, subtitle: String? = nil, artwork: Artwork, target: AnyObject, action: Selector) {
        self.artwork = artwork
        self.subtitle = subtitle
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        isBordered = false
        focusRingType = .exterior
        setAccessibilityLabel(title)
        if let subtitle { setAccessibilityHelp(subtitle) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
                                       owner: self))
    }

    required init?(coder: NSCoder) { fatalError() }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func draw(_ dirtyRect: NSRect) {
        if selected || isHighlighted || hovered {
            let color: NSColor = selected ? .controlAccentColor : .labelColor
            color.withAlphaComponent(isHighlighted ? 0.22 : selected ? 0.14 : 0.06).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill()
        }
        let ink = selected ? NSColor.controlAccentColor : NSColor.labelColor.withAlphaComponent(0.62)
        let cx = bounds.midX
        switch artwork {
        case .newDocument:
            let disk = NSBezierPath(ovalIn: NSRect(x: cx - 38, y: 18, width: 76, height: 76))
            disk.windingRule = .evenOdd
            // A single cutout keeps the centre transparent as well.
            for (x, y) in [(-2, -31), (2, -31), (2, -2), (31, -2), (31, 2), (2, 2),
                           (2, 31), (-2, 31), (-2, 2), (-31, 2), (-31, -2), (-2, -2)] {
                let p = NSPoint(x: cx + CGFloat(x), y: 56 + CGFloat(y))
                if x == -2 && y == -31 { disk.move(to: p) } else { disk.line(to: p) }
            }
            disk.close()
            ink.setFill()
            disk.fill()
            caption(title, y: 114, size: 11.5, weight: .semibold)
        case .recent:
            let rect = NSRect(x: cx - 77, y: 35, width: 154, height: 60)
            if !drawOutline(in: rect, color: ink) {
                let icon = UI.symbol("doc.text", size: 42, weight: .light)
                icon?.draw(in: NSRect(x: cx - 23, y: 41, width: 46, height: 48),
                           from: .zero, operation: .sourceOver, fraction: 0.55, respectFlipped: true, hints: nil)
            }
            caption(title, y: 109, size: 11.5, weight: .semibold)
            if let subtitle { caption(subtitle, y: 125, size: 11, color: .secondaryLabelColor) }
        case let .script(mark):
            let rect = NSRect(x: cx - 28, y: 10, width: 56, height: 52)
            if !drawOutline(in: rect, color: ink) {
                let s = NSAttributedString(string: mark, attributes: [.font: NSFont.systemFont(ofSize: 48),
                                                                     .foregroundColor: ink])
                s.draw(at: NSPoint(x: cx - s.size().width / 2, y: rect.midY - s.size().height / 2))
            }
            caption(title, y: 76, size: 13, weight: .medium)
            if selected {
                NSColor.controlAccentColor.setFill()
                NSBezierPath(ovalIn: NSRect(x: bounds.maxX - 22, y: 9, width: 15, height: 15)).fill()
                let tick = NSBezierPath()
                tick.move(to: NSPoint(x: bounds.maxX - 18, y: 16))
                tick.line(to: NSPoint(x: bounds.maxX - 15, y: 19))
                tick.line(to: NSPoint(x: bounds.maxX - 11, y: 14))
                tick.lineWidth = 1.7
                tick.lineCapStyle = .round
                NSColor.white.setStroke()
                tick.stroke()
            }
        }
    }

    private func drawOutline(in rect: NSRect, color: NSColor) -> Bool {
        guard let outline, let context = NSGraphicsContext.current?.cgContext else { return false }
        let box = outline.boundingBoxOfPath
        guard box.width > 0, box.height > 0 else { return false }
        let scale = min(rect.width / box.width, rect.height / box.height)
        context.saveGState()
        context.translateBy(x: rect.midX, y: rect.midY)
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -box.midX, y: -box.midY)
        color.setFill()
        context.addPath(outline)
        context.fillPath(using: .winding)
        context.restoreGState()
        return true
    }

    private func caption(_ text: String, y: CGFloat, size: CGFloat, weight: NSFont.Weight = .regular,
                         color: NSColor = .labelColor) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingMiddle
        (text as NSString).draw(in: NSRect(x: 6, y: y, width: bounds.width - 12, height: 18),
                                withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                 .paragraphStyle: style, .foregroundColor: color])
    }
}
