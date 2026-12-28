import Foundation

/// Building composite glyphs from components: accented letters from their
/// Unicode decomposition (marks attached by anchors) and ligatures from the
/// parts of their names.
extension FontDocument {

    /// Component glyph names for a glyph name, using the font's glyphs: nil when
    /// the name has no recipe, `missing` lists parts the font lacks.
    public func compositeRecipe(for name: String) -> (parts: [String], missing: [String])? {
        let pieces = name.split(separator: ".", maxSplits: 1).map(String.init)
        guard let base = pieces.first else { return nil }
        let suffix = pieces.count > 1 ? "." + pieces[1] : ""
        /// A part with the glyph's suffix when the font has that variant.
        func withSuffix(_ part: String) -> String {
            !suffix.isEmpty && glyph(named: part + suffix) != nil ? part + suffix : part
        }

        let ligatureParts = base.split(separator: "_").map(String.init)
        if ligatureParts.count > 1, !base.hasPrefix("_") {
            let parts = ligatureParts.map(withSuffix)
            return (parts, parts.filter { glyph(named: $0) == nil })
        }

        guard let code = GlyphData.unicode(forName: base) else { return nil }
        var codes = [code]
        // Full canonical decomposition, base first.
        while let first = codes.first, case let d = GlyphData.decomposition(of: first), !d.isEmpty {
            codes = d + codes.dropFirst()
        }
        guard codes.count > 1 else { return nil }
        let baseIsUpper = GlyphData.properties(of: codes[0])?.generalCategory == "Lu"
        var parts = codes.map { GlyphData.name(for: $0) }
        // Top marks sit on the dotless forms of i and j, when the font has them.
        let topMarks: Set<UInt32> = [0x0300, 0x0301, 0x0302, 0x0303, 0x0304, 0x0306, 0x0307, 0x0308,
                                     0x0309, 0x030A, 0x030B, 0x030C, 0x030F, 0x0311]
        if codes.dropFirst().contains(where: topMarks.contains) {
            if parts[0] == "i", glyph(named: "dotlessi") != nil { parts[0] = "dotlessi" }
            if parts[0] == "j", glyph(named: "uni0237") != nil { parts[0] = "uni0237" }
        }
        for i in parts.indices.dropFirst() where baseIsUpper && glyph(named: parts[i] + ".case") != nil {
            parts[i] += ".case"
        }
        parts = parts.map(withSuffix)
        return (parts, parts.filter { glyph(named: $0) == nil })
    }

    /// Replaces a glyph's master layers with components from its recipe,
    /// placing marks on anchors. Returns problems (missing parts, marks without
    /// a matching anchor); creates the glyph when it does not exist.
    @discardableResult
    public mutating func makeComposite(named name: String) -> [String] {
        guard let recipe = compositeRecipe(for: name) else { return ["\(name): sem receita de composto"] }
        guard recipe.missing.isEmpty else {
            return ["\(name): faltam \(recipe.missing.joined(separator: ", "))"]
        }
        let isLigature = name.split(separator: ".").first?.contains("_") ?? false
        return buildComposite(named: name, parts: recipe.parts, useAdvances: isLigature)
    }

    private mutating func buildComposite(named name: String, parts: [String], useAdvances: Bool) -> [String] {
        var problems: [String] = []
        var glyph = self.glyph(named: name)
            ?? Glyph(name: name, unicode: name.contains(".") ? nil : GlyphData.unicode(forName: name))
        for master in masters {
            var layer = glyph.layers.first { $0.layerId == master.id } ?? Layer(layerId: master.id)
            layer.paths = []
            layer.components = []
            layer.anchors = []
            var x = 0.0
            var attach: [String: Anchor] = [:]
            for (i, part) in parts.enumerated() {
                guard let partGlyph = self.glyph(named: part),
                      let partLayer = partGlyph.layers.first(where: { $0.layerId == master.id }) else { continue }
                var dx = 0.0, dy = 0.0
                if useAdvances {
                    dx = x
                    x += partLayer.width
                } else if i == 0 {
                    layer.width = partLayer.width
                    for a in propagatedAnchors(of: partGlyph, layer: partLayer) { attach[a.name] = a }
                } else {
                    let marks = propagatedAnchors(of: partGlyph, layer: partLayer)
                    if let mark = marks.first(where: { $0.name.hasPrefix("_") && attach[String($0.name.dropFirst())] != nil }),
                       let target = attach[String(mark.name.dropFirst())] {
                        dx = target.x - mark.x
                        dy = target.y - mark.y
                    } else {
                        dx = (layer.width - partLayer.width) / 2
                        problems.append("\(name) (\(master.name)): \(part) sem âncora correspondente")
                    }
                    // Stacking: the mark's own anchors take over (top on top of top).
                    for a in marks where !a.name.hasPrefix("_") {
                        attach[a.name] = Anchor(name: a.name, x: a.x + dx, y: a.y + dy)
                    }
                }
                layer.components.append(Component(ref: part, transform: [1, 0, 0, 1, dx, dy]))
            }
            if useAdvances {
                layer.width = x
                alignComponents(in: &layer)
            }
            if let index = glyph.layers.firstIndex(where: { $0.layerId == master.id }) {
                glyph.layers[index] = layer
            } else {
                glyph.layers.append(layer)
            }
        }
        if let index = glyphIndex(named: name) {
            glyphs[index] = glyph
        } else {
            glyphs.append(glyph)
        }
        return problems
    }

    /// Adds glyphs by name (or single characters), building composites when the
    /// parts exist. Existing names are skipped. Returns what happened.
    public mutating func addGlyphs(_ tokens: [String]) -> (added: [String], composites: [String], skipped: [String], problems: [String]) {
        var added: [String] = [], composites: [String] = [], skipped: [String] = [], problems: [String] = []
        for token in tokens.flatMap(Self.expandRange) where !token.isEmpty {
            if token != "=", token.contains("=") {
                let sides = token.components(separatedBy: "=")
                guard sides.count == 2, !sides[1].isEmpty, !sides[1].contains("+") else {
                    problems.append("Receita inválida: " + token)
                    continue
                }
                let name = sides[1]
                let parts = sides[0].components(separatedBy: "+")
                guard !parts.contains("") else {
                    problems.append("Receita inválida: " + token)
                    continue
                }
                if glyph(named: name) != nil { skipped.append(name); continue }
                let missing = parts.filter { glyph(named: $0) == nil }
                guard missing.isEmpty else {
                    problems.append("\(name): faltam \(missing.joined(separator: ", "))")
                    continue
                }
                // An explicit recipe must be complete in every master before
                // adding its target to the document.
                if let master = masters.first(where: { master in
                    parts.contains { glyph(named: $0)?.layers.contains { $0.layerId == master.id } != true }
                }) {
                    problems.append("\(name): faltam camadas de componente no master \(master.name)")
                    continue
                }
                problems += buildComposite(named: name, parts: parts, useAdvances: true)
                composites.append(name)
                added.append(name)
                continue
            }
            // One character stands for itself (A → A, 1 → one, Ä → Adieresis); longer tokens are names.
            let name = token.unicodeScalars.count == 1 ? GlyphData.name(for: token.unicodeScalars.first!.value) : token
            guard glyph(named: name) == nil, !added.contains(name) else { skipped.append(name); continue }
            if let recipe = compositeRecipe(for: name), recipe.missing.isEmpty {
                problems += makeComposite(named: name)
                composites.append(name)
            } else {
                var glyph = Glyph(name: name, unicode: name.contains(".") ? nil : GlyphData.unicode(forName: name))
                for master in masters { glyph.layers.append(Layer(layerId: master.id, width: 600)) }
                glyphs.append(glyph)
            }
            added.append(name)
        }
        return (added, composites, skipped, problems)
    }

    /// "uni0410:uni0413" → uni0410 uni0411 uni0412 uni0413 (names of the code points).
    static func expandRange(_ token: String) -> [String] {
        let ends = token.split(separator: ":").map(String.init)
        guard ends.count == 2, let a = GlyphData.unicode(forName: ends[0]), let b = GlyphData.unicode(forName: ends[1]),
              a <= b, b - a < 2000 else { return [token] }
        return (a...b).map { GlyphData.name(for: $0) }
    }
}
