import Foundation

/// Node-based instructions in the Glyphs 3 source. The full dictionary stays
/// in the layer, including zone, rounding, stem and extension settings.
public struct TrueTypeHint: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case snap = "TTSnap", stem = "TTStem", shift = "TTShift", interpolate = "TTInterpolate"

        public var nodeCount: Int {
            switch self {
            case .snap: return 1
            case .stem, .shift: return 2
            case .interpolate: return 3
            }
        }
    }

    public let kind: Kind
    /// Horizontal instructions control Y. Vertical instructions control X.
    public let horizontal: Bool
    public let origin: NodeIndex
    public let target: NodeIndex?
    public let other: NodeIndex?
    public var nodes: [NodeIndex] { [origin, target, other].compactMap { $0 } }
}

extension Layer {
    /// Only plain node references are editable. Keep sidebearings,
    /// intersections, deltas and other instructions as opaque source data.
    public var trueTypeHints: [(index: Int, hint: TrueTypeHint)] {
        func node(_ value: PlistValue?) -> NodeIndex? {
            guard let value, let parts = GlyphsFile.legacyHintReference(value).array, parts.count == 2,
                  let shape = parts[0].text.flatMap(Int.init), let p = pathIndex(forShape: shape),
                  let n = parts[1].text.flatMap(Int.init), paths[p].nodes.indices.contains(n),
                  paths[p].nodes[n].type.isOnCurve else { return nil }
            return NodeIndex(path: p, node: n)
        }
        return (extra["hints"]?.array ?? []).enumerated().compactMap { index, raw in
            guard let d = GlyphsFile.legacyHint(raw).dict,
                  let kind = d["type"]?.text.flatMap(TrueTypeHint.Kind.init(rawValue:)),
                  let origin = node(d["origin"]), d["other2"] == nil else { return nil }
            let target = node(d["target"]), other = node(d["other1"])
            guard (kind.nodeCount >= 2 ? target != nil : d["target"] == nil),
                  (kind.nodeCount == 3 ? other != nil : d["other1"] == nil) else { return nil }
            let hint = TrueTypeHint(kind: kind, horizontal: d["horizontal"]?.text == "1",
                                    origin: origin, target: target, other: other)
            return (index, hint)
        }
    }

    /// A Shift needs one touched point, Interpolate needs two. For a new
    /// pair of untouched points the lower coordinate starts the Stem.
    @discardableResult
    public mutating func addTrueTypeHint(_ kind: TrueTypeHint.Kind, horizontal: Bool, nodes: [NodeIndex]) -> Bool {
        guard nodes.count == kind.nodeCount, Set(nodes).count == nodes.count,
              extra["hints"] == nil || extra["hints"]?.array != nil,
              nodes.allSatisfy({ ref in
                  paths.indices.contains(ref.path) && paths[ref.path].nodes.indices.contains(ref.node)
                      && paths[ref.path].nodes[ref.node].type.isOnCurve
              }) else { return false }
        func coordinate(_ ref: NodeIndex) -> Double {
            let n = paths[ref.path].nodes[ref.node]
            return horizontal ? n.y : n.x
        }
        func index(_ ref: NodeIndex) -> PlistValue {
            .array([.number(String(shapeIndex(forPath: ref.path))), .number(String(ref.node))])
        }
        let touched = Set(trueTypeHints.filter { $0.hint.horizontal == horizontal }.flatMap { $0.hint.nodes })
        let ordered = nodes.sorted { (coordinate($0), $0.path, $0.node) < (coordinate($1), $1.path, $1.node) }
        let used = ordered.filter(touched.contains), fresh = ordered.filter { !touched.contains($0) }
        guard !fresh.isEmpty else { return false }
        var record: PlistExtras = ["type": .string(kind.rawValue)]
        if horizontal { record["horizontal"] = .number("1") }
        if kind != .snap { record["options"] = .number("4") }
        switch kind {
        case .snap:
            record["origin"] = index(fresh[0])
        case .stem:
            guard coordinate(ordered[0]) != coordinate(ordered[1]) else { return false }
            record["origin"] = index(used.first ?? ordered[0])
            record["target"] = index(fresh.last!)
        case .shift:
            guard used.count == 1 else { return false }
            record["origin"] = index(used[0])
            record["target"] = index(fresh[0])
        case .interpolate:
            guard used.count == 2, coordinate(used[0]) != coordinate(used[1]) else { return false }
            record["origin"] = index(used[0])
            record["other1"] = index(used[1])
            record["target"] = index(fresh[0])
        }
        extra["hints"] = .array((extra["hints"]?.array ?? []) + [.dict(record)])
        return true
    }

    /// Adjust an existing instruction in place without changing record order
    /// or discarding other fields. Only its destination may be moved.
    @discardableResult
    public mutating func retargetTrueTypeHint(at index: Int, to point: NodeIndex) -> Bool {
        let editable = trueTypeHints
        guard let hint = editable.first(where: { $0.index == index })?.hint,
              paths.indices.contains(point.path), paths[point.path].nodes.indices.contains(point.node),
              paths[point.path].nodes[point.node].type.isOnCurve,
              !editable.contains(where: { $0.hint.horizontal == hint.horizontal && $0.hint.nodes.contains(point) }),
              var all = extra["hints"]?.array, var item = all[index].dict else { return false }
        if hint.kind == .stem {
            let a = paths[hint.origin.path].nodes[hint.origin.node], b = paths[point.path].nodes[point.node]
            guard hint.horizontal ? a.y != b.y : a.x != b.x else { return false }
        }
        let ref = PlistValue.array([.number(String(shapeIndex(forPath: point.path))), .number(String(point.node))])
        let previous = hint.target ?? hint.origin
        item[hint.kind == .snap ? "origin" : "target"] = ref
        all[index] = .dict(item)
        // A moved reference point also moves the source of later links.
        // Refuse to collapse a dependent stem or an interpolation interval.
        for (i, link) in editable where i != index && link.horizontal == hint.horizontal {
            guard link.origin == previous || link.other == previous, var record = all[i].dict else { continue }
            let origin = link.origin == previous ? point : link.origin
            let other = link.other == previous ? point : link.other
            let end = link.kind == .stem ? link.target : other
            if let end {
                let a = paths[origin.path].nodes[origin.node], b = paths[end.path].nodes[end.node]
                guard hint.horizontal ? a.y != b.y : a.x != b.x else { return false }
            }
            if link.origin == previous { record["origin"] = ref }
            if link.other == previous { record["other1"] = ref }
            all[i] = .dict(record)
        }
        extra["hints"] = .array(all)
        return true
    }

    @discardableResult
    public mutating func removeTrueTypeHints(touching nodes: Set<NodeIndex>) -> Int {
        guard let all = extra["hints"]?.array else { return 0 }
        let gone = Set(trueTypeHints.filter { !nodes.isDisjoint(with: $0.hint.nodes) }.map(\.index))
        guard !gone.isEmpty else { return 0 }
        let kept = all.enumerated().compactMap { gone.contains($0.offset) ? nil : $0.element }
        extra["hints"] = kept.isEmpty ? nil : .array(kept)
        return gone.count
    }
}
