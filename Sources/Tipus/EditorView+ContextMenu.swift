import AppKit
import TipusCore

extension EditorView {
    /// Right click (or ⌃ click) in the editor: the commands that fit what is
    /// under the pointer and selected. Items go up the responder chain to the
    /// window controller, like the menu bar's.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard tool != .text, let layer = session.currentLayer else { return nil }
        if tool == .instructor, !session.editingBackground, !session.selection.isEmpty {
            return TrueTypeHintCommand.menuItem(layer: layer, selection: session.selection).submenu
        }
        let point = convert(event.locationInWindow, from: nil)
        let fontPoint = toFont(point)
        // A right click on something unselected selects it first.
        if session.selection.isEmpty && session.selectedComponents.isEmpty && session.selectedAnchors.isEmpty,
           let component = hitComponent(at: fontPoint) {
            session.selectedComponents = [component]
            needsDisplay = true
        }
        let menu = NSMenu(title: "Editor")
        // The anchor under the pointer.
        if let anchor = layer.anchors.indices.first(where: {
            let p = toView(CGPoint(x: layer.anchors[$0].x, y: layer.anchors[$0].y))
            return hypot(p.x - point.x, p.y - point.y) <= 8
        }) {
            let rename = NSMenuItem(title: "Renomear âncora “\(layer.anchors[anchor].name)”…", action: #selector(renameAnchorItem(_:)), keyEquivalent: "")
            rename.target = self
            rename.tag = anchor
            let delete = NSMenuItem(title: "Apagar âncora", action: #selector(deleteAnchorItem(_:)), keyEquivalent: "")
            delete.target = self
            delete.tag = anchor
            menu.addItem(rename)
            menu.addItem(delete)
            menu.addItem(.separator())
        }
        // A local guide under the pointer (locked ones too).
        if let guide = layer.guides.indices.min(by: {
            layer.guides[$0].distance(toX: Double(fontPoint.x), y: Double(fontPoint.y))
                < layer.guides[$1].distance(toX: Double(fontPoint.x), y: Double(fontPoint.y))
        }), layer.guides[guide].distance(toX: Double(fontPoint.x), y: Double(fontPoint.y)) * Double(scale) <= 4 {
            let lock = NSMenuItem(title: layer.guides[guide].locked ? "Destravar guia" : "Travar guia",
                                  action: #selector(toggleGuideLock(_:)), keyEquivalent: "")
            lock.target = self
            lock.tag = guide
            let delete = NSMenuItem(title: "Apagar guia", action: #selector(deleteGuide(_:)), keyEquivalent: "")
            delete.target = self
            delete.tag = guide
            let global = NSMenuItem(title: "Tornar guia global", action: #selector(makeGuideGlobalItem(_:)), keyEquivalent: "")
            global.target = self
            global.tag = guide
            menu.addItem(lock)
            menu.addItem(global)
            menu.addItem(delete)
            menu.addItem(.separator())
        } else if let m = session.font.masters.firstIndex(where: { $0.id == session.currentMasterID }),
                  let guide = session.font.masters[m].guides.indices.first(where: {
                      session.font.masters[m].guides[$0].distance(toX: Double(fontPoint.x), y: Double(fontPoint.y)) * Double(scale) <= 4
                  }) {
            // A global guide of the master under the pointer.
            let local = NSMenuItem(title: "Tornar guia local", action: #selector(makeGuideLocalItem(_:)), keyEquivalent: "")
            local.target = self
            local.tag = guide
            let delete = NSMenuItem(title: "Apagar guia global", action: #selector(deleteGlobalGuideItem(_:)), keyEquivalent: "")
            delete.target = self
            delete.tag = guide
            menu.addItem(local)
            menu.addItem(delete)
            menu.addItem(.separator())
        }
        func item(_ title: String, _ action: String) {
            menu.addItem(NSMenuItem(title: title, action: NSSelectorFromString(action), keyEquivalent: ""))
        }
        let nodes = session.selection.filter { layer.paths.indices.contains($0.path) && layer.paths[$0.path].nodes.indices.contains($0.node) }
        let onCurve = nodes.filter { layer.paths[$0.path].nodes[$0.node].type.isOnCurve }
        let components = session.selectedComponents.filter(layer.components.indices.contains)
        if !components.isEmpty {
            if components.count == 1, let i = components.first {
                item("Abrir “\(layer.components[i].ref)”", "openComponentBaseAction:")
            }
            let anyOff = components.contains { !layer.components[$0].automaticAlignment }
            item(anyOff ? "Ligar alinhamento automático" : "Desligar alinhamento automático", "toggleComponentAlignmentAction:")
            item("Decompor componentes", "decomposeComponentsAction:")
        }
        if onCurve.count == 1, let ref = onCurve.first, layer.paths[ref.path].closed {
            item("Tornar primeiro nó", "makeNodeFirstAction:")
        }
        if !onCurve.isEmpty {
            let allSmooth = onCurve.allSatisfy { layer.paths[$0.path].nodes[$0.node].smooth }
            let smooth = NSMenuItem(title: allSmooth ? "Tornar canto" : "Tornar suave", action: #selector(toggleSmoothItem(_:)),
                                    keyEquivalent: "")
            smooth.target = self
            smooth.tag = allSmooth ? 0 : 1
            menu.addItem(smooth)
        }
        if !onCurve.isEmpty {
            item("Abrir canto", "openCorners:")
            item("Adicionar corner component…", "addCornerComponentAction:")
        }
        if onCurve.contains(where: { layer.cornerComponentScale(path: $0.path, node: $0.node) != nil }) {
            item("Espelhar corner na horizontal", "flipCornerHorizontallyAction:")
            item("Espelhar corner na vertical", "flipCornerVerticallyAction:")
            item("Escala do corner…", "cornerScaleAction:")
        }
        if nodes.count == 2 || nodes.count == 1 {
            item("Adicionar hint horizontal", "addHorizontalHintAction:")
        }
        if nodes.count == 2 { item("Adicionar hint vertical", "addVerticalHintAction:") }
        if !onCurve.isEmpty, !session.editingBackground {
            menu.addItem(TrueTypeHintCommand.menuItem(layer: layer, selection: session.selection))
        }
        if !nodes.isEmpty {
            item("Inverter direção", "reversePaths:")
        }
        if menu.numberOfItems > 0, menu.items.last?.isSeparatorItem == false { menu.addItem(.separator()) }
        item("Adicionar âncora…", "addAnchorAction:")
        item("Adicionar guia", "addGuideAction:")
        item("Adicionar componente…", "addComponentAction:")
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Recortar", action: #selector(NSText.cut(_:)), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Copiar", action: #selector(NSText.copy(_:)), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Colar", action: #selector(NSText.paste(_:)), keyEquivalent: ""))
        return menu
    }

    @objc func toggleGuideLock(_ sender: NSMenuItem) {
        guard let layer = session.currentLayer, layer.guides.indices.contains(sender.tag) else { return }
        let locked = !layer.guides[sender.tag].locked
        session.mutateCurrentLayer { $0.setGuidesLocked([sender.tag], locked: locked) }
        session.selectedGuides.remove(sender.tag)
        needsDisplay = true
    }

    @objc func deleteGuide(_ sender: NSMenuItem) {
        session.mutateCurrentLayer { $0.removeGuides([sender.tag]) }
        session.selectedGuides.removeAll()
        needsDisplay = true
    }

    @objc func renameAnchorItem(_ sender: NSMenuItem) { onRenameAnchor?(sender.tag) }

    @objc func deleteAnchorItem(_ sender: NSMenuItem) {
        session.mutateCurrentLayer { $0.removeAnchors([sender.tag]) }
        session.selectedAnchors.removeAll()
        needsDisplay = true
    }

    /// Selected on-curve nodes become smooth (tag 1) or corners (tag 0).
    @objc func toggleSmoothItem(_ sender: NSMenuItem) {
        setSelectedNodesSmooth(sender.tag == 1)
    }

    @objc func makeGuideGlobalItem(_ sender: NSMenuItem) {
        guard let l = session.currentLayerIndex else { return }
        let g = session.currentGlyphIndex
        session.mutate { $0.makeGuideGlobal(glyph: g, layer: l, guide: sender.tag) }
        session.selectedGuides.removeAll()
        needsDisplay = true
    }

    @objc func makeGuideLocalItem(_ sender: NSMenuItem) {
        guard let l = session.currentLayerIndex,
              let m = session.font.masters.firstIndex(where: { $0.id == session.currentMasterID }) else { return }
        let g = session.currentGlyphIndex
        session.mutate { $0.makeGuideLocal(master: m, guide: sender.tag, glyph: g, layer: l) }
        needsDisplay = true
    }

    @objc func deleteGlobalGuideItem(_ sender: NSMenuItem) {
        guard let m = session.font.masters.firstIndex(where: { $0.id == session.currentMasterID }) else { return }
        session.mutate { $0.removeGlobalGuide(master: m, guide: sender.tag) }
        needsDisplay = true
    }
}
