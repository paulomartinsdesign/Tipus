import Foundation

/// Manual PostScript hints of a layer, as the Glyphs file keeps them in the
/// layer's `hints` (GlyphsSDK format v3 spec, `hint` object): a stem between
/// two nodes (`type = Stem`, `origin`/`target` index paths, `horizontal = 1`
/// for a horizontal stem), or a ghost hint on one node (`TopGhost` with
/// `target = down`, `BottomGhost` with `target = up`; always horizontal).
/// Other hints (corner and cap components, TrueType instructions) are left
/// as they are.
public struct PostScriptHint: Equatable, Sendable {
    public enum Kind: String, Sendable { case stem = "Stem", topGhost = "TopGhost", bottomGhost = "BottomGhost" }

    public var kind: Kind
    /// A horizontal hint controls y values (a horizontal stem); vertical, x.
    public var horizontal: Bool
    /// Path and node indices (paths counted among the layer's paths).
    public var origin: (path: Int, node: Int)
    /// The other node of a stem.
    public var target: (path: Int, node: Int)?

    public init(kind: Kind, horizontal: Bool, origin: (path: Int, node: Int), target: (path: Int, node: Int)? = nil) {
        self.kind = kind
        self.horizontal = horizontal
        self.origin = origin
        self.target = target
    }

    public static func == (a: PostScriptHint, b: PostScriptHint) -> Bool {
        a.kind == b.kind && a.horizontal == b.horizontal && a.origin == b.origin
            && a.target?.path == b.target?.path && a.target?.node == b.target?.node
    }
}

extension Layer {

    private static func kind(_ hint: [String: PlistValue]) -> PostScriptHint.Kind? {
        let type = (hint["type"]?.text ?? "").uppercased()
        // Glyphs 2 files may leave the type out of a stem.
        if type.isEmpty { return hint["target"] != nil && hint["name"] == nil ? .stem : nil }
        return [PostScriptHint.Kind.stem, .topGhost, .bottomGhost].first { $0.rawValue.uppercased() == type }
    }

    private func nodeRef(_ value: PlistValue?) -> (path: Int, node: Int)? {
        let numbers = FontDocument.numbers(value)
        guard numbers.count == 2, let shape = Int(exactly: numbers[0]), let node = Int(exactly: numbers[1]),
              let p = pathIndex(forShape: shape), paths.indices.contains(p), paths[p].nodes.indices.contains(node)
        else { return nil }
        return (p, node)
    }

    private func indexPath(_ ref: (path: Int, node: Int)) -> PlistValue {
        .array([.number(String(shapeIndex(forPath: ref.path))), .number(String(ref.node))])
    }

    /// The layer's stem and ghost hints, with their position in `hints`.
    public var postScriptHints: [(index: Int, hint: PostScriptHint)] {
        (extra["hints"]?.array ?? []).enumerated().compactMap { i, value in
            guard let d = value.dict, let kind = Self.kind(d), let origin = nodeRef(d["origin"]) else { return nil }
            if kind == .stem {
                guard let target = nodeRef(d["target"]) else { return nil }
                return (i, PostScriptHint(kind: .stem, horizontal: d["horizontal"]?.text == "1", origin: origin, target: target))
            }
            return (i, PostScriptHint(kind: kind, horizontal: true, origin: origin))
        }
    }

    /// The coordinates a hint covers: y values for a horizontal hint, x for a
    /// vertical one, low to high. A ghost covers 20 units into the glyph from
    /// its node (below a top ghost, above a bottom ghost).
    public func hintSpan(_ hint: PostScriptHint) -> (low: Double, high: Double)? {
        func value(_ ref: (path: Int, node: Int)) -> Double {
            let n = paths[ref.path].nodes[ref.node]
            return hint.horizontal ? n.y : n.x
        }
        guard paths.indices.contains(hint.origin.path), paths[hint.origin.path].nodes.indices.contains(hint.origin.node)
        else { return nil }
        let a = value(hint.origin)
        switch hint.kind {
        case .stem:
            guard let t = hint.target, paths.indices.contains(t.path), paths[t.path].nodes.indices.contains(t.node)
            else { return nil }
            let b = value(t)
            return (min(a, b), max(a, b))
        case .topGhost: return (a - 20, a)
        case .bottomGhost: return (a, a + 20)
        }
    }

    /// Adds a stem hint between two nodes (an existing identical stem is not
    /// repeated). Returns whether one was added.
    @discardableResult
    public mutating func addStemHint(horizontal: Bool, from a: (path: Int, node: Int), to b: (path: Int, node: Int)) -> Bool {
        guard paths.indices.contains(a.path), paths.indices.contains(b.path),
              paths[a.path].nodes.indices.contains(a.node), paths[b.path].nodes.indices.contains(b.node),
              a != b else { return false }
        // Origin is the lower (or more left) node, as the stem's start.
        let na = paths[a.path].nodes[a.node], nb = paths[b.path].nodes[b.node]
        let (origin, target) = (horizontal ? na.y <= nb.y : na.x <= nb.x) ? (a, b) : (b, a)
        let hint = PostScriptHint(kind: .stem, horizontal: horizontal, origin: origin, target: target)
        guard !postScriptHints.contains(where: { $0.hint == hint }) else { return false }
        var d: [String: PlistValue] = ["type": .string("Stem"), "origin": indexPath(origin), "target": indexPath(target)]
        if horizontal { d["horizontal"] = .number("1") }
        extra["hints"] = .array((extra["hints"]?.array ?? []) + [.dict(d)])
        return true
    }

    /// Adds a ghost hint on one node: a top ghost when the node is in the
    /// upper half of the layer's outline, else a bottom ghost.
    @discardableResult
    public mutating func addGhostHint(at ref: (path: Int, node: Int)) -> Bool {
        guard paths.indices.contains(ref.path), paths[ref.path].nodes.indices.contains(ref.node) else { return false }
        let ys = paths.flatMap(\.nodes).map(\.y)
        let middle = ((ys.min() ?? 0) + (ys.max() ?? 0)) / 2
        let top = paths[ref.path].nodes[ref.node].y > middle
        let kind: PostScriptHint.Kind = top ? .topGhost : .bottomGhost
        guard !postScriptHints.contains(where: { $0.hint.kind == kind && $0.hint.origin == ref }) else { return false }
        let d: [String: PlistValue] = ["type": .string(kind.rawValue), "horizontal": .number("1"),
                                        "origin": indexPath(ref), "target": .string(top ? "down" : "up")]
        extra["hints"] = .array((extra["hints"]?.array ?? []) + [.dict(d)])
        return true
    }

    /// After the paths were rebuilt (overlaps removed, corners applied), the
    /// stem and ghost hints of `old` point at the nodes now at the same
    /// positions (or the same height for a horizontal hint, the same x for a
    /// vertical one); a hint with no such node is dropped. Other hints stay.
    public mutating func remapPostScriptHints(from old: Layer) {
        guard let all = old.extra["hints"]?.array else { return }
        // The node at the same place, else (a hint only measures one axis) the
        // nearest on-curve node at the same height (horizontal) or x (vertical).
        func find(_ ref: (path: Int, node: Int), horizontal: Bool) -> (path: Int, node: Int)? {
            let p = old.paths[ref.path].nodes[ref.node]
            var best: (ref: (path: Int, node: Int), distance: Double)?
            for (i, path) in paths.enumerated() {
                for (j, n) in path.nodes.enumerated() where n.type.isOnCurve {
                    let same = horizontal ? abs(n.y - p.y) < 0.01 : abs(n.x - p.x) < 0.01
                    guard same else { continue }
                    let distance = horizontal ? abs(n.x - p.x) : abs(n.y - p.y)
                    if best == nil || distance < best!.distance { best = ((i, j), distance) }
                }
            }
            return best?.ref
        }
        let known = Dictionary(old.postScriptHints.map { ($0.index, $0.hint) }) { first, _ in first }
        var kept: [PlistValue] = []
        for (i, value) in all.enumerated() {
            guard let hint = known[i], var d = value.dict else {
                // Not a PostScript stem or ghost (or unreadable): only those are remapped.
                if Self.kind(value.dict ?? [:]) == nil { kept.append(value) }
                continue
            }
            guard let origin = find(hint.origin, horizontal: hint.horizontal) else { continue }
            d["origin"] = indexPath(origin)
            if let target = hint.target {
                guard let t = find(target, horizontal: hint.horizontal) else { continue }
                d["target"] = indexPath(t)
            }
            kept.append(.dict(d))
        }
        extra["hints"] = kept.isEmpty ? nil : .array(kept)
    }

    /// Removes the stem and ghost hints that touch any of the given nodes
    /// (all of them when `nodes` is nil). Returns how many went.
    @discardableResult
    public mutating func removePostScriptHints(touching nodes: [(path: Int, node: Int)]? = nil) -> Int {
        let hints = postScriptHints
        let gone = Set(hints.filter { item in
            guard let nodes else { return true }
            return nodes.contains { n in n == item.hint.origin || (item.hint.target.map { t in n == t } ?? false) }
        }.map(\.index))
        guard !gone.isEmpty, let all = extra["hints"]?.array else { return 0 }
        let kept = all.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
        extra["hints"] = kept.isEmpty ? nil : .array(kept)
        return gone.count
    }
}
