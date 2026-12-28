import AppKit

enum DrawingCursor {
    private static let tools: [EditorView.Tool: NSCursor] = {
        var result = [EditorView.Tool: NSCursor]()
        for (tool, name, x, y) in [(EditorView.Tool.pen, "pencil.tip", 12, 3), (.pencil, "pencil", 4, 19),
                                    (.knife, "scissors", 12, 12), (.eraser, "scope", 12, 12),
                                    (.zoom, "magnifyingglass", 10, 10)] {
            guard let icon = UI.symbol(name, size: 16, weight: .medium) else { continue }
            let image = NSImage(size: NSSize(width: 24, height: 24), flipped: false) { _ in
                let rect = NSRect(x: 2, y: 2, width: 20, height: 20)
                for (color, offsets) in [(NSColor.white, [(-1,0), (1,0), (0,1), (0,-1)]), (.black, [(0,0)])] {
                    let config = NSImage.SymbolConfiguration(paletteColors: [color])
                    let symbol = icon.withSymbolConfiguration(config) ?? icon
                    for offset in offsets {
                        symbol.draw(in: rect.offsetBy(dx: CGFloat(offset.0), dy: CGFloat(offset.1)))
                    }
                }
                return true
            }
            result[tool] = NSCursor(image: image, hotSpot: NSPoint(x: x, y: y))
        }
        return result
    }()

    static func cursor(for tool: EditorView.Tool) -> NSCursor { tools[tool] ?? .crosshair }
}

extension EditorView.Tool {
    typealias Group = [EditorView.Tool]
    static let groups: [Group] = [
        [.select, .allLayers, .lasso], [.pen], [.eraser, .knife], [.pencil, .pixel],
        [.rectangle, .ellipse], [.rotate], [.scale], [.text], [.annotation],
        [.hand], [.zoom], [.measure], [.superTool], [.instructor]
    ]

    var presentation: (title: String, symbol: String, key: CanvasCommand) {
        switch self {
        case .select: return ("Selecionar", "cursorarrow", .select)
        case .allLayers: return ("Selecionar todas as camadas", "square.3.layers.3d", .select)
        case .lasso: return ("Seleção por laço", "lasso", .select)
        case .pen: return ("Desenhar", "pencil.tip", .pen)
        case .eraser: return ("Borracha", "eraser", .eraser)
        case .knife: return ("Estilete", "scissors", .eraser)
        case .pencil: return ("Lápis", "pencil", .pencil)
        case .pixel: return ("Pixel", "square.grid.3x3.fill", .pixel)
        case .rectangle: return ("Retângulo", "rectangle", .shape)
        case .ellipse: return ("Elipse", "oval", .shape)
        case .rotate: return ("Girar", "rotate.right", .rotate)
        case .scale: return ("Redimensionar", "arrow.up.left.and.arrow.down.right", .scale)
        case .text: return ("Texto", "textformat", .text)
        case .annotation: return ("Anotações", "bubble.left", .annotation)
        case .hand: return ("Mão", "hand.raised", .hand)
        case .zoom: return ("Zoom", "magnifyingglass", .zoom)
        case .measure: return ("Medidas", "ruler", .measure)
        case .superTool: return ("SuperTool", "cursorarrow.rays", .superTool)
        case .instructor: return ("TrueType Instructor", "textformat.size", .instructor)
        case .plugin: return ("Extensão", "puzzlepiece", .select)
        }
    }

    var alternate: CanvasCommand? {
        switch self {
        case .select, .lasso, .allLayers: return .alternateSelection
        case .eraser, .knife: return .alternateCutter
        case .rectangle, .ellipse: return .alternateShape
        case .pencil, .pixel: return .alternatePencil
        default: return nil
        }
    }
}

extension EditorView {
    func preferredTool(_ first: Tool) -> Tool { toolChoices[first] ?? first }

    func cycleTool(_ first: Tool) {
        guard let choices = Tool.groups.first(where: { $0.first == first }),
              let index = choices.firstIndex(of: preferredTool(first)) else { return }
        tool = choices[(index + 1) % choices.count]
    }
}

/// AppKit's regular button tracks the mouse until release. Grouped tools
/// also accept a hold, pulling down, the small triangle or a secondary click.
final class DrawingToolButton: HoverIconButton {
    override func mouseDown(with event: NSEvent) {
        guard menu != nil, isEnabled else { return super.mouseDown(with: event) }
        let start = convert(event.locationInWindow, from: nil)
        let deadline = Date(timeIntervalSinceNow: 0.38)
        highlight(true)
        defer { highlight(false) }
        if start.x < bounds.maxX - 8 || (isFlipped ? bounds.maxY - start.y : start.y) > 8 {
            while let next = NSApp.nextEvent(matching: [.leftMouseUp, .leftMouseDragged],
                                             until: deadline, inMode: .eventTracking, dequeue: true) {
                let point = convert(next.locationInWindow, from: nil)
                if next.type == .leftMouseUp {
                    if bounds.contains(point) { sendAction(action, to: target) }
                    return
                }
                if (isFlipped ? point.y - start.y : start.y - point.y) > 5 || Date() >= deadline { break }
            }
        }
        menu?.popUp(positioning: nil, at: CGPoint(x: 0, y: isFlipped ? bounds.maxY + 2 : -2), in: self)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard menu != nil else { return }
        func y(_ offset: CGFloat) -> CGFloat { isFlipped ? bounds.maxY - offset : offset }
        let marker = NSBezierPath()
        marker.move(to: CGPoint(x: bounds.maxX - 8, y: y(7)))
        marker.line(to: CGPoint(x: bounds.maxX - 3, y: y(7)))
        marker.line(to: CGPoint(x: bounds.maxX - 5.5, y: y(4)))
        marker.close()
        (active ? NSColor.controlAccentColor : .secondaryLabelColor).setFill()
        marker.fill()
    }
}

extension MainWindowController {
    @objc func chooseDrawingTool(_ sender: AnyObject) {
        let tag = (sender as? NSMenuItem)?.tag ?? (sender as? NSButton)?.tag
        guard let tag, let tool = EditorView.Tool(rawValue: tag), tool != .plugin else { return }
        activateTool(tool)
    }

    func buildDrawingTools() {
        for group in EditorView.Tool.groups {
            let button = DrawingToolButton(symbol: group[0].presentation.symbol, tooltip: group[0].presentation.title,
                                           target: self, action: #selector(chooseDrawingTool(_:)), width: 31)
            button.tag = -1
            if group.count > 1 {
                let options = NSMenu()
                for tool in group {
                    let item = options.addItem(withTitle: tool.presentation.title,
                                               action: #selector(chooseDrawingTool(_:)), keyEquivalent: "")
                    item.target = self
                    item.tag = tool.rawValue
                    item.image = UI.symbol(tool.presentation.symbol, size: 14, weight: .regular)
                }
                button.menu = options
            }
            for tool in group { toolButtons[tool] = button }
            toolsStack.addArrangedSubview(button)
        }
    }

    func refreshShortcutHints() {
        updateToolButtons(refreshHints: true)
    }

    func updateToolButtons(refreshHints: Bool = false) {
        func label(_ key: CanvasCommand) -> String {
            (editor.shortcutBindings?.canvas ?? CanvasCommand.original).first { $0.value == key }?.key.label ?? ""
        }
        for group in EditorView.Tool.groups {
            guard let button = toolButtons[group[0]] else { continue }
            let tool = editor.preferredTool(group[0])
            let active = mode == .edit && editor.tool == tool
            if button.active != active { button.active = active }
            guard refreshHints || button.tag != tool.rawValue else { continue }
            button.tag = tool.rawValue
            let (name, symbol, command) = tool.presentation
            button.image = UI.symbol(symbol, size: 15, weight: .medium)
            button.setAccessibilityLabel(name)
            let key = label(command)
            var hint = name + (key.isEmpty ? "" : " (\(key))")
            if let alternate = tool.alternate {
                let next = label(alternate)
                if !next.isEmpty { hint += " · \(next) alterna" }
                hint += "\nMantenha pressionado para escolher a ferramenta."
                for item in button.menu?.items ?? [] { item.state = item.tag == button.tag ? .on : .off }
            }
            if tool == .eraser { hint += "\n⌥ apaga trechos entre nós." }
            button.toolTip = hint
        }
        metricsButton.active = editor.showMetrics
    }
}
