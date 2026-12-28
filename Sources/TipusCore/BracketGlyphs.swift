import Foundation

/// A bracket (alternate) layer set turned into a glyph of its own for
/// DesignSpace/UFO, as glyphsLib does: "a.BRACKET.varAlt01" with one layer per
/// master (the master layer where the master has no bracket layer).
public struct BracketAlternate: Sendable {
    public var name: String
    public var base: String
    public var box: VariationBox
    /// Master ID → layer, components already pointing at the alternates.
    public var layers: [String: Layer]
}

extension FontDocument {

    /// Lib key that keeps a bracket glyph's original layer name ("" for master layers).
    static let originalLayerNameKey = "com.schriftgestaltung.Glyphs._originalLayerName"

    /// Design range of each axis as the DesignSpace states it.
    func designRanges() -> [(Double, Double)] {
        axes.indices.map { i in
            if let map = axisMap(i) {
                let designs = map.points.map(\.design)
                return (designs.min()!, designs.max()!)
            }
            let b = axisBounds.indices.contains(i) ? axisBounds[i] : (min: 0, default: 0, max: 0)
            return (b.min, b.max)
        }
    }

    /// The alternate glyphs of every bracket layer and the DesignSpace rules
    /// that switch to them (rules use axis names and design coordinates).
    public func bracketAlternates() -> (alternates: [BracketAlternate], rules: [(box: VariationBox, subs: Substitutions)]) {
        guard !axes.isEmpty else { return ([], []) }
        let ranges = designRanges()
        var boxesOfGlyph: [String: [VariationBox]] = [:]
        var layersOf: [(glyph: Int, box: VariationBox, layers: [Layer])] = []
        var inputs: [(region: [VariationBox], subs: Substitutions)] = []
        func altName(_ glyph: String, _ box: VariationBox) -> String {
            var boxes = boxesOfGlyph[glyph, default: []]
            if !boxes.contains(box) { boxes.append(box); boxesOfGlyph[glyph] = boxes }
            return "\(glyph).BRACKET.varAlt" + String(format: "%02d", boxes.firstIndex(of: box)! + 1)
        }
        for (g, glyph) in glyphs.enumerated() {
            for layer in glyph.layers {
                guard let rules = bracketRules(of: layer) else { continue }
                var box = VariationBox()
                for (i, rule) in rules.enumerated() where axes.indices.contains(i) {
                    let value = (rule.min ?? ranges[i].0, rule.max ?? ranges[i].1)
                    if value != ranges[i] { box.set(axes[i].name, value) }
                }
                let name = altName(glyph.name, box)
                if let i = layersOf.firstIndex(where: { $0.glyph == g && $0.box == box }) {
                    layersOf[i].layers.append(layer)
                } else {
                    layersOf.append((g, box, [layer]))
                }
                if glyph.export { inputs.append(([box], [(glyph.name, name)])) }
            }
        }
        let rules = FeatureVariations.overlay(inputs).map { item -> (box: VariationBox, subs: Substitutions) in
            var merged: Substitutions = []
            for subs in item.subs {
                for (a, b) in subs {
                    if let i = merged.firstIndex(where: { $0.0 == a }) { merged[i].1 = b } else { merged.append((a, b)) }
                }
            }
            return (item.box, merged)
        }

        func existingAlt(_ glyph: String, _ box: VariationBox) -> String? {
            boxesOfGlyph[glyph]?.firstIndex(of: box).map { "\(glyph).BRACKET.varAlt" + String(format: "%02d", $0 + 1) }
        }
        let alternates = layersOf.map { entry -> BracketAlternate in
            let glyph = glyphs[entry.glyph]
            let name = existingAlt(glyph.name, entry.box)!
            var byMaster: [String: Layer] = [:]
            for master in masters {
                var layer: Layer
                var original = ""
                if let bracket = entry.layers.first(where: { $0.associatedMasterId == master.id }) {
                    layer = bracket
                    original = bracket.name ?? ""
                } else if let masterLayer = glyph.layer(for: master.id) {
                    layer = masterLayer
                } else {
                    continue
                }
                layer.layerId = master.id
                layer.associatedMasterId = nil
                for c in layer.components.indices {
                    if let alt = existingAlt(layer.components[c].ref, entry.box) { layer.components[c].ref = alt }
                }
                var lib = UFOStash.get(layer.extra, UFOStash.glyphLib) as? [String: Any] ?? [:]
                lib[Self.originalLayerNameKey] = original
                UFOStash.set(&layer.extra, UFOStash.glyphLib, lib)
                layer.extra["attr"] = nil
                byMaster[master.id] = layer
            }
            return BracketAlternate(name: name, base: glyph.name, box: entry.box, layers: byMaster)
        }
        return (alternates, rules)
    }

    /// Rule name as glyphsLib writes it: "BRACKET.Weight_600_1000".
    static func bracketRuleName(_ box: VariationBox) -> String {
        "BRACKET." + box.ranges.sorted { $0.axis < $1.axis }
            .map { "\($0.axis)_\(UFOFormat.number($0.min))_\(UFOFormat.number($0.max))" }.joined(separator: ".")
    }

    /// Turns the alternate glyphs named by DesignSpace rules back into bracket
    /// layers of their base glyphs. Without a saved box, an alternate in several
    /// (overlaid) rules gets the box spanning them, which is exact only when
    /// the boxes don't overlap; layers that were master layers are dropped.
    /// `boxes`: each alternate's box when the DesignSpace kept it (our lib key).
    mutating func restoreBracketLayers(boxes: [String: VariationBox] = [:], rules: [(box: VariationBox, subs: Substitutions)]) {
        var boxOf: [String: (base: String, box: VariationBox?)] = [:]
        for rule in rules {
            for (base, alt) in rule.subs where glyphIndex(named: alt) != nil && glyphIndex(named: base) != nil {
                guard let previous = boxOf[alt]?.box else { boxOf[alt] = (base, rule.box); continue }
                // Hull of the two boxes; an axis missing from either spans the axis.
                var hull = VariationBox()
                for r in previous.ranges {
                    if let (lo, hi) = rule.box[r.axis] { hull.set(r.axis, (Swift.min(r.min, lo), Swift.max(r.max, hi))) }
                }
                boxOf[alt] = (base, hull)
            }
        }
        // Master by master, as Glyphs lists them, so the rules come out in the same order.
        var restored: [(master: Int, alt: String, base: String, layer: Layer)] = []
        for (alt, entry) in boxOf.sorted(by: { $0.key < $1.key }) {
            guard let ai = glyphIndex(named: alt), let box = boxes[alt] ?? entry.box else { continue }
            let rules = axes.map { axis -> BracketRule in
                guard let (lo, hi) = box[axis.name] else { return BracketRule() }
                return BracketRule(min: lo.isFinite ? lo : nil, max: hi.isFinite ? hi : nil)
            }
            for var layer in glyphs[ai].layers where layer.isMasterLayer {
                var lib = UFOStash.get(layer.extra, UFOStash.glyphLib) as? [String: Any] ?? [:]
                let original = lib.removeValue(forKey: Self.originalLayerNameKey) as? String
                if original == "" { continue }
                UFOStash.set(&layer.extra, UFOStash.glyphLib, lib)
                layer.associatedMasterId = layer.layerId
                layer.layerId = UUID().uuidString
                layer.name = original ?? "Alternate"
                layer.setBracketRules(rules)
                let master = masters.firstIndex { $0.id == layer.associatedMasterId } ?? masters.count
                restored.append((master, alt, entry.base, layer))
            }
        }
        for item in restored.sorted(by: { ($0.master, $0.alt) < ($1.master, $1.alt) }) {
            if let bi = glyphIndex(named: item.base) { glyphs[bi].layers.append(item.layer) }
        }
        glyphs.removeAll { boxOf[$0.name] != nil }
        // Their kerning and groups were copies of the base glyph's.
        let removed = Set(boxOf.keys)
        for (master, lefts) in kerning {
            var pairs = lefts.filter { !removed.contains($0.key) }
            for key in pairs.keys { pairs[key] = pairs[key]!.filter { !removed.contains($0.key) } }
            kerning[master] = pairs
        }
    }
}
