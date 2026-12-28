import AppKit
import TipusCore

/// Edits refer to the original indices for the entire drag. Only mouse-up
/// commits a change, so crossing several contours is a single undo step.
final class EraserGesture {
    let original: Layer
    let document: UUID
    let glyphIndex: Int
    let background: Bool
    let option: Bool
    var previous: CGPoint
    var preview: Layer?
    var hits = Set<NodeRef>()
    var marks = [CGPoint]()
    private let radius: CGFloat
    private let segments: [[EraserSegment]]

    init(session: FontSession, layer: Layer, point: CGPoint, option: Bool, scale: CGFloat) {
        original = layer
        document = session.editingContextID
        glyphIndex = session.currentGlyphIndex
        background = session.editingBackground
        self.option = option
        previous = point
        let radius = 6 / max(scale, 0.02)
        self.radius = radius
        segments = option ? layer.paths.map { EraserSegment.list(for: $0, radius: radius) } : []
    }

    func matches(_ session: FontSession) -> Bool {
        session.editingContextID == document && session.currentGlyphIndex == glyphIndex &&
            session.editingBackground == background && session.currentLayer == original
    }

    func visit(_ point: CGPoint) {
        let a = previous
        previous = point
        let dx = point.x - a.x, dy = point.y - a.y
        let lengthSquared = dx * dx + dy * dy
        let initialCount = hits.count
        for (p, path) in original.paths.enumerated() {
            if option {
                let box = CGRect(x: min(a.x, point.x) - radius, y: min(a.y, point.y) - radius,
                                 width: abs(dx) + 2 * radius, height: abs(dy) + 2 * radius)
                for segment in segments[p] {
                    let ref = NodeRef(path: p, node: segment.end)
                    guard !hits.contains(ref), let stroke = segment.stroke,
                          box.intersects(stroke.boundingBox) else { continue }
                    // Sweep between consecutive events, including the initial click.
                    let steps = max(1, Int(min(2048, ceil(hypot(dx, dy) / radius))))
                    for i in 0...steps {
                        let t = CGFloat(i) / CGFloat(steps)
                        let sample = CGPoint(x: a.x + dx * t, y: a.y + dy * t)
                        if stroke.contains(sample) {
                            hits.insert(ref)
                            marks.append(sample)
                            break
                        }
                    }
                }
            } else {
                for (n, node) in path.nodes.enumerated() {
                    let ref = NodeRef(path: p, node: n)
                    guard !hits.contains(ref) else { continue }
                    let u = node.x - a.x, v = node.y - a.y
                    let t = lengthSquared == 0 ? 0 : max(0, min(1, (dx * u + dy * v) / lengthSquared))
                    guard hypot(u - t * dx, v - t * dy) <= radius else { continue }
                    hits.insert(ref)
                    marks.append(CGPoint(x: node.x, y: node.y))
                }
            }
        }
        if hits.count != initialCount {
            preview = Self.removing(hits, from: original, breakPaths: option)
        }
    }

    /// Rebuild paths in place, including the position of each split outline
    /// among components. Retain path attributes and untouched node metadata.
    static func removing(_ hits: Set<NodeRef>, from layer: Layer, breakPaths: Bool) -> Layer {
        let byPath = Dictionary(grouping: hits, by: \.path)
        var updated = layer
        for p in byPath.keys.sorted(by: >) where layer.paths.indices.contains(p) {
            let source = layer.paths[p]
            let indices = Set((byPath[p] ?? []).map(\.node))
            let pieces: [OutlinePath]
            if breakPaths {
                pieces = EraserSegment.pieces(of: source, omitting: indices)
            } else {
                var path = source.deletingNodes(indices)
                path.extra = source.extra
                // On a mixed outline, deleting a join can leave the first
                // control of a former cubic in front of a line endpoint.
                // A surviving single control represents a quadratic segment.
                if !path.closed && !path.nodes.isEmpty { path.nodes[0].type = .line }
                for edge in EraserSegment.list(for: path) {
                    if edge.controls.isEmpty {
                        if path.nodes[edge.end].type != .line { path.nodes[edge.end].smooth = false }
                        path.nodes[edge.end].type = .line
                    } else if path.nodes[edge.end].type != .qcurve {
                        path.nodes[edge.end].type = edge.controls.count == 2 ? .curve : .qcurve
                    }
                }
                pieces = path.nodes.isEmpty ? [] : [path]
            }
            if let order = updated.validShapeOrder {
                var position = -1
                updated.shapeOrder = order.map { character -> String in
                    if character == "P" { position += 1 }
                    return character == "P" && position == p ? String(repeating: "P", count: pieces.count) : String(character)
                }.joined()
            }
            updated.paths.replaceSubrange(p...p, with: pieces)
        }
        return updated
    }
}

/// Each edge owns its controls and is identified by its incoming endpoint.
private struct EraserSegment {
    let start: Int
    let end: Int
    let controls: [Int]
    var stroke: CGPath?

    static func list(for path: OutlinePath, radius: CGFloat? = nil) -> [Self] {
        let points = path.nodes.indices.filter { path.nodes[$0].type.isOnCurve }
        guard let first = points.first else { return [] }
        let ends = Array(points.dropFirst()) + (path.closed ? [first] : [])
        return zip(points, ends).map { i, j in
            let controls = i < j ? Array((i + 1)..<j) : Array((i + 1)..<path.nodes.count) + Array(0..<j)
            var segment = Self(start: i, end: j, controls: controls)
            if let radius {
                var start = path.nodes[i]
                start.type = .line
                let nodes = [start] + controls.map { path.nodes[$0] } + [path.nodes[j]]
                segment.stroke = GlyphPathBuilder.path(for: OutlinePath(nodes: nodes))?
                    .copy(strokingWithWidth: 2 * radius, lineCap: .round, lineJoin: .round, miterLimit: 1)
            }
            return segment
        }
    }

    static func pieces(of source: OutlinePath, omitting ends: Set<Int>) -> [OutlinePath] {
        var edges = list(for: source)
        guard let cut = edges.firstIndex(where: { ends.contains($0.end) }) else { return [source] }
        if source.closed {
            edges = Array(edges[(cut + 1)...]) + Array(edges[...cut])
        }
        var pieces = [OutlinePath]()
        var nodes = [Node]()
        func finish() {
            guard !nodes.isEmpty else { return }
            nodes[nodes.count - 1].smooth = false
            var path = source
            path.nodes = nodes
            path.closed = false
            pieces.append(path)
            nodes.removeAll()
        }
        for edge in edges {
            if ends.contains(edge.end) { finish(); continue }
            if nodes.isEmpty {
                var first = source.nodes[edge.start]
                first.type = .line
                first.smooth = false
                nodes.append(first)
            }
            nodes += edge.controls.map { source.nodes[$0] }
            nodes.append(source.nodes[edge.end])
        }
        finish()
        return pieces
    }
}

extension EditorView {
    func eraserDown(_ point: CGPoint, option: Bool) {
        guard let layer = session.currentLayer else { return }
        eraserGesture = EraserGesture(session: session, layer: layer, point: point, option: option, scale: scale)
        eraserDrag(point)
    }

    func eraserDrag(_ point: CGPoint) {
        guard let gesture = eraserGesture else { return }
        guard gesture.matches(session) else { eraserGesture = nil; needsDisplay = true; return }
        gesture.visit(point)
        needsDisplay = true
    }

    func eraserUp(_ point: CGPoint) {
        eraserDrag(point)
        let result = eraserGesture?.preview
        eraserGesture = nil
        if let result { commitErasure(result) }
        needsDisplay = true
    }

    private func commitErasure(_ layer: Layer) {
        guard layer != session.currentLayer else { return }
        session.selection.removeAll()
        session.selectedComponents.removeAll()
        session.selectedAnchors.removeAll()
        session.selectedGuides.removeAll()
        session.mutateCurrentLayer { $0 = layer }
    }

    @discardableResult
    func eraseSelectedSegments() -> Bool {
        guard let layer = session.currentLayer, !session.selection.isEmpty else { return false }
        var hits = Set<NodeRef>()
        for (p, refs) in Dictionary(grouping: session.selection, by: \.path) where layer.paths.indices.contains(p) {
            let selected = Set(refs.map(\.node))
            let edges = EraserSegment.list(for: layer.paths[p])
            var paired = Set<Int>()
            for edge in edges where (selected.contains(edge.start) && selected.contains(edge.end)) ||
                edge.controls.contains(where: selected.contains) {
                hits.insert(NodeRef(path: p, node: edge.end))
                paired.insert(edge.start)
                paired.insert(edge.end)
            }
            let single = selected.subtracting(paired)
            for edge in edges where single.contains(edge.start) || single.contains(edge.end) {
                hits.insert(NodeRef(path: p, node: edge.end))
            }
        }
        guard !hits.isEmpty else { return false }
        commitErasure(EraserGesture.removing(hits, from: layer, breakPaths: true))
        needsDisplay = true
        return true
    }

    func drawEraser() {
        guard let gesture = eraserGesture else { return }
        let crosses = NSBezierPath()
        for mark in gesture.marks {
            let p = toView(mark)
            crosses.move(to: CGPoint(x: p.x - 3, y: p.y - 3))
            crosses.line(to: CGPoint(x: p.x + 3, y: p.y + 3))
            crosses.move(to: CGPoint(x: p.x + 3, y: p.y - 3))
            crosses.line(to: CGPoint(x: p.x - 3, y: p.y + 3))
        }
        NSColor.systemBlue.setStroke()
        crosses.lineWidth = 1.2
        crosses.stroke()
    }
}
