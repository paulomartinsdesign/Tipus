import Foundation

/// A TrueType outline point: on-curve, or a quadratic off-curve control point.
public struct QuadPoint: Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var onCurve: Bool

    public init(x: Double, y: Double, onCurve: Bool) {
        self.x = x
        self.y = y
        self.onCurve = onCurve
    }

    init(_ p: CGPointLike, onCurve: Bool) {
        self.init(x: p.x, y: p.y, onCurve: onCurve)
    }
}

extension FontDocument {

    /// Quadratic contours (font units) for TrueType export, with components decomposed.
    /// Cubic segments go through cu2qu with `maxError` units of tolerance
    /// (default 1/1000 em, the same default fontmake uses).
    public func quadraticContours(for glyph: Glyph, masterID: String,
                                  maxError: Double? = nil) -> [[QuadPoint]] {
        guard let layer = glyph.layer(for: masterID) else { return [] }
        return quadraticContours(of: layer, masterID: masterID, maxError: maxError)
    }

    /// Contours of a layer of a master; with `paletteIndex`, components draw
    /// their glyph's palette layer with that index (color layer glyphs).
    public func quadraticContours(of layer: Layer, masterID: String, paletteIndex: Int? = nil,
                                  maxError: Double? = nil) -> [[QuadPoint]] {
        let tolerance = maxError ?? Double(unitsPerEm) / 1000
        var result: [[QuadPoint]] = []
        appendQuadraticContours(layer: layer, masterID: masterID, paletteIndex: paletteIndex,
                                tolerance: tolerance, into: &result, depth: 0)
        return result
    }

    private func appendQuadraticContours(layer: Layer, masterID: String? = nil, paletteIndex: Int? = nil,
                                         tolerance: Double, into result: inout [[QuadPoint]], depth: Int) {
        // Corner components erase open corners themselves (and only once).
        for path in pathsApplyingCorners(of: layer) ?? layer.paths.map({ $0.erasingOpenCorners() }) {
            let contour = QuadraticConverter.contour(from: path, maxError: tolerance)
            if !contour.isEmpty { result.append(contour) }
        }
        guard depth < 8 else { return }
        for component in layer.components {
            let master = masterID ?? layer.layerId
            guard let ref = glyph(named: component.ref),
                  let refLayer = paletteIndex.flatMap({ paletteComponentLayer(ref, masterID: master, paletteIndex: $0) })
                    ?? ref.layer(for: master) else { continue }
            var sub: [[QuadPoint]] = []
            appendQuadraticContours(layer: refLayer, masterID: master, paletteIndex: paletteIndex,
                                    tolerance: tolerance, into: &sub, depth: depth + 1)
            // A mirrored component flips its contours' direction; flip them back.
            let t = component.transform.count == 6 ? component.transform : [1, 0, 0, 1, 0, 0]
            let mirrored = t[0] * t[3] - t[1] * t[2] < 0
            for contour in sub {
                let moved = contour.map {
                    QuadPoint(component.apply(x: $0.x, y: $0.y), onCurve: $0.onCurve)
                }
                result.append(mirrored ? QuadraticConverter.reversed(moved) : moved)
            }
        }
    }
}

/// Converts one outline path to a TrueType contour.
public enum QuadraticConverter {

    public static func contour(from path: OutlinePath, maxError: Double) -> [QuadPoint] {
        guard let start = path.nodes.firstIndex(where: { $0.type.isOnCurve }) else {
            // A closed TrueType contour may consist of off-curve points only.
            guard path.closed, path.nodes.count >= 2 else { return [] }
            return path.nodes.map { QuadPoint($0.point, onCurve: false) }
        }
        let ordered = Array(path.nodes[start...]) + Array(path.nodes[..<start])

        var points = [QuadPoint(ordered[0].point, onCurve: true)]
        var current = ordered[0].point
        var pending: [Node] = []

        /// Points of the segment from `current` to `end`, end point included.
        func segment(to end: Node) -> [QuadPoint] {
            defer { pending.removeAll() }
            let endPoint = QuadPoint(end.point, onCurve: true)
            switch end.type {
            case .curve where pending.count == 2:
                let cubic = [current, pending[0].point, pending[1].point, end.point]
                let spline = (try? Cu2Qu.curveToQuadratic(cubic, maxError: maxError))
                    ?? fallbackQuadratic(cubic)
                return spline.dropFirst().dropLast().map { QuadPoint($0, onCurve: false) } + [endPoint]
            case .curve, .qcurve:
                // One handle is already quadratic; qcurve off-curves pass through.
                return pending.map { QuadPoint($0.point, onCurve: false) } + [endPoint]
            case .line, .offcurve:
                return [endPoint]
            }
        }

        for node in ordered.dropFirst() {
            if node.type.isOnCurve {
                points += segment(to: node)
                current = node.point
            } else {
                pending.append(node)
            }
        }

        if path.closed && !pending.isEmpty {
            // Off-curves after the last on-curve close the contour into the start point.
            points += segment(to: ordered[0]).dropLast()
        }
        return points
    }

    /// The contour in the opposite direction, still starting on an on-curve point.
    public static func reversed(_ contour: [QuadPoint]) -> [QuadPoint] {
        let c = Array(contour.reversed())
        guard let start = c.lastIndex(where: { $0.onCurve }) else { return c }
        return Array(c[start...] + c[..<start])
    }

    /// Single quadratic with the averaged handle, used only if cu2qu gives up.
    private static func fallbackQuadratic(_ cubic: [CGPointLike]) -> [CGPointLike] {
        let mid = CGPointLike(x: (3 * (cubic[1].x + cubic[2].x) - cubic[0].x - cubic[3].x) / 4,
                              y: (3 * (cubic[1].y + cubic[2].y) - cubic[0].y - cubic[3].y) / 4)
        return [cubic[0], mid, cubic[3]]
    }
}
