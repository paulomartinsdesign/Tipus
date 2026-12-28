import Foundation

/// An axis of a smart component glyph (`partsSettings`).
public struct SmartAxis: Hashable, Sendable {
    public var name: String
    public var bottom: Double
    public var top: Double

    public init(name: String, bottom: Double, top: Double) {
        self.name = name
        self.bottom = bottom
        self.top = top
    }
}

extension Glyph {
    /// Smart component axes; empty for ordinary glyphs.
    public var smartAxes: [SmartAxis] {
        (extra["partsSettings"]?.array ?? []).compactMap { item in
            guard let d = item.dict, let name = d["name"]?.text else { return nil }
            return SmartAxis(name: name, bottom: d["bottomValue"]?.text.flatMap(Double.init) ?? 0,
                             top: d["topValue"]?.text.flatMap(Double.init) ?? 0)
        }
    }
}

extension Layer {
    /// Pole of each smart axis for a layer of a smart component glyph: 1 bottom, 2 top.
    /// Glyphs 3 `partSelection`; Glyphs 2 keeps it in userData "PartSelection".
    public var partSelection: [String: Int] {
        let raw = extra["partSelection"]?.dict ?? extra["userData"]?.dict?["PartSelection"]?.dict ?? [:]
        return raw.compactMapValues { $0.text.flatMap(Int.init) }
    }
}

extension Component {
    /// Values on the referenced smart glyph's axes (`piece`).
    public var pieceValues: [String: Double] {
        (extra["piece"]?.dict ?? [:]).compactMapValues { $0.text.flatMap(Double.init) }
    }
}

extension FontDocument {

    /// The smart glyph's pole layers for a master and each one's weight at the
    /// component's piece values; nil for ordinary components. Follows the model
    /// glyphsLib documents: the referenced glyph's layers of the same master that
    /// sit on axis poles are masters of a small design space of their own.
    func smartModel(_ component: Component, masterID: String) -> (layers: [Layer], weights: [Double])? {
        guard let root = glyph(named: component.ref), !root.smartAxes.isEmpty else { return nil }
        var masters = root.layers.filter {
            !$0.partSelection.isEmpty && ($0.associatedMasterId ?? $0.layerId) == masterID
        }
        if let base = root.layers.first(where: { $0.layerId == masterID }), base.partSelection.isEmpty {
            masters.insert(base, at: 0)
        }
        guard masters.count > 1 else { return nil }
        let axes = root.smartAxes
        let basePoles = masters[0].partSelection
        // A master's location is 0 on the base layer's pole, ±1 on the other one.
        let locations = masters.map { layer in
            axes.map { axis -> Double in
                guard let pole = layer.partSelection[axis.name] else { return 0 }
                let base = basePoles[axis.name] ?? 2
                return pole == base ? 0 : (base == 1 ? 1 : -1)
            }
        }
        let target = axes.map { axis -> Double in
            let defaultValue = (basePoles[axis.name] ?? 2) == 1 ? axis.bottom : axis.top
            guard let value = component.pieceValues[axis.name] else { return 0 }
            return normalizeValue(value, min: axis.bottom, default: defaultValue, max: axis.top)
        }
        guard let weights = try? VariationModel(locations: locations).masterScalars(at: target) else { return nil }
        return (masters, weights)
    }

    /// Paths of a smart component, interpolated at its piece values and moved by
    /// its transform; nil when it is an ordinary component.
    func smartComponentPaths(_ component: Component, masterID: String, depth: Int = 0) -> [OutlinePath]? {
        guard depth < 8, let (masters, weights) = smartModel(component, masterID: masterID) else { return nil }
        let decomposed = masters.map { decomposingSmartComponents(in: $0, depth: depth + 1).paths }
        guard let first = decomposed.first,
              decomposed.allSatisfy({ $0.map(\.nodes.count) == first.map(\.nodes.count) }) else { return nil }

        let t = component.transform.count == 6 ? component.transform : [1, 0, 0, 1, 0, 0]
        let mirrored = t[0] * t[3] - t[1] * t[2] < 0
        return first.indices.map { p in
            var path = first[p]
            for n in path.nodes.indices {
                let x = zip(decomposed, weights).reduce(0) { $0 + $1.0[p].nodes[n].x * $1.1 }
                let y = zip(decomposed, weights).reduce(0) { $0 + $1.0[p].nodes[n].y * $1.1 }
                let moved = component.apply(x: x, y: y)
                path.nodes[n].x = moved.x
                path.nodes[n].y = moved.y
            }
            if mirrored { path.nodes.reverse() }
            return path
        }
    }

    /// Anchors of a smart component's glyph interpolated at its piece values (in
    /// the component's own coordinates), or nil for ordinary components.
    func smartComponentAnchors(_ component: Component, masterID: String) -> [Anchor]? {
        guard let (masters, weights) = smartModel(component, masterID: masterID) else { return nil }
        return masters[0].anchors.map { anchor in
            var a = anchor
            a.x = zip(masters, weights).reduce(0) { sum, mw in
                sum + (mw.0.anchors.first { $0.name == anchor.name }?.x ?? anchor.x) * mw.1
            }
            a.y = zip(masters, weights).reduce(0) { sum, mw in
                sum + (mw.0.anchors.first { $0.name == anchor.name }?.y ?? anchor.y) * mw.1
            }
            return a
        }
    }

    /// The layer with its smart components replaced by their interpolated paths.
    public func decomposingSmartComponents(in layer: Layer, depth: Int = 0) -> Layer {
        var result = layer
        let master = layer.associatedMasterId ?? layer.layerId
        result.components = []
        for component in layer.components {
            if let paths = smartComponentPaths(component, masterID: master, depth: depth) {
                result.paths += paths
            } else {
                result.components.append(component)
            }
        }
        return result
    }

    /// The document with smart components decomposed in every layer (or only in
    /// the glyphs named), as export and interpolation need.
    public func withSmartComponentsDecomposed(only names: Set<String>? = nil) -> FontDocument {
        var font = self
        for g in glyphs.indices where names?.contains(glyphs[g].name) ?? true {
            guard glyphs[g].layers.contains(where: { layer in
                layer.components.contains { glyph(named: $0.ref)?.smartAxes.isEmpty == false }
            }) else { continue }
            font.glyphs[g].layers = glyphs[g].layers.map { decomposingSmartComponents(in: $0) }
        }
        return font
    }
}

// MARK: - Editing

private func plistNumber(_ value: Double) -> PlistValue {
    .number(value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value))
}

extension Glyph {
    /// Replaces the smart axes (`partsSettings`); an empty list makes it an ordinary glyph.
    public mutating func setSmartAxes(_ axes: [SmartAxis]) {
        extra["partsSettings"] = axes.isEmpty ? nil : .array(axes.map {
            .dict(["name": .string($0.name), "bottomValue": plistNumber($0.bottom), "topValue": plistNumber($0.top)])
        })
    }
}

extension Layer {
    /// Sets the pole of each smart axis (1 bottom, 2 top); axes left out sit on neither.
    public mutating func setPartSelection(_ poles: [String: Int]) {
        let value: PlistValue? = poles.isEmpty ? nil : .dict(poles.mapValues { .number(String($0)) })
        // Glyphs 2 files keep it in userData.
        if var user = extra["userData"]?.dict, user["PartSelection"] != nil {
            user["PartSelection"] = value
            extra["userData"] = .dict(user)
        } else {
            extra["partSelection"] = value
        }
    }
}

extension Component {
    /// Sets (or, with nil, clears) the value on one of the smart glyph's axes.
    public mutating func setPieceValue(_ value: Double?, for axis: String) {
        var piece = extra["piece"]?.dict ?? [:]
        piece[axis] = value.map(plistNumber)
        extra["piece"] = piece.isEmpty ? nil : .dict(piece)
    }
}

extension FontDocument {
    /// Indices of the layer's components that point at smart glyphs.
    public func smartComponentIndices(in layer: Layer) -> [Int] {
        layer.components.indices.filter { glyph(named: layer.components[$0].ref).map { !$0.smartAxes.isEmpty } ?? false }
    }
}
