import AppKit
import TipusCore

extension MainWindowController {

    // MARK: - Smart components

    /// Smart glyph settings: the glyph's axes (name and range) and the pole each
    /// layer sits on. An axis with an empty name is removed.
    @objc func smartGlyphSettings(_ sender: Any?) {
        guard let glyph = session.currentGlyph else { return }
        let axes = glyph.smartAxes
        var axisFields: [(NSTextField, NSTextField, NSTextField)] = []
        var rows: [(String, NSView)] = []
        for (i, axis) in (axes.map(Optional.some) + [nil]).enumerated() {
            let name = NSTextField(string: axis?.name ?? "")
            name.placeholderString = i == axes.count ? "novo eixo" : ""
            let bottom = NSTextField(string: axis.map { formatNumber($0.bottom) } ?? "0")
            let top = NSTextField(string: axis.map { formatNumber($0.top) } ?? "100")
            name.widthAnchor.constraint(equalToConstant: 120).isActive = true
            for f in [bottom, top] { f.widthAnchor.constraint(equalToConstant: 56).isActive = true }
            axisFields.append((name, bottom, top))
            rows.append(("Eixo \(i + 1)", Self.row([name, NSTextField(labelWithString: "de"), bottom,
                                                    NSTextField(labelWithString: "a"), top])))
        }
        var poleMenus: [(layerID: String, menus: [NSPopUpButton])] = []
        if !axes.isEmpty {
            rows.append(("", NSTextField(labelWithString: "Polo de cada layer em cada eixo:")))
            for layer in glyph.layers {
                let selection = layer.partSelection
                let menus = axes.map { axis -> NSPopUpButton in
                    let menu = NSPopUpButton(frame: .zero, pullsDown: false)
                    menu.addItems(withTitles: ["\(axis.name): —", "\(axis.name): mín", "\(axis.name): máx"])
                    menu.selectItem(at: selection[axis.name] ?? 0)
                    return menu
                }
                poleMenus.append((layer.layerId, menus))
                rows.append((session.font.displayName(of: layer), Self.row(menus)))
            }
        }
        guard runForm(title: "Smart glyph \(glyph.name)",
                      message: "Eixos do smart glyph e o polo (mínimo ou máximo) em que cada layer fica. "
                        + "As layers nos polos de um master são interpoladas nos componentes que usam este glifo.",
                      rows: rows) else { return }

        var newAxes: [SmartAxis] = []
        var renamed: [String: String] = [:]
        for (i, (name, bottom, top)) in axisFields.enumerated() {
            let title = name.stringValue.trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty, !newAxes.contains(where: { $0.name == title }) else { continue }
            newAxes.append(SmartAxis(name: title, bottom: Self.number(bottom), top: Self.number(top)))
            if i < axes.count { renamed[axes[i].name] = title }
        }
        let index = session.currentGlyphIndex
        let oldName = glyph.name
        session.mutate { font in
            font.glyphs[index].setSmartAxes(newAxes)
            for (layerID, menus) in poleMenus {
                guard let li = font.glyphs[index].layers.firstIndex(where: { $0.layerId == layerID }) else { continue }
                var poles: [String: Int] = [:]
                for (axis, menu) in zip(axes, menus) where menu.indexOfSelectedItem > 0 {
                    if let name = renamed[axis.name] { poles[name] = menu.indexOfSelectedItem }
                }
                font.glyphs[index].layers[li].setPartSelection(poles)
            }
            // Components keep their values under the axes' new names.
            for g in font.glyphs.indices {
                for l in font.glyphs[g].layers.indices {
                    for c in font.glyphs[g].layers[l].components.indices
                    where font.glyphs[g].layers[l].components[c].ref == oldName {
                        let values = font.glyphs[g].layers[l].components[c].pieceValues
                        var component = font.glyphs[g].layers[l].components[c]
                        for (name, value) in values {
                            component.setPieceValue(nil, for: name)
                            if let new = renamed[name] { component.setPieceValue(value, for: new) }
                        }
                        font.glyphs[g].layers[l].components[c] = component
                    }
                }
            }
        }
    }

    /// The values of the current layer's smart components, with sliders that
    /// update the editor as they move. Cancel puts the old values back.
    @objc func smartComponentValues(_ sender: Any?) {
        guard let layer = session.currentLayer, let li = session.currentLayerIndex else { return }
        let indices = session.font.smartComponentIndices(in: layer)
        guard !indices.isEmpty else {
            return showError("A layer atual não tem smart components (componentes de glifos com eixos de smart glyph).")
        }
        let glyphIndex = session.currentGlyphIndex
        session.pushUndoSnapshot()
        var targets: [ClosureTarget] = []
        var rows: [(String, NSView)] = []
        for c in indices {
            let component = layer.components[c]
            guard let axes = session.font.glyph(named: component.ref)?.smartAxes else { continue }
            for axis in axes {
                let low = min(axis.bottom, axis.top), high = max(axis.bottom, axis.top)
                let value = component.pieceValues[axis.name] ?? axis.bottom
                let slider = NSSlider(value: value, minValue: low, maxValue: high, target: nil, action: nil)
                slider.widthAnchor.constraint(equalToConstant: 180).isActive = true
                let field = NSTextField(string: formatNumber(value))
                field.widthAnchor.constraint(equalToConstant: 56).isActive = true
                func apply(_ v: Double) {
                    session.font.glyphs[glyphIndex].layers[li].components[c].setPieceValue(v, for: axis.name)
                    session.notifyChange()
                }
                let fromSlider = ClosureTarget { [weak self] in
                    let v = slider.doubleValue.rounded()
                    field.stringValue = self?.formatNumber(v) ?? ""
                    apply(v)
                }
                let fromField = ClosureTarget {
                    let v = Self.number(field)
                    slider.doubleValue = v
                    apply(v)
                }
                slider.target = fromSlider
                slider.action = #selector(ClosureTarget.run(_:))
                field.target = fromField
                field.action = #selector(ClosureTarget.run(_:))
                targets += [fromSlider, fromField]
                rows.append(("\(component.ref) · \(axis.name)", Self.row([slider, field])))
            }
        }
        let ok = runForm(title: "Smart components",
                         message: "Valores nos eixos de cada smart component desta layer. O editor acompanha os controles.",
                         rows: rows)
        withExtendedLifetime(targets) {}
        if !ok { session.undo() }
    }

    private static func row(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = Tokens.space2
        return stack
    }

    private static func number(_ field: NSTextField) -> Double {
        Double(field.stringValue.replacingOccurrences(of: ",", with: ".")) ?? 0
    }
}
