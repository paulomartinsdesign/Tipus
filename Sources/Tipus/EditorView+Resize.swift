import AppKit
import TipusCore

/// The dotted frame goes through the selected points. Only the knobs sit
/// outside it, at a fixed distance in screen points, regardless of zoom.
struct ResizeFrame {
    typealias Grip = SelectionBox.Origin
    let box: SelectionBox
    let rect: CGRect
    private static let directions = SelectionBox(minX: -1, minY: -1, maxX: 1, maxY: 1)

    var grips: [Grip] {
        if box.width == 0 { return [.top, .bottom] }
        if box.height == 0 { return [.left, .right] }
        return Grip.allCases.filter { $0 != .center }
    }

    func center(_ grip: Grip) -> CGPoint {
        let d = Self.directions.point(at: grip)
        return CGPoint(x: rect.midX + d.x * (rect.width / 2 + 8),
                       y: rect.midY + d.y * (rect.height / 2 + 8))
    }

    func hit(_ point: CGPoint) -> Grip? {
        var best: Grip?
        var radius: CGFloat = 5.5
        for grip in grips {
            let p = center(grip)
            let distance = hypot(point.x - p.x, point.y - p.y)
            if distance <= radius { best = grip; radius = distance }
        }
        return best
    }

    /// Scale from the initial geometry, never from a rounded preview. The
    /// pointer starts on an offset knob, so only its displacement matters.
    func matrix(grip: Grip, delta: CGPoint, flags: NSEvent.ModifierFlags, grid: Double) -> [Double] {
        let d = Self.directions.point(at: grip)
        let center = flags.contains(.option)
        let factor = center ? 2.0 : 1.0
        let mid = box.point(at: .center)
        let pivot = CGPoint(x: center ? mid.x : mid.x - d.x * box.width / 2,
                            y: center ? mid.y : mid.y - d.y * box.height / 2)
        func ratio(_ span: Double, _ movement: Double) -> Double {
            guard span > 0, movement != 0 else { return 1 }
            let change = grid > 0 ? (movement / grid).rounded() * grid : movement
            // Do not collapse paths or component matrices as the pointer
            // crosses the fixed edge. Mirroring has its own explicit command.
            return max(min(span, max(grid, 0.001)), span + factor * change) / span
        }
        var sx = ratio(box.width, d.x * delta.x)
        var sy = ratio(box.height, d.y * delta.y)
        if flags.contains(.shift), box.width > 0, box.height > 0 {
            let useX = d.y == 0 || (d.x != 0 && abs(delta.x) >= abs(delta.y))
            if useX { sy = sx } else { sx = sy }
        }
        return [sx, 0, 0, sy, pivot.x * (1 - sx), pivot.y * (1 - sy)]
    }

    static func cursor(_ grip: Grip) -> NSCursor {
        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition = switch grip {
            case .topLeft: .topLeft
            case .top: .top
            case .topRight: .topRight
            case .left: .left
            case .right: .right
            case .bottomLeft: .bottomLeft
            case .bottom: .bottom
            case .bottomRight: .bottomRight
            case .center: .top
            }
            return .frameResize(position: position, directions: .all)
        }
        switch grip {
        case .top, .bottom: return .resizeUpDown
        case .left, .right: return .resizeLeftRight
        default: return .crosshair
        }
    }

    func draw(active: Grip?) {
        let frame = NSBezierPath()
        // Leave a narrow visible frame even when both points lie on one axis.
        frame.appendRect(rect.insetBy(dx: rect.width == 0 ? -4 : 0, dy: rect.height == 0 ? -4 : 0))
        frame.setLineDash([1.5, 4], count: 2, phase: 0)
        frame.lineWidth = 0.85
        UI.canvasOutline.withAlphaComponent(0.34).setStroke()
        frame.stroke()
        for grip in grips {
            let p = center(grip)
            let dot = NSBezierPath(ovalIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7))
            let color = active == grip ? NSColor.controlAccentColor : UI.canvasBackground
            color.setFill()
            dot.fill()
            UI.canvasOutline.withAlphaComponent(0.48).setStroke()
            dot.lineWidth = 1
            dot.stroke()
        }
    }
}

extension EditorView {
    struct ResizeGesture {
        let context: DrawingContext
        let layer: Layer
        let nodes: Set<NodeRef>
        let components, anchors, guides: Set<Int>
        let frame: ResizeFrame
        let grip: ResizeFrame.Grip
        let start: CGPoint
        var point: CGPoint
        var preview: Layer?

        func matches(_ session: FontSession) -> Bool {
            context == DrawingContext(session) && session.currentLayer == layer &&
                nodes == session.sizingNodes(in: layer) && components == session.selectedComponents &&
                anchors == session.selectedAnchors && guides == session.selectedGuides
        }
    }

    func resizeFrame(for layer: Layer) -> ResizeFrame? {
        guard showBounds, tool.selectsNodes, !isPreviewingDrawing,
              !session.selection.isEmpty || !session.selectedComponents.isEmpty || !session.selectedAnchors.isEmpty,
              let box = session.selectionBox(in: layer, nodes: session.sizingNodes(in: layer)),
              box.width > 0 || box.height > 0 else { return nil }
        let p = toView(CGPoint(x: box.minX, y: box.minY))
        return ResizeFrame(box: box, rect: CGRect(origin: p, size: CGSize(width: box.width * scale, height: box.height * scale)))
    }

    func resizeHandle(at point: CGPoint) -> (frame: ResizeFrame, grip: ResizeFrame.Grip)? {
        guard showBounds, tool.selectsNodes, let layer = session.currentLayer,
              let frame = resizeFrame(for: layer), let grip = frame.hit(point) else { return nil }
        // Prefer a coincident real point of another contour over the hit slop.
        let knob = frame.center(grip)
        let distance = hypot(knob.x - point.x, knob.y - point.y)
        if let ref = hitNode(at: point) {
            let p = toView(layer.paths[ref.path].nodes[ref.node].point)
            if hypot(p.x - point.x, p.y - point.y) <= distance { return nil }
        }
        // At a midpoint the stroke and the grip have overlapping hit areas.
        // A tie belongs to the stroke, including at low zoom.
        if distance > 0, selectableSegment(at: toFont(point), tolerance: min(5, distance + 0.001)) != nil { return nil }
        return (frame, grip)
    }

    func beginResize(at point: CGPoint) -> Bool {
        guard let (frame, grip) = resizeHandle(at: point), let layer = session.currentLayer else { return false }
        resizeGesture = ResizeGesture(context: DrawingContext(session), layer: layer, nodes: session.sizingNodes(in: layer),
                                      components: session.selectedComponents, anchors: session.selectedAnchors,
                                      guides: session.selectedGuides, frame: frame, grip: grip, start: point, point: point)
        ResizeFrame.cursor(grip).set()
        needsDisplay = true
        return true
    }

    func previewResize(at point: CGPoint, flags: NSEvent.ModifierFlags) {
        guard var gesture = resizeGesture else { return }
        guard gesture.matches(session) else { return cancelResize() }
        gesture.point = point
        let dx = point.x - gesture.start.x, dy = point.y - gesture.start.y
        let matrix = gesture.frame.matrix(grip: gesture.grip, delta: CGPoint(x: dx / scale, y: dy / scale),
                                          flags: flags, grid: session.font.gridStep)
        gesture.preview = nil
        if hypot(dx, dy) >= 1, matrix[0] != 1 || matrix[3] != 1 {
            var layer = gesture.layer
            session.applyEditorTransform(matrix, to: &layer, nodes: gesture.nodes)
            gesture.preview = layer
        }
        resizeGesture = gesture
        onResizePreview?(gesture.preview)
        needsDisplay = true
    }

    func finishResize(at point: CGPoint, flags: NSEvent.ModifierFlags) {
        previewResize(at: point, flags: flags)
        let result = resizeGesture?.preview
        cancelResize()
        guard let result, result != session.currentLayer else { return }
        session.mutateCurrentLayer { $0 = result }
    }

    func cancelResize() {
        guard resizeGesture != nil else { return }
        resizeGesture = nil
        onResizePreview?(nil)
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    func drawResizeFeedback(_ layer: Layer) {
        guard let gesture = resizeGesture, gesture.preview != nil, let frame = resizeFrame(for: layer) else { return }
        let box = frame.box
        let w = GlyphsFile.number((box.width * 100).rounded() / 100)
        let h = GlyphsFile.number((box.height * 100).rounded() / 100)
        let message = "\(w) × \(h)" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white,
        ]
        let size = message.size(withAttributes: attrs)
        let x = min(max(6, gesture.point.x + 14), bounds.width - size.width - 20)
        let y = min(max(6, gesture.point.y - size.height - 18), bounds.height - size.height - 14)
        let rect = CGRect(x: x, y: y, width: size.width + 12, height: size.height + 6)
        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
        message.draw(at: CGPoint(x: x + 6, y: y + 3), withAttributes: attrs)
    }
}
