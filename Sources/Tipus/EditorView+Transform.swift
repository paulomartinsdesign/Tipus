import AppKit
import TipusCore

extension EditorView {
    struct TransformGesture {
        let operation: CanvasTransform
        let layer: Layer
        let start, pivot: CGPoint
        var dragged = false
        var preview: Layer?
    }

    func beginTransform(at point: CGPoint) {
        guard let layer = session.currentLayer, let pivot = effectivePivot?() else { return }
        transformGesture = TransformGesture(operation: tool == .rotate ? .rotate : .scale,
                                            layer: layer, start: point, pivot: pivot)
    }

    func previewTransform(at point: CGPoint, constrained: Bool) {
        guard var gesture = transformGesture else { return }
        let distance = hypot(point.x - gesture.start.x, point.y - gesture.start.y) * scale
        guard gesture.dragged || distance >= 3 else { return }
        gesture.dragged = true
        gesture.preview = nil
        if let matrix = gesture.operation.matrix(pivot: gesture.pivot, start: gesture.start, end: point,
                                                  constrained: constrained), matrix != [1, 0, 0, 1, 0, 0] {
            var layer = gesture.layer
            session.applyEditorTransform(matrix, to: &layer)
            gesture.preview = layer
        }
        transformGesture = gesture
        needsDisplay = true
    }

    func finishTransform(at point: CGPoint, constrained: Bool) {
        previewTransform(at: point, constrained: constrained)
        guard let gesture = transformGesture else { return }
        transformGesture = nil
        needsDisplay = true
        guard session.currentLayer == gesture.layer else { return }
        if !gesture.dragged {
            onSetPivot?(point)
        } else if let layer = gesture.preview, layer != gesture.layer {
            session.mutateCurrentLayer { $0 = layer }
        }
    }

    func drawTransformPivot() {
        let usingTool = tool == .rotate || tool == .scale
        guard tool != .text, usingTool || hasFreePivot?() == true,
              let pivot = transformGesture?.pivot ?? effectivePivot?() else { return }
        let p = toView(pivot)
        let mark = NSBezierPath()
        mark.move(to: CGPoint(x: p.x - 6, y: p.y))
        mark.line(to: CGPoint(x: p.x + 6, y: p.y))
        mark.move(to: CGPoint(x: p.x, y: p.y - 6))
        mark.line(to: CGPoint(x: p.x, y: p.y + 6))
        if usingTool { mark.appendOval(in: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)) }
        NSColor.controlAccentColor.setStroke()
        mark.stroke()
    }
}
