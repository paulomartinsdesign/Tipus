import AppKit
import TipusCore

extension MainWindowController {

    // MARK: - Adding and composing glyphs

    @objc func addGlyphs(_ sender: Any?) {
        guard let window, window.attachedSheet == nil else { return }
        let sheet = GenerateGlyphsSheet()
        guard let panel = sheet.window else { return }
        window.beginSheet(panel) { [weak self, sheet] result in
            guard result == .OK else { return }
            self?.generateGlyphs(sheet.input.string)
        }
    }

    /// Reveal the result even when the previous search would hide it. Keep
    /// existing artwork and don't create an undo step for a repeated name.
    func generateGlyphs(_ text: String) {
        let tokens = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !tokens.isEmpty else { return }
        var updated = session.font
        let result = updated.addGlyphs(tokens)
        let target = (result.added.last ?? result.skipped.last).flatMap { updated.glyphIndex(named: $0) }
        let resetFilter = mode == .font && target.map { !filter.matches(updated.glyphs[$0]) } == true
        if resetFilter { filter = GlyphFilter() }
        if !result.added.isEmpty {
            session.mutate { $0 = updated }
        } else if resetFilter {
            refreshLists()
        }
        if let target {
            if mode == .font {
                session.selectGlyph(index: target)
                overview.revealSelection()
            } else {
                openGlyphInEditor(target)
            }
        }
        if !result.problems.isEmpty {
            showError(result.problems.prefix(20).joined(separator: "\n"))
        }
    }

    /// Rebuilds the current glyph from components (base and marks on anchors, or ligature parts).
    @objc func makeComposite(_ sender: Any?) {
        guard let glyph = session.currentGlyph else { return }
        guard let recipe = session.font.compositeRecipe(for: glyph.name) else {
            showError("“\(glyph.name)” não tem receita de composto (não decompõe em Unicode nem é ligatura).")
            return
        }
        guard recipe.missing.isEmpty else {
            showError("Faltam glifos para montar “\(glyph.name)”: \(recipe.missing.joined(separator: ", ")).")
            return
        }
        var problems: [String] = []
        session.mutate { problems = $0.makeComposite(named: glyph.name) }
        if !problems.isEmpty { showError(problems.joined(separator: "\n")) }
    }
}
