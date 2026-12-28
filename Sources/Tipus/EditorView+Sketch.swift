import AppKit
import TipusCore

/// Sample the stroke without writing a document version for every mouse event.
final class SketchGesture {
    let context: DrawingContext
    let original: Layer
    let start: CGPoint
    var points: [CGPoint]
    var end: CGPoint
    var noteIndex: Int?
    var cells = Set<Cell>()
    var erasing = false

    init(_ session: FontSession, layer: Layer, point: CGPoint) {
        context = DrawingContext(session)
        original = layer
        start = point
        end = point
        points = [point]
    }

    struct Cell: Hashable {
        let x: CGFloat
        let y: CGFloat

        init(_ point: CGPoint, step: CGFloat) {
            x = floor(point.x / step)
            y = floor(point.y / step)
        }

        func rect(_ step: CGFloat) -> CGRect {
            CGRect(x: x * step, y: y * step, width: step, height: step)
        }
    }

    func visitCells(to point: CGPoint, step: CGFloat) {
        let a = Cell(end, step: step), b = Cell(point, step: step)
        let dx = b.x - a.x, dy = b.y - a.y
        let count = Int(min(8192, max(1, abs(dx), abs(dy))))
        for i in 0...count {
            let t = CGFloat(i) / CGFloat(count)
            let p = CGPoint(x: (a.x + (dx * t).rounded()) * step, y: (a.y + (dy * t).rounded()) * step)
            cells.insert(Cell(p, step: step))
        }
    }

    /// Only whole squares on this grid can be erased. Never delete an
    /// overlapping outline or a four-point path with unrelated geometry.
    static func pixel(_ path: OutlinePath, step: CGFloat) -> Cell? {
        guard path.closed, path.nodes.count == 4, path.nodes.allSatisfy({ $0.type == .line }) else { return nil }
        let x = path.nodes.map(\.x).min()!, y = path.nodes.map(\.y).min()!
        let cell = Cell(CGPoint(x: x + step / 2, y: y + step / 2), step: step)
        let box = cell.rect(step)
        let corners = OutlinePath.rectangle(x0: box.minX, y0: box.minY, x1: box.maxX, y1: box.maxY)
        guard Set(corners.nodes.map(\.point)) == Set(path.nodes.map(\.point)) else { return nil }
        return cell
    }

    func paint(step: CGFloat) -> Layer {
        var layer = original
        let pixels = original.paths.map { Self.pixel($0, step: step) }
        if erasing {
            layer.removePaths(Set(pixels.indices.filter { i in pixels[i].map(cells.contains) == true }))
        } else {
            let new = cells.subtracting(pixels.compactMap { $0 }).sorted { ($0.y, $0.x) < ($1.y, $1.x) }
            layer.shapeOrder = layer.validShapeOrder.map { $0 + String(repeating: "P", count: new.count) }
            for cell in new {
                let r = cell.rect(step)
                layer.paths.append(.rectangle(x0: r.minX, y0: r.minY, x1: r.maxX, y1: r.maxY))
            }
        }
        return layer
    }

    /// Iterative Douglas–Peucker simplification. Tolerance and closing distance
    /// are in screen points, regardless of the glyph's units per em.
    func outline(scale: CGFloat, font: FontDocument) -> OutlinePath? {
        let input = points
        guard input.count > 1 else { return nil }
        var indices = Set([0, input.count - 1])
        var spans = [(0, input.count - 1)]
        while let (i, j) = spans.popLast(), indices.count < 4096 {
            let a = input[i], b = input[j], dx = b.x - a.x, dy = b.y - a.y
            let square = max(0.000001, dx * dx + dy * dy)
            var furthest: Int?
            var error = 2.3 / scale
            for k in (i + 1)..<j {
                let x = input[k].x - a.x, y = input[k].y - a.y
                let t = max(0, min(1, (x * dx + y * dy) / square))
                let deviation = hypot(x - t * dx, y - t * dy)
                if deviation > error { furthest = k; error = deviation }
            }
            if let k = furthest {
                indices.insert(k)
                spans.append((i, k))
                spans.append((k, j))
            }
        }
        var anchors = [CGPoint]()
        for i in indices.sorted() {
            let p = CGPoint(x: font.snappedToGrid(input[i].x), y: font.snappedToGrid(input[i].y))
            if anchors.last != p { anchors.append(p) }
        }
        guard let first = anchors.first, let last = anchors.last, anchors.count > 1 else { return nil }
        let close = anchors.count > 3 && hypot(last.x - first.x, last.y - first.y) * scale <= 8
        if close { anchors.removeLast() }
        let n = anchors.count
        var directions = [CGPoint?]()
        for i in anchors.indices {
            let a = anchors[(i + n - 1) % n], p = anchors[i], b = anchors[(i + 1) % n]
            let l = hypot(p.x - a.x, p.y - a.y), r = hypot(b.x - p.x, b.y - p.y)
            let dot = (p.x - a.x) * (b.x - p.x) + (p.y - a.y) * (b.y - p.y)
            if (!close && (i == 0 || i == n - 1)) || dot <= 0.12 * l * r {
                directions.append(nil)
            } else {
                let x = (p.x - a.x) / l + (b.x - p.x) / r
                let y = (p.y - a.y) / l + (b.y - p.y) / r
                directions.append(CGPoint(x: x / hypot(x, y), y: y / hypot(x, y)))
            }
        }
        var nodes = [Node(x: first.x, y: first.y, type: .line, smooth: directions[0] != nil)]
        for i in 1..<(close ? n + 1 : n) {
            let j = i % n
            let a = anchors[i - 1], b = anchors[j]
            let curve = directions[i - 1] != nil || directions[j] != nil
            if curve {
                let length = hypot(b.x - a.x, b.y - a.y)
                let straight = CGPoint(x: (b.x - a.x) / length, y: (b.y - a.y) / length)
                let u = directions[i - 1] ?? straight, v = directions[j] ?? straight
                nodes.append(Node(x: a.x + u.x * length / 3, y: a.y + u.y * length / 3, type: .offcurve))
                nodes.append(Node(x: b.x - v.x * length / 3, y: b.y - v.y * length / 3, type: .offcurve))
            }
            if j == 0 { nodes[0].type = curve ? .curve : .line }
            else { nodes.append(Node(x: b.x, y: b.y, type: curve ? .curve : .line, smooth: directions[j] != nil)) }
        }
        return OutlinePath(closed: close, nodes: nodes)
    }
}

extension EditorView {
    var pixelStep: CGFloat { session.font.gridSettings.length }

    func beginSketch(_ p: CGPoint, clicks: Int) {
        guard let layer = session.currentLayer else { return }
        let draft = SketchGesture(session, layer: layer, point: p)
        switch tool {
        case .pixel:
            guard pixelStep.isFinite, pixelStep >= 2, pixelStep < 1e7 else {
                toolPalette.message("Aumente o espaçamento da grade em Dados da fonte (por exemplo, 100).", in: self)
                return
            }
            toolPalette.hideMessage()
            let first = SketchGesture.Cell(p, step: pixelStep)
            draft.cells.insert(first)
            draft.erasing = layer.paths.contains { SketchGesture.pixel($0, step: pixelStep) == first }
        case .annotation:
            guard !session.editingBackground else {
                toolPalette.message("Edite as anotações na camada principal.", in: self)
                return
            }
            if !selectAnnotation(at: p, clicks: clicks, gesture: draft) { return }
        default: break
        }
        sketch = draft
        needsDisplay = true
    }

    func dragSketch(_ point: CGPoint) {
        guard let sketch else { return }
        if tool == .pixel, pixelStep >= 2, pixelStep.isFinite {
            sketch.visitCells(to: point, step: pixelStep)
        } else if tool == .pencil, let p = sketch.points.last,
                  hypot(point.x - p.x, point.y - p.y) * scale >= 1.5 {
            sketch.points.append(point)
        }
        sketch.end = point
        needsDisplay = true
    }

    func finishSketch(_ point: CGPoint) {
        defer { sketch = nil; needsDisplay = true }
        guard let draft = sketch, DrawingContext(session) == draft.context,
              session.currentLayer == draft.original else { return }
        dragSketch(point)
        var layer = draft.original
        switch tool {
        case .pencil:
            guard draft.points.count > 1 else { return }
            draft.points[draft.points.count - 1] = point
            guard let path = draft.outline(scale: scale, font: session.font) else { return }
            layer.shapeOrder = layer.validShapeOrder.map { $0 + "P" }
            layer.paths.append(path)
        case .pixel:
            guard pixelStep >= 2, pixelStep.isFinite else { return }
            layer = draft.paint(step: pixelStep)
        case .annotation:
            sketch = nil
            return finishAnnotation(draft)
        default: return
        }
        guard layer != draft.original else { return }
        session.selection = []
        session.selectedComponents = []
        session.selectedAnchors = []
        session.selectedGuides = []
        session.mutateCurrentLayer { $0 = layer }
    }

    func drawSketch() {
        guard let sketch else { return }
        if tool == .annotation { return drawAnnotationDraft(sketch) }
        let line = NSBezierPath()
        if tool == .pencil {
            line.move(to: toView(sketch.start))
            for p in sketch.points.dropFirst() { line.line(to: toView(p)) }
            NSColor.controlAccentColor.setStroke()
            line.lineWidth = 1.4
            line.stroke()
        } else if tool == .pixel {
            let side = scale * pixelStep
            for cell in sketch.cells {
                let p = toView(cell.rect(pixelStep).origin)
                line.appendRect(CGRect(x: p.x, y: p.y, width: side, height: side))
            }
            (sketch.erasing ? NSColor.systemRed : .controlAccentColor).withAlphaComponent(0.48).setFill()
            line.fill()
        }
    }
}
