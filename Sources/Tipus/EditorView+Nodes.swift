import AppKit
import TipusCore

extension EditorView {
    func setSelectedNodesSmooth(_ smooth: Bool) {
        let refs = session.selection
        session.mutateCurrentLayer { layer in
            for r in refs where layer.paths.indices.contains(r.path) && layer.paths[r.path].nodes.indices.contains(r.node)
                && layer.paths[r.path].nodes[r.node].type.isOnCurve {
                if smooth {
                    layer.paths[r.path].makeSmooth(at: r.node)
                } else {
                    layer.paths[r.path].nodes[r.node].smooth = false
                }
            }
        }
        needsDisplay = true
    }

    /// Use screen coordinates throughout. Zooming the glyph shouldn't make
    /// its points, direction marker or handle lines any heavier.
    func drawNodes(layer: Layer) {
        drawSelectedEdges(layer: layer)
        let highlighted = showBounds && tool.selectsNodes ? session.sizingNodes(in: layer) : session.selection
        let handles = NSBezierPath()
        for path in layer.paths where showHandles && path.nodes.count > 1 {
            let nodes = path.nodes
            for i in nodes.indices {
                let j = i + 1
                guard j < nodes.count || path.closed else { continue }
                let a = nodes[i], b = nodes[j % nodes.count]
                // A cubic has two distinct arms. Never join their free ends.
                guard a.type.isOnCurve != b.type.isOnCurve else { continue }
                handles.move(to: toView(CGPoint(x: a.x, y: a.y)))
                handles.line(to: toView(CGPoint(x: b.x, y: b.y)))
            }
        }
        UI.canvasOutline.withAlphaComponent(0.34).setStroke()
        handles.lineWidth = 0.65
        handles.stroke()

        for (pi, path) in layer.paths.enumerated() {
            if path.closed { drawStartDirection(of: path) }
            for (ni, node) in path.nodes.enumerated() where showHandles || node.type.isOnCurve {
                let selected = highlighted.contains(NodeRef(path: pi, node: ni))
                if !path.closed, node.type.isOnCurve, ni == 0 || ni == path.nodes.count - 1 {
                    drawOpenEnd(path, index: ni, selected: selected)
                } else { drawPoint(node, selected: selected) }
            }
        }
    }

    /// A click selects the endpoints of a line or both handles of a cubic.
    /// Draw the segment itself in either case, using the current node positions.
    private func drawSelectedEdges(layer: Layer) {
        guard session.selection.count >= 2, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let highlight = CGMutablePath()
        for (index, refs) in Dictionary(grouping: session.selection, by: { $0.path }) {
            guard layer.paths.indices.contains(index), refs.count > 1 else { continue }
            let path = layer.paths[index]
            if refs.count == path.nodes.count, let outline = GlyphPathBuilder.path(for: path) {
                highlight.addPath(outline)
                continue
            }
            let nodes = path.nodes
            func point(_ i: Int) -> CGPoint { CGPoint(x: nodes[i].x, y: nodes[i].y) }
            func selected(_ i: Int) -> Bool { session.selection.contains(NodeRef(path: index, node: i)) }
            for ref in refs where nodes.indices.contains(ref.node) {
                let i = ref.node
                if let span = path.quadraticSpan(endingAt: i), span.allSatisfy(selected),
                   let stroke = path.quadraticStroke(indices: span) {
                    highlight.addPath(stroke)
                    continue
                }
                guard i > 0 || path.closed else { continue }
                let start = i == 0 ? nodes.count - 1 : i - 1
                guard nodes[start].type.isOnCurve else { continue }
                if nodes[i].type == .line, selected(start) {
                    highlight.move(to: point(start))
                    highlight.addLine(to: point(i))
                } else if nodes[i].type == .offcurve, i + 2 < nodes.count || path.closed {
                    // Either handle can straddle the seam of a closed contour.
                    let second = (i + 1) % nodes.count, end = (i + 2) % nodes.count
                    guard nodes[second].type == .offcurve, selected(second), nodes[end].type == .curve else { continue }
                    highlight.move(to: point(start))
                    highlight.addCurve(to: point(end), control1: point(i), control2: point(second))
                }
            }
        }
        guard !highlight.isEmpty else { return }
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.scaleBy(x: scale, y: scale)
        ctx.addPath(highlight)
        ctx.setLineJoin(.round)
        ctx.setLineWidth(2 / scale)
        ctx.setStrokeColor(UI.nodeCorner.withAlphaComponent(0.72).cgColor)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawStartDirection(of path: OutlinePath) {
        guard path.nodes.count > 1, let i = path.startNodeIndex else { return }
        let start = path.nodes[i], next = path.nodes[(i + 1) % path.nodes.count]
        let p = toView(CGPoint(x: start.x, y: start.y))
        let dx = next.x - start.x, dy = next.y - start.y
        let length = hypot(dx, dy)
        guard length * scale > 16 else { return }
        let ux = dx / length, uy = dy / length
        let arrow = NSBezierPath()
        arrow.move(to: CGPoint(x: p.x + ux * 11, y: p.y + uy * 11))
        arrow.line(to: CGPoint(x: p.x + ux * 6 - uy * 2.5, y: p.y + uy * 6 + ux * 2.5))
        arrow.line(to: CGPoint(x: p.x + ux * 6 + uy * 2.5, y: p.y + uy * 6 - ux * 2.5))
        arrow.close()
        (start.smooth ? UI.nodeSmooth : UI.nodeCorner).setFill()
        arrow.fill()
    }

    /// A fresh knife cut has independent, coincident ends. Mark the seam
    /// until they separate, then show a short cap normal to each tangent.
    private func drawOpenEnd(_ path: OutlinePath, index: Int, selected: Bool) {
        let node = path.nodes[index], p = toView(node.point)
        if selected { return drawPoint(node, selected: true) }
        let line = NSBezierPath()
        if path.nodes.count == 1 || path.nodes.first?.point == path.nodes.last?.point {
            if index != 0 { return }
            for sign: CGFloat in [-1, 1] {
                line.move(to: CGPoint(x: p.x - 3.5, y: p.y - 3.5 * sign))
                line.line(to: CGPoint(x: p.x + 3.5, y: p.y + 3.5 * sign))
            }
        } else {
            let next = path.nodes[index == 0 ? 1 : index - 1]
            let dx = next.x - node.x, dy = next.y - node.y
            let len = hypot(dx, dy)
            guard len > 0 else { return drawPoint(node, selected: false) }
            line.move(to: CGPoint(x: p.x + dy * 4 / len, y: p.y - dx * 4 / len))
            line.line(to: CGPoint(x: p.x - dy * 4 / len, y: p.y + dx * 4 / len))
        }
        UI.nodeCorner.setStroke()
        line.lineWidth = 1.1
        line.stroke()
    }

    /// Only the incoming arm belongs to the current curve. Keep the other
    /// visible without ever serializing a trailing control on an open path.
    func drawPenHandles(_ path: OutlinePath, outgoing: CGPoint) {
        guard let node = path.nodes.last, node.type.isOnCurve else { return }
        var ends = [outgoing]
        if path.nodes.count == 1 {
            ends.append(CGPoint(x: 2 * node.x - outgoing.x, y: 2 * node.y - outgoing.y))
        }
        for end in ends {
            let arm = NSBezierPath()
            arm.move(to: toView(node.point))
            arm.line(to: toView(end))
            arm.lineWidth = 0.8
            UI.canvasOutline.withAlphaComponent(0.5).setStroke()
            arm.stroke()
            drawPoint(Node(x: end.x, y: end.y, type: .offcurve), selected: true)
        }
    }

    private func drawPoint(_ node: Node, selected: Bool) {
        // The segment ending here may be curved even at a sharp corner.
        let control = node.type == .offcurve
        let color = control ? UI.nodeOffCurve : (node.smooth ? UI.nodeSmooth : UI.nodeCorner)
        let size: CGFloat = control ? (selected ? 5.5 : 4) : (selected ? 7.5 : 6)
        let p = toView(CGPoint(x: node.x, y: node.y))
        let rect = CGRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size)
        let shape = control || node.smooth ? NSBezierPath(ovalIn: rect) : NSBezierPath(rect: rect)
        (selected ? color : UI.canvasBackground).setFill()
        shape.fill()
        (selected ? UI.canvasBackground : color).setStroke()
        shape.lineWidth = selected || control ? 0.85 : 1
        shape.stroke()
    }
}
