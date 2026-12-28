import AppKit
import TipusCore

private extension TrueTypeHint.Kind {
    var label: String { String(rawValue.dropFirst(2)) }

    var help: String {
        switch self {
        case .snap: return "Selecione um nó livre para ajustar à grade de pixels."
        case .stem: return "Selecione as duas bordas da haste, com pelo menos um nó livre."
        case .shift: return "Selecione um nó já instruído e um nó livre para receber o mesmo deslocamento."
        case .interpolate: return "Selecione dois nós de referência já instruídos e um nó livre."
        }
    }
}

enum TrueTypeHintCommand {
    case add(TrueTypeHint.Kind, horizontal: Bool)
    case move(index: Int, hint: TrueTypeHint)
    case rounding(TrueTypeHint.Rounding, horizontal: Bool)
    case remove

    func apply(to layer: inout Layer, selection: Set<NodeRef>) -> Bool {
        let nodes = selection.map { NodeIndex(path: $0.path, node: $0.node) }
        switch self {
        case .add(let kind, let horizontal):
            return layer.addTrueTypeHint(kind, horizontal: horizontal, nodes: nodes)
        case .move(let index, let hint):
            guard nodes.count == 1, layer.trueTypeHints.contains(where: { $0.index == index && $0.hint == hint }) else {
                return false
            }
            return layer.retargetTrueTypeHint(at: index, to: nodes[0])
        case .rounding(let mode, let horizontal):
            return layer.setTrueTypeRounding(mode, horizontal: horizontal, targets: Set(nodes)) > 0
        case .remove:
            return layer.removeTrueTypeHints(touching: Set(nodes)) > 0
        }
    }

    static func menuItem(layer: Layer? = nil, selection: Set<NodeRef> = []) -> NSMenuItem {
        let item = NSMenuItem(title: "Instruções TrueType", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: item.title)
        item.submenu = menu
        func add(_ title: String, _ command: Self, _ help: String) {
            let entry = NSMenuItem(title: title, action: #selector(MainWindowController.trueTypeHintAction(_:)), keyEquivalent: "")
            entry.representedObject = command
            entry.toolTip = help
            menu.addItem(entry)
        }
        for horizontal in [true, false] {
            if !horizontal { menu.addItem(.separator()) }
            for kind in TrueTypeHint.Kind.allCases {
                let axis = horizontal ? "Y" : "X"
                add("\(kind.label) · \(axis)", .add(kind, horizontal: horizontal), kind.help)
            }
        }
        menu.addItem(.separator())
        for horizontal in [true, false] {
            let parent = NSMenuItem(title: horizontal ? "Arredondamento · Y" : "Arredondamento · X",
                                    action: nil, keyEquivalent: "")
            let choices = NSMenu(title: parent.title)
            parent.submenu = choices
            for (mode, title) in [(TrueTypeHint.Rounding.grid, "Pixel mais próximo"), (.up, "Para cima"),
                                  (.down, "Para baixo"), (.off, "Sem arredondamento")] {
                let entry = NSMenuItem(title: title, action: #selector(MainWindowController.trueTypeHintAction(_:)),
                                       keyEquivalent: "")
                entry.representedObject = Self.rounding(mode, horizontal: horizontal)
                choices.addItem(entry)
            }
            menu.addItem(parent)
        }
        if let layer, selection.count == 1 {
            var separator = true
            for (index, hint) in layer.trueTypeHints {
                let move = Self.move(index: index, hint: hint)
                var copy = layer
                guard move.apply(to: &copy, selection: selection) else { continue }
                if separator { menu.addItem(.separator()); separator = false }
                let axis = hint.horizontal ? "Y" : "X"
                let point = hint.target ?? hint.origin
                add("Mover \(hint.kind.label) · \(axis) de \(point.path + 1).\(point.node + 1) para cá", move,
                    "Transfere o destino da instrução para o nó selecionado.")
            }
        }
        menu.addItem(.separator())
        add("Remover da seleção", .remove, "Remove as instruções TrueType ligadas aos nós selecionados.")
        return item
    }
}

extension MainWindowController {
    func layerAfterHintCommand(_ item: NSMenuItem) -> Layer? {
        guard mode == .edit, !session.editingBackground, editor.tool != .text,
              let command = item.representedObject as? TrueTypeHintCommand,
              var layer = session.currentLayer else { return nil }
        if case .rounding(let mode, let horizontal) = command {
            let modes = layer.trueTypeHints.compactMap { index, hint -> TrueTypeHint.Rounding? in
                let point = hint.target ?? hint.origin
                guard hint.horizontal == horizontal, session.selection.contains(NodeRef(path: point.path, node: point.node))
                else { return nil }
                return layer.trueTypeRounding(at: index)
            }
            item.state = modes.contains(mode) ? (modes.allSatisfy { $0 == mode } ? .on : .mixed) : .off
        }
        return command.apply(to: &layer, selection: session.selection) ? layer : nil
    }

    @objc func trueTypeHintAction(_ item: NSMenuItem) {
        guard let layer = layerAfterHintCommand(item) else { return NSSound.beep() }
        session.mutateCurrentLayer { $0 = layer }
        editor.showHints = true
    }
}

extension EditorView {
    func drawTrueTypeHints(_ layer: Layer) {
        func position(_ ref: NodeIndex) -> CGPoint {
            let p = layer.paths[ref.path].nodes[ref.node]
            return toView(CGPoint(x: p.x, y: p.y))
        }
        for (_, hint) in layer.trueTypeHints {
            let start = position(hint.origin)
            let end = hint.target.map(position) ?? start
            let color = hint.horizontal ? Tokens.amber : Tokens.teal
            color.setStroke()
            color.setFill()
            let line = NSBezierPath()
            line.lineWidth = 1.5
            line.move(to: start)
            line.line(to: end)
            if let other = hint.other { line.line(to: position(other)) }
            if hint.kind == .shift { line.setLineDash([4, 3], count: 2, phase: 0) }
            line.stroke()
            NSBezierPath(ovalIn: NSRect(x: end.x - 6, y: end.y - 6, width: 12, height: 12)).stroke()
            let label = "\(hint.kind.label) \(hint.horizontal ? "Y" : "X")"
            (label as NSString).draw(at: CGPoint(x: end.x + 8, y: end.y + (hint.horizontal ? 6 : -18)),
                                     withAttributes: [.font: NSFont.systemFont(ofSize: 10, weight: .semibold),
                                                      .foregroundColor: color])
        }
    }
}
