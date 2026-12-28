import AppKit
import TipusCore

struct DrawingContext: Equatable {
    let document: UUID
    let glyph: Int
    let layer: String?
    let background: Bool

    init(_ session: FontSession) {
        document = session.editingContextID
        glyph = session.currentGlyphIndex
        layer = session.currentLayer?.layerId
        background = session.editingBackground
    }
}

extension EditorView.Tool {
    var selectsNodes: Bool {
        switch self {
        case .select, .lasso, .allLayers, .superTool, .instructor: return true
        default: return false
        }
    }
}

extension EditorView {
    func lassoPath() -> NSBezierPath? {
        guard let start = lassoPoints.first else { return nil }
        let path = NSBezierPath()
        path.move(to: start)
        for point in lassoPoints.dropFirst() { path.line(to: point) }
        path.close()
        path.windingRule = .evenOdd
        return path
    }

    func nearestCrossing(_ layer: Layer, from node: Node) -> CGPointLike? {
        guard let box = session.font.outlineBounds(of: layer) else { return nil }
        let x = node.x, y = node.y
        let probes = [(CGPointLike(x: box.minX - 1, y: y), CGPointLike(x: box.maxX + 1, y: y)),
                      (CGPointLike(x: x, y: box.minY - 1), CGPointLike(x: x, y: box.maxY + 1))]
        func distance(_ p: CGPointLike) -> Double { hypot(p.x - x, p.y - y) }
        return probes.flatMap { session.font.measureCrossings(layer: layer, from: $0.0, to: $0.1) }
            .filter { distance($0) > 0.01 }.min { distance($0) < distance($1) }
    }

    func drawLocalMeasurement(_ layer: Layer) {
        guard let ref = hoverNode ?? (session.selection.count == 1 ? session.selection.first : nil),
              layer.paths.indices.contains(ref.path), layer.paths[ref.path].nodes.indices.contains(ref.node) else { return }
        let node = layer.paths[ref.path].nodes[ref.node]
        guard node.type.isOnCurve, let end = nearestCrossing(layer, from: node) else { return }
        let a = toView(node.point), b = toView(end)
        let line = NSBezierPath()
        line.move(to: a)
        line.line(to: b)
        line.setLineDash([3, 2], count: 2, phase: 0)
        NSColor.controlAccentColor.setStroke()
        line.stroke()
        let distance = GlyphsFile.number((hypot(end.x - node.x, end.y - node.y) * 10).rounded() / 10)
        let text = " \(distance) " as NSString
        let style: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.controlAccentColor, .backgroundColor: UI.canvasBackground
        ]
        let size = text.size(withAttributes: style)
        text.draw(at: CGPoint(x: (a.x + b.x - size.width) / 2, y: (a.y + b.y - size.height) / 2), withAttributes: style)
    }
}

extension FontSession {
    /// Mouse tracking and arrow keys share the caller's one undo snapshot.
    /// Skip backup layers, different node topologies and unrelated components.
    func moveOtherLayers(dx: Double, dy: Double, flags: NSEvent.ModifierFlags,
                         segment: (path: Int, end: Int)? = nil, includeCurrent: Bool = false) {
        guard !editingBackground, let source = currentLayer, let current = currentLayerIndex else { return }
        let masters = Set(font.masters.map(\.id))
        let nodes = selection.map { ($0.path, $0.node) }
        let names = Set(selectedAnchors.compactMap { source.anchors.indices.contains($0) ? source.anchors[$0].name : nil })
        let handlesOnly = !selection.isEmpty && selection.allSatisfy {
            source.paths.indices.contains($0.path) && source.paths[$0.path].nodes.indices.contains($0.node)
                && source.paths[$0.path].nodes[$0.node].type == .offcurve
        }
        for i in font.glyphs[currentGlyphIndex].layers.indices {
            var layer = font.glyphs[currentGlyphIndex].layers[i]
            if i == current {
                guard includeCurrent else { continue }
                layer.moveGuides(selectedGuides, dx: dx, dy: dy)
            } else {
                guard masters.contains(layer.layerId), source.paths.count == layer.paths.count,
                      zip(source.paths, layer.paths).allSatisfy({
                          $0.closed == $1.closed && $0.nodes.map(\.type) == $1.nodes.map(\.type)
                      }) else { continue }
            }
            if let segment {
                layer.dragCurveSegment(path: segment.path, end: segment.end, dx: dx, dy: dy, keepDirection: flags.contains(.option))
            } else if flags.contains([.option, .control]) {
                layer.nudgeNodes(nodes, dx: dx, dy: dy)
            } else if flags.contains(.option), handlesOnly {
                layer.nudgeHandlesKeepingDirection(nodes, dx: dx, dy: dy)
            } else {
                layer.moveNodes(nodes, dx: dx, dy: dy, handles: !flags.contains(.option))
            }
            let components = selectedComponents.filter {
                source.components.indices.contains($0) && layer.components.indices.contains($0)
                    && layer.components[$0].ref == source.components[$0].ref
            }
            layer.moveComponents(components, dx: dx, dy: dy)
            layer.moveAnchors(Set(layer.anchors.indices.filter { names.contains(layer.anchors[$0].name) }), dx: dx, dy: dy)
            font.glyphs[currentGlyphIndex].layers[i] = layer
        }
    }
}

extension OutlinePath {
    /// A quadratic span can have several controls joined by implied nodes.
    /// Keep those nodes implicit and select only the stored records, even
    /// when the segment straddles the first node of a closed contour.
    func quadraticSpan(endingAt end: Int) -> [Int]? {
        guard nodes.indices.contains(end), nodes[end].type == .qcurve else { return nil }
        var indices = [end], i = end
        while indices.count < nodes.count {
            guard i > 0 || closed else { return nil }
            i = (i + nodes.count - 1) % nodes.count
            indices.append(i)
            if nodes[i].type.isOnCurve { return indices.reversed() }
        }
        return nil
    }

    func quadraticStroke(indices: [Int]) -> CGPath? {
        GlyphPathBuilder.path(for: OutlinePath(closed: false, nodes: indices.map { nodes[$0] }))
    }
}

extension EditorView {
    /// Pen insertion needs a parameter along the segment. Selection can
    /// additionally hit-test TrueType spans against the actual drawn stroke.
    func selectableSegment(at point: CGPoint, tolerance: CGFloat = 5) -> (path: Int, end: Int)? {
        if let hit = hitSegment(at: point, tolerance: tolerance) { return (hit.path, hit.end) }
        guard let layer = session.currentLayer else { return nil }
        for (index, path) in layer.paths.enumerated() {
            for i in path.nodes.indices where path.nodes[i].type == .qcurve {
                guard let indices = path.quadraticSpan(endingAt: i),
                      let stroke = path.quadraticStroke(indices: indices) else { continue }
                let area = stroke.copy(strokingWithWidth: 2 * tolerance / scale, lineCap: .round, lineJoin: .round, miterLimit: 1)
                if area.contains(point) { return (index, i) }
            }
        }
        return nil
    }
}
