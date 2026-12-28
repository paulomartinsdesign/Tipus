import Foundation

// MARK: - Exact outline bounds

enum CurveBounds {
    /// Bounds of an outline path: line, cubic and (TrueType) quadratic segments,
    /// including curve extremes, not the off-curve handles.
    static func bounds(of path: OutlinePath) -> (minX: Double, minY: Double, maxX: Double, maxY: Double)? {
        guard let start = path.nodes.firstIndex(where: { $0.type.isOnCurve }) else { return nil }
        let nodes = Array(path.nodes[start...] + path.nodes[..<start])
        var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
        func include(_ x: Double, _ y: Double) {
            minX = min(minX, x); maxX = max(maxX, x)
            minY = min(minY, y); maxY = max(maxY, y)
        }
        func cubic(_ p: [CGPointLike]) {
            let ts = extremes(p[0].x, p[1].x, p[2].x, p[3].x) + extremes(p[0].y, p[1].y, p[2].y, p[3].y)
            for t in ts where t > 0 && t < 1 {
                let mt = 1 - t
                include(mt*mt*mt*p[0].x + 3*mt*mt*t*p[1].x + 3*mt*t*t*p[2].x + t*t*t*p[3].x,
                        mt*mt*mt*p[0].y + 3*mt*mt*t*p[1].y + 3*mt*t*t*p[2].y + t*t*t*p[3].y)
            }
        }
        func quad(_ p0: CGPointLike, _ p1: CGPointLike, _ p2: CGPointLike) {
            // Elevated to a cubic, so one extreme-finder serves both.
            cubic([p0, CGPointLike(x: p0.x + 2 * (p1.x - p0.x) / 3, y: p0.y + 2 * (p1.y - p0.y) / 3),
                   CGPointLike(x: p2.x + 2 * (p1.x - p2.x) / 3, y: p2.y + 2 * (p1.y - p2.y) / 3), p2])
        }
        var current = nodes[0].point
        include(current.x, current.y)
        var pending: [CGPointLike] = []
        func segment(to node: Node) {
            include(node.x, node.y)
            switch node.type {
            case .curve where pending.count == 2:
                cubic([current, pending[0], pending[1], node.point])
            case .curve, .qcurve:
                // Quadratic spline with implied on-curve points between handles.
                var start = current
                for (i, control) in pending.enumerated() {
                    let end = i == pending.count - 1 ? node.point
                        : CGPointLike(x: (control.x + pending[i + 1].x) / 2, y: (control.y + pending[i + 1].y) / 2)
                    include(end.x, end.y)
                    quad(start, control, end)
                    start = end
                }
            default:
                break
            }
            pending.removeAll()
            current = node.point
        }
        for node in nodes.dropFirst() {
            if node.type.isOnCurve { segment(to: node) } else { pending.append(node.point) }
        }
        if path.closed && !pending.isEmpty { segment(to: nodes[0]) }
        return minX.isFinite ? (minX, minY, maxX, maxY) : nil
    }

    /// Parameters where the derivative of a cubic Bézier coordinate is zero.
    static func extremes(_ p0: Double, _ p1: Double, _ p2: Double, _ p3: Double) -> [Double] {
        let a = -p0 + 3 * p1 - 3 * p2 + p3
        let b = 2 * (p0 - 2 * p1 + p2)
        let c = p1 - p0
        if abs(a) < 1e-12 { return abs(b) < 1e-12 ? [] : [-c / b] }
        let disc = b * b - 4 * a * c
        guard disc >= 0 else { return [] }
        let r = disc.squareRoot()
        return [(-b + r) / (2 * a), (-b - r) / (2 * a)]
    }
}

extension FontDocument {

    /// The layer's paths plus its components' paths moved into place.
    public func decomposedPaths(of layer: Layer, depth: Int = 0) -> [OutlinePath] {
        let layer = decomposingSmartComponents(in: layer)
        var paths = layer.paths
        guard depth < 8 else { return paths }
        for component in layer.components {
            guard let ref = glyph(named: component.ref),
                  let refLayer = ref.layers.first(where: { $0.layerId == layer.layerId })
                      ?? ref.layers.first(where: { $0.layerId == layer.associatedMasterId })
                      ?? ref.layer(for: layer.layerId) else { continue }
            for var path in decomposedPaths(of: refLayer, depth: depth + 1) {
                for n in path.nodes.indices {
                    let p = component.apply(x: path.nodes[n].x, y: path.nodes[n].y)
                    path.nodes[n].x = p.x
                    path.nodes[n].y = p.y
                }
                paths.append(path)
            }
        }
        return paths
    }

    /// Exact outline bounds (curve extremes), components included.
    public func outlineBounds(of layer: Layer) -> Bounds? {
        let boxes = decomposedPaths(of: layer).compactMap(CurveBounds.bounds)
        guard !boxes.isEmpty else { return nil }
        return Bounds(minX: boxes.map(\.minX).min()!, minY: boxes.map(\.minY).min()!,
                      maxX: boxes.map(\.maxX).max()!, maxY: boxes.map(\.maxY).max()!)
    }

    /// Left sidebearing, right sidebearing and width. Empty layers have 0 sidebearings.
    public func sidebearings(of layer: Layer) -> (left: Double, right: Double, width: Double) {
        guard let b = outlineBounds(of: layer) else { return (0, 0, layer.width) }
        return (b.minX, layer.width - b.maxX, layer.width)
    }

    /// Moves the outline so the left sidebearing becomes `value`; the right one stays.
    public mutating func setLeftSidebearing(_ value: Double, glyph g: Int, layer l: Int) {
        let current = sidebearings(of: glyphs[g].layers[l])
        guard outlineBounds(of: glyphs[g].layers[l]) != nil else { return }
        let dx = value - current.left
        var layer = glyphs[g].layers[l]
        for p in layer.paths.indices {
            for n in layer.paths[p].nodes.indices { layer.paths[p].nodes[n].x += dx }
        }
        for c in layer.components.indices where layer.components[c].transform.count == 6 {
            layer.components[c].transform[4] += dx
        }
        for a in layer.anchors.indices { layer.anchors[a].x += dx }
        layer.width += dx
        glyphs[g].layers[l] = layer
    }

    /// Spacing shortcuts: adds `left` to the left sidebearing (moving the outline)
    /// and `right` to the right one. Shifting the outline inside its width is
    /// `left: d, right: -d`. Layers without outline only change their width.
    public mutating func adjustSidebearings(glyph g: Int, layer l: Int, left: Double, right: Double) {
        guard glyphs.indices.contains(g), glyphs[g].layers.indices.contains(l) else { return }
        guard outlineBounds(of: glyphs[g].layers[l]) != nil else {
            glyphs[g].layers[l].width = max(0, glyphs[g].layers[l].width + left + right)
            return
        }
        let current = sidebearings(of: glyphs[g].layers[l])
        if left != 0 { setLeftSidebearing(current.left + left, glyph: g, layer: l) }
        if right != 0 { setRightSidebearing(current.right + right, glyph: g, layer: l) }
    }

    /// Changes the width so the right sidebearing becomes `value`.
    public mutating func setRightSidebearing(_ value: Double, glyph g: Int, layer l: Int) {
        guard let b = outlineBounds(of: glyphs[g].layers[l]) else { return }
        glyphs[g].layers[l].width = b.maxX + value
    }
}

// MARK: - Metrics keys

public enum MetricSide: Sendable { case left, right, width }

extension FontDocument {

    /// The key in force for a side of a layer: the layer's own, else the glyph's.
    public func metricsKey(_ side: MetricSide, glyph: Glyph, layer: Layer) -> String? {
        switch side {
        case .left: return layer.metricsKeys.left ?? glyph.metricsKeys.left
        case .right: return layer.metricsKeys.right ?? glyph.metricsKeys.right
        case .width: return layer.metricsKeys.width ?? glyph.metricsKeys.width
        }
    }

    /// Value of a metrics key for one side of a layer, or nil when it cannot be
    /// evaluated. Forms: "=a" (same side of a), "=|a" (opposite side of a),
    /// "=|" (this glyph's opposite side), "=40", each optionally followed by
    /// "+n", "-n", "*n" or "/n". References use the same master.
    public func evaluateMetricsKey(_ key: String, side: MetricSide, layer: Layer) -> Double? {
        var text = key.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("=") { text.removeFirst() }
        let opposite = text.hasPrefix("|")
        if opposite { text.removeFirst() }

        // Split off a trailing arithmetic operation; glyph names may contain "-".
        var name = text, op: Character?, operand = 0.0
        for index in text.indices.reversed() where "+-*/".contains(text[index]) {
            let rhs = text[text.index(after: index)...].trimmingCharacters(in: .whitespaces)
            let lhs = String(text[..<index]).trimmingCharacters(in: .whitespaces)
            if let n = Double(rhs), lhs.isEmpty || glyph(named: lhs) != nil || Double(lhs) != nil {
                name = lhs
                op = text[index]
                operand = n
                break
            }
        }

        let base: Double
        if let constant = Double(name), !opposite {
            base = constant
        } else if name.isEmpty {
            guard opposite, side != .width else { return nil }
            let own = sidebearings(of: layer)
            base = side == .left ? own.right : own.left
        } else {
            guard let ref = glyph(named: name) else { return nil }
            let refLayer = ref.layers.first { $0.layerId == layer.layerId }
                ?? ref.layers.first { $0.layerId == layer.associatedMasterId } ?? ref.layer(for: layer.layerId)
            guard let refLayer else { return nil }
            let m = sidebearings(of: refLayer)
            switch (side, opposite) {
            case (.left, false): base = m.left
            case (.left, true): base = m.right
            case (.right, false): base = m.right
            case (.right, true): base = m.left
            case (.width, _): base = m.width
            }
        }
        switch op {
        case "+": return base + operand
        case "-": return base - operand
        case "*": return base * operand
        case "/": return operand == 0 ? nil : base / operand
        default: return base
        }
    }

    /// Applies the metrics keys of one glyph in every layer. Returns the keys
    /// that could not be evaluated.
    @discardableResult
    public mutating func applyMetricsKeys(glyph g: Int) -> [String] {
        var failed: [String] = []
        for l in glyphs[g].layers.indices {
            let glyph = glyphs[g]
            if let key = metricsKey(.left, glyph: glyph, layer: glyph.layers[l]) {
                if let v = evaluateMetricsKey(key, side: .left, layer: glyph.layers[l]) {
                    setLeftSidebearing(v, glyph: g, layer: l)
                } else { failed.append(key) }
            }
            if let key = metricsKey(.width, glyph: glyph, layer: glyphs[g].layers[l]) {
                if let v = evaluateMetricsKey(key, side: .width, layer: glyphs[g].layers[l]) {
                    glyphs[g].layers[l].width = v
                } else { failed.append(key) }
            } else if let key = metricsKey(.right, glyph: glyph, layer: glyphs[g].layers[l]) {
                if let v = evaluateMetricsKey(key, side: .right, layer: glyphs[g].layers[l]) {
                    setRightSidebearing(v, glyph: g, layer: l)
                } else { failed.append(key) }
            }
        }
        return failed
    }

    /// Applies every glyph's metrics keys, repeating so chains (b → a → n)
    /// settle. Returns "glyph: key" for keys that could not be evaluated.
    @discardableResult
    public mutating func applyAllMetricsKeys() -> [String] {
        var failed: [String] = []
        for pass in 0..<6 {
            let before = glyphs
            var failedThisPass: [String] = []
            for g in glyphs.indices where !glyphs[g].metricsKeys.isEmpty
                || glyphs[g].layers.contains(where: { !$0.metricsKeys.isEmpty }) {
                failedThisPass += applyMetricsKeys(glyph: g).map { "\(glyphs[g].name): \($0)" }
            }
            failed = failedThisPass
            if glyphs == before || pass == 5 { break }
        }
        return failed
    }
}

extension FontDocument {
    /// Master layers whose sidebearings or width differ from what their metrics
    /// keys give (by more than `tolerance` units), as "glyph (master)".
    public func outdatedMetricsKeys(tolerance: Double = 0.5) -> [String] {
        outdatedMetricsLayers(tolerance: tolerance).map { g, l in
            let layer = glyphs[g].layers[l]
            let master = masters.first { $0.id == layer.layerId }?.name ?? layer.layerId
            return "\(glyphs[g].name) (\(master))"
        }
    }

    /// Indices of the glyphs whose layer for `masterID` has outdated metrics keys.
    public func outdatedMetricsGlyphs(masterID: String, tolerance: Double = 0.5) -> Set<Int> {
        Set(outdatedMetricsLayers(tolerance: tolerance).filter { glyphs[$0.0].layers[$0.1].layerId == masterID }.map(\.0))
    }

    /// (glyph, layer) indices of master layers with outdated metrics keys.
    func outdatedMetricsLayers(tolerance: Double) -> [(Int, Int)] {
        // Most fonts have no metrics keys at all: skip the whole-font update then.
        guard glyphs.contains(where: { $0.metricsKeys != MetricsKeys() || $0.layers.contains { $0.metricsKeys != MetricsKeys() } })
        else { return [] }
        var updated = self
        updated.applyAllMetricsKeys()
        var result: [(Int, Int)] = []
        for (g, glyph) in glyphs.enumerated() {
            for (l, layer) in glyph.layers.enumerated() where layer.isMasterLayer {
                let before = sidebearings(of: layer), after = updated.sidebearings(of: updated.glyphs[g].layers[l])
                if abs(before.left - after.left) > tolerance || abs(before.right - after.right) > tolerance
                    || abs(before.width - after.width) > tolerance {
                    result.append((g, l))
                }
            }
        }
        return result
    }
}

extension FontDocument {
    /// Never report a successful export of contours that the bounded renderers would omit.
    func checkComponentDepth() throws {
        var completed: [String: Int] = [:]
        var visiting = Set<String>()
        func height(_ glyph: Glyph, depth: Int) throws -> Int {
            guard depth <= 8 else { throw OutputError("Componentes com mais de oito níveis em \(glyph.name). Decomponha a cadeia antes de exportar.") }
            if let known = completed[glyph.name] { return known }
            guard visiting.insert(glyph.name).inserted else {
                throw OutputError("Referência circular de componentes em \(glyph.name).")
            }
            defer { visiting.remove(glyph.name) }
            var h = 0
            for layer in glyph.layers {
                for component in layer.components {
                    guard let child = self.glyph(named: component.ref) else { continue }
                    h = max(h, try height(child, depth: depth + 1) + 1)
                    if h + depth > 8 { throw OutputError("Mais de oito níveis de componentes em \(glyph.name). Decomponha a cadeia antes de exportar.") }
                }
            }
            completed[glyph.name] = h
            return h
        }
        for glyph in glyphs where glyph.export { _ = try height(glyph, depth: 0) }
    }
}
