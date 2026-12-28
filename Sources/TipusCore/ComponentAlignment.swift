import Foundation

extension FontDocument {

    /// Places unscaled base components at their advances, including kerning,
    /// and attaches interleaved marks to the current base. Explicit numbered
    /// anchors can point back to an earlier base. Layers with outlines or a
    /// manually placed component keep their existing positions.
    @discardableResult
    public func alignComponents(in layer: inout Layer) -> Bool {
        guard !disablesAutomaticAlignment, layer.paths.isEmpty, let first = layer.components.first,
              layer.components.allSatisfy({ $0.automaticAlignment && Self.isTranslation($0.transform) }),
              let base = glyph(named: first.ref), GlyphData.info(forName: base.name).category != "Mark",
              let baseLayer = Self.sourceLayer(of: base, for: layer) else { return false }

        var aligned = layer
        aligned.components[0].transform = [1, 0, 0, 1, 0, 0]
        aligned.width = baseLayer.width
        let masterID = layer.associatedMasterId ?? layer.layerId
        var baseName = base.name
        var baseNumber = 1
        var attach: [String: Anchor] = [:]
        var numbered: [String: Anchor] = [:]

        func addAnchors(_ anchors: [Anchor], dx: Double, dy: Double, number: Int) {
            for anchor in anchors where !anchor.name.hasPrefix("_") {
                let moved = Anchor(name: anchor.name, x: anchor.x + dx, y: anchor.y + dy)
                if number == baseNumber { attach[anchor.name] = moved }
                if !anchor.name.contains("_") { numbered["\(anchor.name)_\(number)"] = moved }
            }
        }

        let baseAnchors = propagatedAnchors(of: base, layer: baseLayer)
        var cursiveExit = baseAnchors.first { $0.name == "#exit" }
        addAnchors(baseAnchors, dx: 0, dy: 0, number: baseNumber)
        for i in aligned.components.indices.dropFirst() {
            let component = aligned.components[i]
            guard let part = glyph(named: component.ref), let partLayer = Self.sourceLayer(of: part, for: layer) else {
                return false
            }
            let anchors = propagatedAnchors(of: part, layer: partLayer)
            let markAnchors = anchors.filter { $0.name.hasPrefix("_") }
            let chosen = component.extra["anchor"]?.text
            let match = markAnchors.lazy.compactMap { mark -> (Anchor, Anchor)? in
                let name = String(mark.name.dropFirst())
                guard chosen == nil || chosen == name || chosen?.hasPrefix(name + "_") == true,
                      let target = attach[chosen ?? name] ?? numbered[chosen ?? name] else { return nil }
                return (mark, target)
            }.first
            var dx = component.transform.count == 6 ? component.transform[4] : 0
            var dy = component.transform.count == 6 ? component.transform[5] : 0
            var anchorNumber = baseNumber

            if let (mark, target) = match {
                dx = target.x - mark.x
                dy = target.y - mark.y
                aligned.components[i].transform = [1, 0, 0, 1, dx, dy]
                if let chosen, attach[chosen] == nil,
                   let suffix = chosen.split(separator: "_").last, let number = Int(suffix) {
                    anchorNumber = number
                }
            } else if markAnchors.isEmpty && GlyphData.info(forName: part.name).category != "Mark" {
                if let exit = cursiveExit, let entry = anchors.first(where: { $0.name == "#entry" }) {
                    dx = exit.x - entry.x
                    dy = exit.y - entry.y
                } else {
                    let kern = kerning(master: masterID, left: baseName, right: part.name)?.value ?? 0
                    dx = aligned.width + kern
                    dy = 0
                }
                cursiveExit = anchors.first { $0.name == "#exit" }.map {
                    Anchor(name: "#exit", x: dx + $0.x, y: dy + $0.y)
                }
                aligned.components[i].transform = [1, 0, 0, 1, dx, dy]
                aligned.width = dx + partLayer.width
                baseName = part.name
                baseNumber += 1
                anchorNumber = baseNumber
                attach.removeAll()
            }
            addAnchors(anchors, dx: dx, dy: dy, number: anchorNumber)
        }
        guard aligned != layer else { return false }
        layer = aligned
        return true
    }

    /// Realigns composites that use edited glyphs, directly or through other
    /// composites, and those whose master kerning changed. Only layers that
    /// were aligned before the edit follow.
    @discardableResult
    public mutating func realignComposites(using names: Set<String>, previous: FontDocument) -> [String] {
        var kerningMasters: Set<String> = []
        if kerning != previous.kerning {
            kerningMasters = Set(kerning.keys).union(previous.kerning.keys).filter {
                kerning[$0] != previous.kerning[$0]
            }
        }
        var changedNames: [String] = []
        var reported: Set<String> = []
        var pending = names, seen = names
        while !pending.isEmpty || !kerningMasters.isEmpty {
            var next: Set<String> = []
            for g in glyphs.indices {
                let affected = glyphs[g].layers.indices.filter { l in
                    let layer = glyphs[g].layers[l]
                    return layer.components.contains { pending.contains($0.ref) }
                        || (layer.components.count > 1 && kerningMasters.contains(layer.associatedMasterId ?? layer.layerId))
                }
                guard !affected.isEmpty else { continue }
                let name = glyphs[g].name
                let oldGlyph = previous.glyph(named: name)
                var changed = false
                for l in affected {
                    var layer = glyphs[g].layers[l]
                    var before = oldGlyph?.layers.first { $0.layerId == layer.layerId } ?? layer
                    guard !previous.alignComponents(in: &before) else { continue }
                    if alignComponents(in: &layer) { glyphs[g].layers[l] = layer; changed = true }
                }
                if changed && reported.insert(name).inserted { changedNames.append(name) }
                if (changed || !pending.isEmpty) && seen.insert(name).inserted { next.insert(name) }
            }
            kerningMasters.removeAll()
            pending = next
        }
        return changedNames
    }

    static func isTranslation(_ t: [Double]) -> Bool {
        t.count != 6 || (t[0] == 1 && t[1] == 0 && t[2] == 0 && t[3] == 1)
    }

    /// The layer of `glyph` a component in `layer` draws: same layer ID, else its master's.
    static func sourceLayer(of glyph: Glyph, for layer: Layer) -> Layer? {
        glyph.layers.first { $0.layerId == layer.layerId }
            ?? glyph.layers.first { $0.layerId == (layer.associatedMasterId ?? layer.layerId) }
    }
}
