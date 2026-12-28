import AppKit
import TipusCore

extension EditorView {
    func clearStemProbe() {
        stemProbe = nil
        clearStemHover()
    }

    func clearStemHover() {
        guard hoverStem != nil else { return }
        hoverStem = nil
        needsDisplay = true
    }

    func updateStemHover(at point: CGPoint?) {
        guard showStemThickness, !isPreviewingDrawing, scale > 0,
              tool == .select || tool == .allLayers || tool == .lasso || tool == .pen,
              let point, visibleRect.contains(point), resizeGesture == nil,
              let layer = session.currentLayer else { clearStemHover(); return }
        if stemProbe == nil { stemProbe = StemProbe(font: session.font, layer: layer) }
        // Constant reach in screen points, independent of the font's UPM or zoom.
        let span = stemProbe?.measure(near: toFont(point), tolerance: 20 / scale)
        guard span != hoverStem else { return }
        if let old = hoverStem { invalidateStem(old) }
        hoverStem = span
        if let span { invalidateStem(span) }
    }

    private func invalidateStem(_ span: StemProbe.Span) {
        let a = toView(span.start), b = toView(span.end)
        let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        setNeedsDisplay(rect.insetBy(dx: -64, dy: -32))
    }

    func drawStemHover() {
        guard showStemThickness, let span = hoverStem else { return }
        let a = toView(span.start), b = toView(span.end)
        let line = NSBezierPath()
        line.move(to: a)
        line.line(to: b)
        line.lineWidth = 1
        line.setLineDash([2, 2], count: 2, phase: 0)
        NSColor.systemIndigo.withAlphaComponent(0.7).setStroke()
        line.stroke()
        for (point, color) in [(a, NSColor.systemTeal), (b, NSColor.systemIndigo)] {
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: point.x - 2.5, y: point.y - 2.5, width: 5, height: 5)).fill()
        }

        let text = GlyphsFile.number((span.length * 10).rounded() / 10) as NSString
        let style: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.labelColor
        ]
        let size = text.size(withAttributes: style)
        var center = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        // Keep the readout in view when the opposite edge is offscreen.
        let safe = visibleRect.insetBy(dx: size.width / 2 + 6, dy: size.height / 2 + 5)
        if !safe.contains(center) {
            let factor = min(0.5, 64 / max(1, span.length * scale))
            center = CGPoint(x: a.x + (b.x - a.x) * factor, y: a.y + (b.y - a.y) * factor)
        }
        if abs(b.x - a.x) < size.width + 30 && abs(b.y - a.y) < size.height + 30 {
            if abs(b.x - a.x) >= abs(b.y - a.y) {
                center.y += center.y + 20 <= safe.maxY ? 20 : -20
            } else {
                let offset = size.width / 2 + 14
                center.x += center.x - offset >= safe.minX ? -offset : offset
            }
        }
        center.x = min(safe.maxX, max(safe.minX, center.x))
        center.y = min(safe.maxY, max(safe.minY, center.y))
        let rect = NSRect(x: (center.x - size.width / 2).rounded(), y: (center.y - size.height / 2).rounded(),
                          width: size.width, height: size.height)
        UI.canvasBackground.setFill()
        NSBezierPath(roundedRect: rect.insetBy(dx: -3, dy: -1), xRadius: 4, yRadius: 4).fill()
        text.draw(at: rect.origin, withAttributes: style)
    }
}
