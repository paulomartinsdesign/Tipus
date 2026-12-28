import AppKit
import TipusCore

private final class LayerCommand: NSMenuItem {
    var run: (() -> Void)?
    @objc func performCommand() { run?() }
}

extension MainWindowController {
    /// Menu commands act on the row that was clicked. Opening a menu alone
    /// never changes the active drawing or the undo history.
    func layerMenu(for id: String) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let font = session.font
        let layer = session.currentGlyph?.layers.first { $0.layerId == id }
        let masterID = layer?.associatedMasterId ?? id
        let isMaster = font.masters.contains { $0.id == id }
        let editable = layer != nil && !session.editingBackground && !font.isReadOnlyFormat
        let intermediate = layer.flatMap { font.braceLocation(of: $0) } != nil
        let alternate = layer.flatMap { font.bracketRules(of: $0) } != nil
        let paint = layer?.isPaintLayer == true
        let palette = layer?.colorPaletteIndex(formatVersion: font.sourceFormatVersion) != nil
        let backup = !isMaster && !intermediate && !alternate && !paint && !palette

        @discardableResult
        func add(_ title: String, to parent: NSMenu = menu, enabled: Bool = true,
                 _ run: @escaping (MainWindowController) throws -> Void) -> NSMenuItem {
            let item = LayerCommand(title: title, action: #selector(LayerCommand.performCommand), keyEquivalent: "")
            item.isEnabled = enabled
            item.target = item
            item.run = { [weak self] in
                guard let self else { return }
                do { try run(self) } catch { self.showError(error.localizedDescription) }
            }
            parent.addItem(item)
            return item
        }

        if isMaster || backup || paint {
            add(isMaster ? "Renomear ou editar mestra…" : "Renomear camada…", enabled: !font.isReadOnlyFormat) {
                $0.editLayerName(id)
            }
        }
        if isMaster {
            add("Duplicar mestra…", enabled: !font.isReadOnlyFormat) { $0.masterForm(id, duplicate: true) }
        }
        add("Criar cópia de segurança", enabled: editable) { $0.session.backupLayer(id) }
        if backup {
            add("Usar como mestra", enabled: editable) {
                $0.session.useBackup(id)
            }
        }
        menu.addItem(.separator())
        if isMaster || intermediate {
            let sources = session.currentGlyph.map { font.sources(of: $0) } ?? []
            let hasDrawing = sources.contains { $0.layer.hasDrawing }
            let ready = editable && !font.axes.isEmpty && sources.filter {
                $0.layer.layerId != id && (!hasDrawing || $0.layer.hasDrawing)
            }.count >= 2
            for metrics in [false, true] {
                let item = add(metrics ? "Reinterpolar métricas" : "Reinterpolar", enabled: ready) {
                    try $0.session.reinterpolate(id, metricsOnly: metrics)
                }
                item.toolTip = !ready ? "Requer duas outras camadas de origem e um eixo." :
                    (metrics ? "Atualizar as margens preservando a forma." : "Recalcular o desenho e a largura a partir das outras camadas.")
            }
            if !ready && editable {
                add("Requer duas outras origens", enabled: false) { _ in }
            }
            menu.addItem(.separator())
        }
        if paint {
            add("Editar preenchimento…", enabled: editable) {
                $0.selectPaletteLayer(id)
                $0.editColorFill(nil)
            }
        }

        let types = NSMenu(title: "Nova camada")
        types.autoenablesItems = false
        add("Intermediária…", to: types, enabled: !font.axes.isEmpty) {
            $0.selectPaletteLayer(masterID)
            $0.addBraceLayer(nil)
        }
        add("Alternativa…", to: types, enabled: !font.axes.isEmpty) {
            $0.selectPaletteLayer(masterID)
            $0.addBracketLayer(nil)
        }
        add("Cor", to: types) {
            $0.selectPaletteLayer(masterID)
            $0.addColorLayer(nil)
        }
        let entries = NSMenu(title: "Paleta de cor")
        entries.autoenablesItems = false
        let colors = font.colorPalettes.first ?? []
        for index in colors.indices {
            let item = add("Cor \(index + 1)", to: entries) {
                try $0.session.addPaletteLayer(masterID: masterID, palette: index)
            }
            let c = colors[index]
            item.image = Self.referenceSwatch(NSColor(srgbRed: CGFloat(c.red) / 255, green: CGFloat(c.green) / 255,
                                                      blue: CGFloat(c.blue) / 255, alpha: CGFloat(c.alpha) / 255))
        }
        add("Cor do texto", to: entries) { try $0.session.addPaletteLayer(masterID: masterID, palette: 0xFFFF) }
        add("Paleta de cor", to: types) { _ in }.submenu = entries
        add("Nova camada", enabled: editable) { _ in }.submenu = types

        let tints = NSMenu(title: "Cor da referência")
        let choices: [(String, NSColor)] = [("Azul", .systemBlue), ("Verde", .systemGreen), ("Laranja", .systemOrange),
                                            ("Violeta", .systemPurple), ("Rosa", .systemPink), ("Cinza", .systemGray)]
        for (label, tint) in choices {
            let item = add(label, to: tints) {
                $0.session.layerReferences.colors[id] = tint
                $0.session.layerReferences.setVisible(true, layer: id, in: $0.session.font)
                $0.inspector.updateLayerSelection()
                $0.editor.needsDisplay = true
            }
            item.image = Self.referenceSwatch(tint)
            item.state = session.layerReferences.color(for: id) == tint ? .on : .off
        }
        add("Cor da referência") { _ in }.submenu = tints
        if !isMaster {
            menu.addItem(.separator())
            add("Excluir camada", enabled: editable) {
                $0.selectPaletteLayer(id)
                $0.deleteSpecialLayer(nil)
            }
        }
        return menu
    }

    private static func referenceSwatch(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
    }
}
