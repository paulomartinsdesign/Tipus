import Foundation

/// Anchor propagation: composites get the anchors of their components, as
/// Glyphs does when building mark/mkmk features. Behavior as documented by
/// glyphsLib and fontc (not copied code): components contribute their own
/// propagated anchors moved by the component transform; a later mark replaces
/// the base's anchor of the same name (stacking); "_" anchors only come from
/// the first component; ligatures number their anchors (top_1, top_2…); a
/// "*origin" anchor offsets the others.
extension FontDocument {

    /// Anchors of a layer including those inherited from its components.
    public func propagatedAnchors(of glyph: Glyph, layer: Layer) -> [Anchor] {
        var counts: [String: Int] = [:]
        return propagatedAnchors(of: glyph, layer: layer, depth: 0, baseCounts: &counts)
    }

    /// Every glyph's layers with their propagated anchors written in.
    public func withPropagatedAnchors() -> FontDocument {
        var font = self
        for g in glyphs.indices where glyphs[g].layers.contains(where: { !$0.components.isEmpty }) {
            for l in glyphs[g].layers.indices {
                font.glyphs[g].layers[l].anchors = propagatedAnchors(of: glyphs[g], layer: glyphs[g].layers[l])
            }
        }
        return font
    }

    private func propagatedAnchors(of glyph: Glyph, layer: Layer, depth: Int,
                                   baseCounts: inout [String: Int]) -> [Anchor] {
        let own = Self.originAdjusted(layer.anchors)
        guard !layer.components.isEmpty, depth < 8 else {
            baseCounts[glyph.name] = Self.baseCount(of: own, info: GlyphData.info(forName: glyph.name))
            return own
        }
        let info = GlyphData.info(forName: glyph.name)
        if info.category == "Mark" && !layer.anchors.isEmpty { return own }
        let isLigature = info.subCategory == "Ligature"
        var hasUnderscore = layer.anchors.contains { $0.name.hasPrefix("_") }
        var bases = 0
        var all: [String: Anchor] = [:]
        var order: [String] = []
        func put(_ anchor: Anchor) {
            if all[anchor.name] == nil { order.append(anchor.name) }
            all[anchor.name] = anchor
        }

        for (index, component) in layer.components.enumerated() {
            guard let ref = self.glyph(named: component.ref),
                  let refLayer = ref.layers.first(where: { $0.layerId == layer.layerId })
                      ?? ref.layers.first(where: { $0.layerId == (layer.associatedMasterId ?? layer.layerId) })
            else { continue }
            var anchors = propagatedAnchors(of: ref, layer: refLayer, depth: depth + 1, baseCounts: &baseCounts)
            if let smart = smartComponentAnchors(component, masterID: layer.associatedMasterId ?? layer.layerId) {
                anchors = smart
            }
            let componentBases = baseCounts[ref.name] ?? 0
            let isMark = GlyphData.info(forName: ref.name).category == "Mark"
                || anchors.contains { $0.name.hasPrefix("_") }
            // Only the last base can provide the outgoing component connection.
            if !isMark, all.removeValue(forKey: "#exit") != nil {
                order.removeAll { $0 == "#exit" }
            }
            let markLike = anchors.contains { $0.name.count >= 2 && $0.name.hasPrefix("_") }
                || anchors.contains { $0.name.hasPrefix("exit") }
            if !markLike {
                for name in order where name.hasPrefix("exit") { all[name] = nil }
                order.removeAll { $0.hasPrefix("exit") }
            }
            let t = component.transform.count == 6 ? component.transform : [1, 0, 0, 1, 0, 0]
            let (xscale, yscale) = Self.flips(t)
            for anchor in anchors {
                let underscore = anchor.name.hasPrefix("_")
                if (index > 0 || hasUnderscore) && underscore { continue }
                if index > 0 && anchor.name.hasPrefix("entry") { continue }
                var name = Self.renamed(anchor.name, xscale: xscale, yscale: yscale)
                let isJoin = name == "#entry" || name == "#exit"
                if isJoin && (isMark || (name == "#entry" && index > 0)) { continue }
                if isLigature && componentBases > 0 && !underscore && !isJoin
                    && !(name.hasPrefix("exit") || name.hasPrefix("entry")) {
                    name = Self.ligatureName(name, after: bases)
                }
                let p = component.apply(x: anchor.x, y: anchor.y)
                var moved = anchor
                moved.name = name
                moved.x = (p.x * 1e6).rounded() / 1e6
                moved.y = (p.y * 1e6).rounded() / 1e6
                put(moved)
                hasUnderscore = hasUnderscore || underscore
            }
            bases += componentBases
        }
        for anchor in own { put(anchor) }

        if layer.anchors.contains(where: { $0.name == "_bottom" }) { all["top"] = nil; all["_top"] = nil }
        if layer.anchors.contains(where: { $0.name == "_top" }) { all["bottom"] = nil; all["_bottom"] = nil }
        let result = order.compactMap { all[$0] }
        baseCounts[glyph.name] = max(bases, bases == 0 ? Self.baseCount(of: result, info: info) : 0)
        return result
    }

    /// How many base glyphs a glyph counts as in a ligature: 1 for a glyph with
    /// mark-attachment anchors and no "_" anchor, 0 otherwise (or the highest
    /// "name_N" index when it names them).
    private static func baseCount(of anchors: [Anchor], info: GlyphInfo) -> Int {
        let underscore = anchors.contains { $0.name.hasPrefix("_") }
        let markAnchor = anchors.contains { $0.name.first.map { $0.isLetter && $0.isASCII } ?? false }
        var fromNames = 0
        if info.subCategory != "Ligature" {
            for a in anchors where !a.name.hasPrefix("_") && a.name.contains("_")
                && !a.name.hasPrefix("exit") && !a.name.hasPrefix("entry") {
                let suffix = a.name[a.name.index(after: a.name.firstIndex(of: "_")!)...]
                fromNames = max(fromNames, (Int(suffix) ?? 0) + (a.name.hasPrefix("caret") ? 1 : 0))
            }
        }
        return max(!underscore && markAnchor ? 1 : 0, fromNames)
    }

    private static func originAdjusted(_ anchors: [Anchor]) -> [Anchor] {
        guard let origin = anchors.first(where: { $0.name == "*origin" }) else { return anchors }
        return anchors.filter { $0.name != "*origin" }.map {
            var a = $0
            a.x -= origin.x
            a.y -= origin.y
            return a
        }
    }

    /// Sign of the x and y scale once rotation is removed (negative = flipped).
    private static func flips(_ t: [Double]) -> (Double, Double) {
        let angle = atan2(t[1], t[0])
        let c = cos(-angle), s = sin(-angle)
        // Scale left once the rotation is undone (rotation by -angle applied first).
        var x = c * t[0] + s * t[2]
        var y = -s * t[1] + c * t[3]
        if abs(angle * 180 / .pi - 180) < 0.001 { x = -x; y = -y }
        return (x, y)
    }

    private static func renamed(_ name: String, xscale: Double, yscale: Double) -> String {
        func swap(_ s: String, _ a: String, _ b: String) -> String {
            s.contains(a) ? s.replacingOccurrences(of: a, with: b)
                : s.contains(b) ? s.replacingOccurrences(of: b, with: a) : s
        }
        var n = name
        if xscale < 0 { n = swap(swap(n, "left", "right"), "exit", "entry") }
        if yscale < 0 { n = swap(n, "bottom", "top") }
        return n
    }

    private static func ligatureName(_ name: String, after bases: Int) -> String {
        if let underscore = name.firstIndex(of: "_") {
            let num = Int(name[name.index(after: underscore)...]) ?? 1
            return "\(name[..<underscore])_\(bases + num)"
        }
        return "\(name)_\(bases + 1)"
    }
}
