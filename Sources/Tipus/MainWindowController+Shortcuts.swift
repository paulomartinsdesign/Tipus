import AppKit
import TipusCore

private struct GlyphClipboard: Codable {
    static let type = NSPasteboard.PasteboardType("org.tipus.editor.glyphs")
    static let legacyType = NSPasteboard.PasteboardType("org.glyphsstudio.glyphs")
    let glyphs: [Glyph]
    let masters: [String]
}

extension MainWindowController {
    func selectMaster(number: Int) {
        guard session.font.masters.indices.contains(number - 1) else { return NSSound.beep() }
        session.selectMaster(id: session.font.masters[number - 1].id)
        refreshLists()
        rebuildTabs()
        editor.glyphDidChange()
    }

    func newTextTab() {
        guard session.currentGlyph != nil else { return NSSound.beep() }
        openTextInNewTab("")
    }

    func newEmptyGlyph() {
        let base = "novoGlifo"
        let name = session.font.glyph(named: base) == nil ? base : session.font.duplicateName(for: base)
        generateGlyphs(name)
        if mode == .font {
            window?.makeFirstResponder(overview)
            overview.beginRename()
        }
    }

    func openSelectedGlyphs() {
        guard mode == .font else { return }
        let names = overview.selectedGlyphs.map { session.font.glyphs[$0].name }
        guard !names.isEmpty else { return NSSound.beep() }
        openTextInNewTab(names.map { "/" + $0 }.joined())
    }

    func renameGridGlyph(_ index: Int, name: String) {
        guard session.font.glyphs.indices.contains(index) else { return }
        var updated = session.font
        let old = updated.glyphs[index].name
        guard old != name else { return }
        do { try updated.renameGlyph(at: index, to: name) }
        catch { return showError(error.localizedDescription) }
        editTexts = editTexts.map { text in
            let names = session.font.editNames(inText: text)
            guard names.contains(old) else { return text }
            return updated.editText(forNames: names.map { $0 == old ? name : $0 })
        }
        session.mutate { $0 = updated }
        rebuildTabs()
    }

    private func revealGridCopies(_ names: [String]) {
        let indexes = names.compactMap { session.font.glyphIndex(named: $0) }
        if indexes.contains(where: { !filter.matches(session.font.glyphs[$0]) }) {
            filter = GlyphFilter()
            refreshLists()
        }
        overview.setSelection(Set(indexes), primary: indexes.last)
        overview.revealSelection()
        window?.makeFirstResponder(overview)
    }

    func duplicateGridGlyphs() {
        let indexes = overview.selectedGlyphs
        guard !indexes.isEmpty else { return NSSound.beep() }
        var names = [String]()
        session.mutate { font in
            // Insert back to front so the original indices stay valid.
            for index in indexes.sorted(by: >) {
                let copy = font.duplicateGlyph(at: index)
                names.append(font.glyphs[copy].name)
            }
        }
        revealGridCopies(names.reversed())
    }

    func cutGridGlyphs(to board: NSPasteboard) {
        let selection = overview.selectedGlyphs
        if copyGridGlyphs(to: board) { removeGlyphs(at: selection) }
    }

    @discardableResult
    func copyGridGlyphs(to board: NSPasteboard) -> Bool {
        let glyphs = overview.selectedGlyphs.map { session.font.glyphs[$0] }
        let clip = GlyphClipboard(glyphs: glyphs, masters: session.font.masters.map(\.id))
        guard !glyphs.isEmpty, let bytes = try? JSONEncoder().encode(clip) else {
            NSSound.beep()
            return false
        }
        board.clearContents()
        guard board.setData(bytes, forType: GlyphClipboard.type) else { return false }
        board.setString(glyphs.map(\.name).joined(separator: " "), forType: .string)
        return true
    }

    func pasteGridGlyphs(from board: NSPasteboard) {
        // A single selected cell is an unambiguous target for external artwork.
        if board.availableType(from: [GlyphClipboard.type, GlyphClipboard.legacyType]) == nil,
           overview.selectedGlyphs.count == 1, let index = overview.selectedGlyphs.first,
           session.font.glyphs.indices.contains(index), let clip = VectorPaste.external(from: board) {
            openGlyphInEditor(index)
            guard session.currentGlyphIndex == index else { return NSSound.beep() }
            editor.insertShapes(clip, external: true)
            return
        }
        guard let data = board.data(forType: GlyphClipboard.type) ?? board.data(forType: GlyphClipboard.legacyType),
              let clip = try? JSONDecoder().decode(GlyphClipboard.self, from: data),
              !clip.glyphs.isEmpty else { return NSSound.beep() }
        var font = session.font
        let ids = font.masters.map(\.id)
        guard Set(ids) == Set(clip.masters) || ids.count == clip.masters.count && Set(clip.masters).isDisjoint(with: ids)
        else { return showError("As mestras das duas fontes não correspondem.") }
        var names: [String] = []
        var codes = Set(font.glyphs.flatMap(\.unicodes))
        for var glyph in clip.glyphs {
            if font.glyph(named: glyph.name) != nil {
                glyph.name = font.duplicateName(for: glyph.name)
                glyph.unicodes = []
            }
            glyph.unicodes = glyph.unicodes.filter { codes.insert($0).inserted }
            if Set(ids) != Set(clip.masters) {
                for i in glyph.layers.indices {
                    if let id = glyph.layers[i].associatedMasterId, let n = clip.masters.firstIndex(of: id) {
                        glyph.layers[i].associatedMasterId = ids[n]
                    } else if let n = clip.masters.firstIndex(of: glyph.layers[i].layerId) {
                        glyph.layers[i].layerId = ids[n]
                    }
                }
            }
            font.glyphs.append(glyph)
            names.append(glyph.name)
        }
        session.mutate { $0 = font }
        revealGridCopies(names)
    }

    func applyToMasters(_ edit: (inout Layer) -> Void) {
        let indices = mode == .edit ? [session.currentGlyphIndex] : overview.selectedGlyphs
        guard !indices.isEmpty, indices.allSatisfy(session.font.glyphs.indices.contains),
              !session.editingBackground else { return NSSound.beep() }
        session.mutate { font in
            let ids = Set(font.masters.map(\.id))
            for i in indices {
                for j in font.glyphs[i].layers.indices where ids.contains(font.glyphs[i].layers[j].layerId) {
                    edit(&font.glyphs[i].layers[j])
                }
            }
        }
        session.selection.removeAll()
        session.selectedComponents.removeAll()
        session.selectedAnchors.removeAll()
    }

    func componentFromSelection() {
        guard mode == .edit, !session.editingBackground, !session.selection.isEmpty || !session.selectedComponents.isEmpty,
              let glyph = session.currentGlyph else { return NSSound.beep() }
        let field = NSTextField(string: session.font.duplicateName(for: "_parte." + glyph.name))
        guard runForm(title: "Componente a partir da seleção",
                      message: "Move os contornos e componentes selecionados da camada atual para um novo glifo.",
                      rows: [("Nome", field)]) else { return }
        if !extractComponent(named: field.stringValue) { showError("Escolha um nome de glifo novo e válido.") }
    }

    @discardableResult
    func extractComponent(named label: String) -> Bool {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let paths = Set(session.selection.map(\.path)), components = session.selectedComponents
        guard !name.isEmpty, !name.contains(where: { $0.isWhitespace || $0 == "/" || $0 == "=" }),
              session.font.glyph(named: name) == nil, !session.editingBackground,
              let li = session.currentLayerIndex, var layer = session.currentLayer,
              !paths.isEmpty || !components.isEmpty else { return false }
        let clip = layer.clip(pathsWithSelection: paths, components: components, anchors: [])
        guard !clip.isEmpty else { return false }
        let current = session.currentGlyphIndex
        let master = session.currentMasterID
        let layers = session.font.masters.map { m -> Layer in
            var part = Layer(layerId: m.id, width: layer.width)
            if m.id == master { part.paste(clip) }
            return part
        }
        layer.removePaths(paths)
        layer.removeComponents(components)
        layer.paste(LayerClip(components: [Component(ref: name)]))
        session.mutate { font in
            font.glyphs.append(Glyph(name: name, export: !name.hasPrefix("_"), layers: layers))
            font.glyphs[current].layers[li] = layer
        }
        session.selection.removeAll()
        session.selectedComponents = [layer.components.count - 1]
        editor.needsDisplay = true
        return true
    }
}
