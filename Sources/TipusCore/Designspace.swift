import Foundation

/// One axis condition of a bracket layer: active for min <= value < max.
public struct BracketRule: Hashable, Sendable {
    public var min: Double?
    public var max: Double?

    public init(min: Double? = nil, max: Double? = nil) {
        self.min = min
        self.max = max
    }

    public func contains(_ v: Double) -> Bool {
        (min.map { v >= $0 } ?? true) && (max.map { v < $0 } ?? true)
    }
}

extension Layer {
    /// Location of a brace (intermediate) layer: Glyphs 3 `attr.coordinates`,
    /// or, in Glyphs 2 files only, "{90}" / "{90, 100}" in the layer name.
    /// It may list fewer values than there are axes.
    public func braceCoordinates(glyphs2Names: Bool) -> [Double]? {
        if let values = extra["attr"]?.dict?["coordinates"]?.array {
            return values.compactMap { $0.text.flatMap(Double.init) }
        }
        guard glyphs2Names, let name, let open = name.firstIndex(of: "{"), let close = name.lastIndex(of: "}"),
              open < close else { return nil }
        let values = name[name.index(after: open)..<close].split(separator: ",")
            .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        return values.isEmpty ? nil : values
    }

    /// Conditions of a bracket (alternate) layer, one per axis: Glyphs 3
    /// `attr.axisRules`, or, in Glyphs 2 files only, "[600]" (min) / "]600]"
    /// (max) in the layer name.
    public func bracketRules(glyphs2Names: Bool) -> [BracketRule]? {
        if let rules = extra["attr"]?.dict?["axisRules"]?.array {
            return rules.map { rule in
                BracketRule(min: rule.dict?["min"]?.text.flatMap(Double.init),
                            max: rule.dict?["max"]?.text.flatMap(Double.init))
            }
        }
        guard glyphs2Names, let name, let close = name.lastIndex(of: "]") else { return nil }
        let before = name[..<close]
        guard let open = before.lastIndex(where: { $0 == "[" || $0 == "]" }),
              let value = Double(name[name.index(after: open)..<close].trimmingCharacters(in: .whitespaces))
        else { return nil }
        return [name[open] == "[" ? BracketRule(min: value, max: nil) : BracketRule(min: nil, max: value)]
    }
}

extension FontDocument {
    /// The master at the default location, by glyphsLib's rules: the "Variable
    /// Font Origin" parameter (a master id), or the older "Variation Font
    /// Origin" (a master name); else the master named after the style words
    /// all masters share (or "Regular"), also with "Regular" dropped from its
    /// name; else the first.
    public var originMaster: FontMaster? {
        let params = (extra["customParameters"]?.array ?? []).compactMap(\.dict)
        if let p = params.first(where: { $0["name"]?.text == "Variable Font Origin" }) {
            if let id = p["value"]?.text, let master = masters.first(where: { $0.id == id }) { return master }
        } else if let p = params.first(where: { $0["name"]?.text == "Variation Font Origin" }),
                  let name = p["value"]?.text, let master = masters.first(where: { $0.name == name }) {
            return master
        }
        var base = (masters.first?.name ?? "").split(separator: " ").map(String.init)
        for master in masters {
            let style = master.name.split(separator: " ").map(String.init)
            base = style.filter { base.contains($0) }
        }
        let baseStyle = base.isEmpty ? "Regular" : base.joined(separator: " ")
        if let master = masters.first(where: { $0.name == baseStyle }) { return master }
        if let master = masters.first(where: {
            $0.name.split(separator: " ").filter { $0 != "Regular" }.joined(separator: " ") == baseStyle
        }) { return master }
        return masters.first
    }

    /// Sets "Variable Font Origin" to a master (nil removes it).
    public mutating func setOriginMaster(id: String?) {
        var params = extra["customParameters"]?.array ?? []
        params.removeAll { ["Variable Font Origin", "Variation Font Origin"].contains($0.dict?["name"]?.text ?? "") }
        if let id { params.append(.dict(["name": .string("Variable Font Origin"), "value": .string(id)])) }
        extra["customParameters"] = params.isEmpty ? nil : .array(params)
    }

    /// Per axis: lowest master value, origin value, highest master value.
    public var axisBounds: [(min: Double, default: Double, max: Double)] {
        guard let origin = originMaster else { return [] }
        let virtual = virtualMasterLocations
        return axes.indices.map { i in
            var values = masters.map { $0.axesValues.indices.contains(i) ? $0.axesValues[i] : 0 }
            // Virtual masters widen an axis whose user and design values are the same (as in glyphsLib).
            if !virtual.isEmpty && axisMap(i) == nil { values += virtual.compactMap { $0[axes[i].name] } }
            let d = origin.axesValues.indices.contains(i) ? origin.axesValues[i] : 0
            return (values.min() ?? d, d, values.max() ?? d)
        }
    }

    /// Axis name → location of each enabled "Virtual Master" parameter
    /// (masters without glyphs that set an axis's extent).
    public var virtualMasterLocations: [[String: Double]] {
        (extra["customParameters"]?.array ?? []).compactMap(\.dict)
            .filter { $0["name"]?.text == "Virtual Master" && $0["disabled"]?.text != "1" }
            .compactMap { p -> [String: Double]? in
                guard let entries = p["value"]?.array else { return nil }
                var location: [String: Double] = [:]
                for e in entries.compactMap(\.dict) {
                    guard let axis = e["Axis"]?.text, let v = e["Location"]?.text.flatMap(Double.init) else { return nil }
                    location[axis] = v
                }
                return location
            }
    }

    public func normalize(_ location: [Double]) -> [Double] {
        axisBounds.enumerated().map { i, b in
            normalizeValue(location.indices.contains(i) ? location[i] : b.default,
                           min: b.min, default: b.default, max: b.max)
        }
    }

    /// Full design location of a brace layer: missing axes come from its master
    /// (as glyphsLib does). Nil for other layers.
    public func braceLocation(of layer: Layer) -> [Double]? {
        guard !layer.isMasterLayer,
              let coords = layer.braceCoordinates(glyphs2Names: sourceFormatVersion < 3) else { return nil }
        let master = masters.first { $0.id == layer.associatedMasterId }?.axesValues ?? []
        return coords + master.dropFirst(coords.count)
    }

    /// Axis rules of a bracket layer, or nil for other layers.
    public func bracketRules(of layer: Layer) -> [BracketRule]? {
        guard !layer.isMasterLayer, braceLocation(of: layer) == nil else { return nil }
        return layer.bracketRules(glyphs2Names: sourceFormatVersion < 3)
    }

    /// Layers that interpolate for a glyph, with their design location: one per
    /// master, plus brace layers. At `location`, a master's bracket layer whose
    /// rules contain it replaces the master layer (the last one, when several do).
    public func sources(of glyph: Glyph, at location: [Double]? = nil) -> [(layer: Layer, location: [Double])] {
        var result: [(Layer, [Double])] = []
        for master in masters {
            guard var layer = glyph.layers.first(where: { $0.layerId == master.id }) else { continue }
            if let location, let bracket = glyph.layers.last(where: { b in
                b.associatedMasterId == master.id
                    && (bracketRules(of: b).map { rules in zip(rules, location).allSatisfy { $0.contains($1) } } ?? false)
            }) {
                layer = bracket
            }
            result.append((layer, master.axesValues))
        }
        for layer in glyph.layers {
            if let location = braceLocation(of: layer) { result.append((layer, location)) }
        }
        return result
    }
}

// MARK: - Compatibility

public struct CompatibilityIssue: Hashable, Sendable, CustomStringConvertible {
    public var glyph: String
    public var layer: String
    public var problem: String
    public var description: String { "\(glyph) (\(layer)): \(problem)" }
}

extension FontDocument {
    /// Structural differences that prevent interpolation: paths, nodes and node
    /// kinds, components, anchors. Each source is compared with the first.
    /// Layers that interpolate together: the masters and brace layers, then
    /// one group per bracket rule set.
    func compatibilityGroups(of glyph: Glyph) -> [[Layer]] {
        var groups = [sources(of: glyph).map(\.layer)]
        // Bracket layers interpolate among themselves, one group per rule set.
        let brackets = glyph.layers.filter { bracketRules(of: $0) != nil }
        for rules in Set(brackets.compactMap { bracketRules(of: $0) }) {
            groups.append(brackets.filter { bracketRules(of: $0) == rules })
        }
        return groups
    }

    /// What to mark on a layer that does not match the others of its group:
    /// whole paths (different node count or open/closed, or paths the
    /// reference does not have) and single nodes of a different type. The
    /// group's first layer is the reference; on the reference itself, the
    /// first layer that differs from it is compared.
    public func compatibilityMarks(of glyph: Glyph, layerID: String) -> (paths: Set<Int>, nodes: Set<NodeIndex>) {
        guard let group = compatibilityGroups(of: glyph).first(where: { $0.contains { $0.layerId == layerID } }),
              let layer = group.first(where: { $0.layerId == layerID }), group.count > 1 else { return ([], []) }
        let reference = layer.layerId == group[0].layerId
            ? group.dropFirst().first { !Self.differences(layer, $0).isEmpty } : group[0]
        guard let reference else { return ([], []) }
        var paths = Set<Int>(), nodes = Set<NodeIndex>()
        for (i, path) in layer.paths.enumerated() {
            guard reference.paths.indices.contains(i) else { paths.insert(i); continue }
            let other = reference.paths[i]
            if other.nodes.count != path.nodes.count || other.closed != path.closed {
                paths.insert(i)
                continue
            }
            for k in path.nodes.indices where path.nodes[k].type != other.nodes[k].type {
                nodes.insert(NodeIndex(path: i, node: k))
            }
        }
        return (paths, nodes)
    }

    public func compatibilityIssues(of glyph: Glyph) -> [CompatibilityIssue] {
        let groups = compatibilityGroups(of: glyph)
        var issues: [CompatibilityIssue] = []
        for group in groups {
            guard let reference = group.first else { continue }
            for layer in group.dropFirst() {
                let label = layer.name ?? masters.first { $0.id == layer.layerId }?.name ?? layer.layerId
                issues += Self.differences(reference, layer).map {
                    CompatibilityIssue(glyph: glyph.name, layer: label, problem: $0)
                }
            }
        }
        return issues
    }

    public func compatibilityIssues() -> [CompatibilityIssue] {
        glyphs.flatMap { compatibilityIssues(of: $0) }
    }

    static func differences(_ a: Layer, _ b: Layer) -> [String] {
        var out: [String] = []
        func kind(_ t: NodeType) -> String {
            switch t { case .line: return "reta"; case .curve: return "curva"; case .qcurve: return "quadrática"; case .offcurve: return "alça" }
        }
        if a.paths.count != b.paths.count {
            out.append("\(b.paths.count) paths, deveriam ser \(a.paths.count)")
        } else {
            for (i, (pa, pb)) in zip(a.paths, b.paths).enumerated() {
                if pa.nodes.count != pb.nodes.count {
                    out.append("path \(i + 1): \(pb.nodes.count) nós, deveriam ser \(pa.nodes.count)")
                } else if let k = pa.nodes.indices.first(where: { pa.nodes[$0].type != pb.nodes[$0].type }) {
                    out.append("path \(i + 1): nó \(k + 1) é \(kind(pb.nodes[k].type)), deveria ser \(kind(pa.nodes[k].type))")
                } else if pa.closed != pb.closed {
                    out.append("path \(i + 1): \(pb.closed ? "fechado" : "aberto"), deveria ser \(pa.closed ? "fechado" : "aberto")")
                }
            }
        }
        if a.components.map(\.ref) != b.components.map(\.ref) {
            out.append("componentes \(b.components.map(\.ref).joined(separator: ", ")), deveriam ser \(a.components.map(\.ref).joined(separator: ", "))")
        }
        if Set(a.anchors.map(\.name)) != Set(b.anchors.map(\.name)) {
            out.append("âncoras \(b.anchors.map(\.name).sorted().joined(separator: ", ")), deveriam ser \(a.anchors.map(\.name).sorted().joined(separator: ", "))")
        }
        return out
    }
}

/// A node of a layer by path and node index.
public struct NodeIndex: Hashable, Sendable {
    public var path: Int
    public var node: Int
    public init(path: Int, node: Int) { (self.path, self.node) = (path, node) }
}
