import Foundation

extension Layer {
    /// Makes this a brace (intermediate) layer at `coordinates`, one per axis.
    public mutating func setBraceCoordinates(_ coordinates: [Double]) {
        var attr = extra["attr"]?.dict ?? [:]
        attr["axisRules"] = nil
        attr["coordinates"] = .array(coordinates.map { .number(GlyphsFile.number($0)) })
        extra["attr"] = .dict(attr)
    }

    /// Makes this a bracket (alternate) layer with one rule per axis.
    public mutating func setBracketRules(_ rules: [BracketRule]) {
        var attr = extra["attr"]?.dict ?? [:]
        attr["coordinates"] = nil
        attr["axisRules"] = .array(rules.map { rule in
            var d: [String: PlistValue] = [:]
            if let min = rule.min { d["min"] = .number(GlyphsFile.number(min)) }
            if let max = rule.max { d["max"] = .number(GlyphsFile.number(max)) }
            return .dict(d)
        })
        extra["attr"] = .dict(attr)
    }
}

extension FontDocument {

    /// Label for a layer in lists: the master name, "{75, 500}" for brace
    /// layers, "[300‹wght]" style ranges for bracket layers, else its name.
    public func displayName(of layer: Layer) -> String {
        if let location = braceLocation(of: layer) {
            return "{" + location.map(GlyphsFile.number).joined(separator: ", ") + "}"
        }
        if let rules = bracketRules(of: layer) {
            let parts = zip(axes, rules).compactMap { axis, rule -> String? in
                switch (rule.min, rule.max) {
                case let (min?, max?): return "\(GlyphsFile.number(min))‹\(axis.tag)‹\(GlyphsFile.number(max))"
                case let (min?, nil): return "\(GlyphsFile.number(min))‹\(axis.tag)"
                case let (nil, max?): return "\(axis.tag)‹\(GlyphsFile.number(max))"
                default: return nil
                }
            }
            return "[" + parts.joined(separator: ", ") + "]"
        }
        if layer.isMasterLayer, let master = masters.first(where: { $0.id == layer.layerId }) {
            return master.name
        }
        return layer.name ?? "Layer"
    }

    /// Adds an axis; every master and instance gets `value` on it.
    public mutating func addAxis(_ axis: Axis, value: Double) {
        let existing = axes.count
        axes.append(axis)
        // Locations may be shorter than the axis list (single-master files).
        func fit(_ v: [Double]) -> [Double] {
            Array(v.prefix(existing)) + Array(repeating: 0, count: max(0, existing - v.count)) + [value]
        }
        for i in masters.indices { masters[i].axesValues = fit(masters[i].axesValues) }
        for i in instances.indices { instances[i].axesValues = fit(instances[i].axesValues) }
    }

    /// Removes an axis and its value from every master, instance and
    /// brace/bracket layer.
    public mutating func removeAxis(at index: Int) {
        guard axes.indices.contains(index) else { return }
        axes.remove(at: index)
        for i in masters.indices where masters[i].axesValues.indices.contains(index) {
            masters[i].axesValues.remove(at: index)
        }
        for i in instances.indices where instances[i].axesValues.indices.contains(index) {
            instances[i].axesValues.remove(at: index)
        }
        for g in glyphs.indices {
            for l in glyphs[g].layers.indices {
                guard var attr = glyphs[g].layers[l].extra["attr"]?.dict else { continue }
                for key in ["coordinates", "axisRules"] {
                    if var values = attr[key]?.array, values.indices.contains(index) {
                        values.remove(at: index)
                        attr[key] = .array(values)
                    }
                }
                glyphs[g].layers[l].extra["attr"] = .dict(attr)
            }
        }
    }

    /// Adds a copy of `masterID`'s layer of a glyph as a brace or bracket layer
    /// (set up by `configure`) and returns its id.
    @discardableResult
    public mutating func addSpecialLayer(glyph name: String, masterID: String,
                                         configure: (inout Layer) -> Void) -> String? {
        guard let g = glyphIndex(named: name),
              var layer = glyphs[g].layers.first(where: { $0.layerId == masterID }) else { return nil }
        layer.layerId = UUID().uuidString
        layer.associatedMasterId = masterID
        layer.extra = [:]
        configure(&layer)
        layer.name = displayName(of: layer)
        glyphs[g].layers.append(layer)
        return layer.layerId
    }

    @discardableResult
    public mutating func addBraceLayer(glyph name: String, masterID: String, coordinates: [Double]) -> String? {
        addSpecialLayer(glyph: name, masterID: masterID) { $0.setBraceCoordinates(coordinates) }
    }

    @discardableResult
    public mutating func addBracketLayer(glyph name: String, masterID: String, rules: [BracketRule]) -> String? {
        addSpecialLayer(glyph: name, masterID: masterID) { $0.setBracketRules(rules) }
    }

    /// Glyphs 2 marks brace and bracket layers in their names; keep them as
    /// Glyphs 3 `attr` so they survive saving in format 3.
    mutating func convertGlyphs2SpecialLayers() {
        for g in glyphs.indices {
            for l in glyphs[g].layers.indices {
                let layer = glyphs[g].layers[l]
                if let poles = layer.extra["userData"]?.dict?["PartSelection"] {
                    glyphs[g].layers[l].extra["partSelection"] = poles
                }
                guard !layer.isMasterLayer else { continue }
                if let coords = layer.braceCoordinates(glyphs2Names: true) {
                    glyphs[g].layers[l].setBraceCoordinates(coords)
                } else if let rules = layer.bracketRules(glyphs2Names: true) {
                    glyphs[g].layers[l].setBracketRules(rules)
                }
            }
        }
    }
}
