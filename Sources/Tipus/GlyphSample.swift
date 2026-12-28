import AppKit
import UniformTypeIdentifiers
import TipusCore

/// The preview panel, canvas samples and PNG export share one renderer.
/// Bound the bitmap allocation even when a font has extreme coordinates.
enum GlyphSample {
    static func bitmap(_ layer: Layer, font: FontDocument, masterID: String,
                       pixels: Int, ink: NSColor, monochrome: Bool = false) -> CGImage? {
        guard (8...4096).contains(pixels) else { return nil }
        let path = GlyphPathBuilder.path(for: layer, font: font, masterID: masterID)
        let box = path.boundingBoxOfPath
        guard !box.isEmpty, !box.isInfinite, box.width.isFinite, box.height.isFinite else { return nil }
        let scale = CGFloat(pixels - 4) / max(box.width, box.height)
        guard scale.isFinite, scale > 0 else { return nil }
        let w = min(pixels, Int(ceil(box.width * scale)) + 4)
        let h = min(pixels, Int(ceil(box.height * scale)) + 4)
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setShouldAntialias(!monochrome)
        context.translateBy(x: 2, y: 2)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -box.minX, y: -box.minY)
        context.addPath(path)
        context.setFillColor(ink.cgColor)
        context.fillPath()
        return context.makeImage()
    }
}

extension MainWindowController {
    @objc func exportGlyphImage(_ sender: Any?) {
        guard let window, let layer = session.currentLayer, let name = session.currentGlyph?.name else { return }
        guard let image = GlyphSample.bitmap(layer, font: session.font, masterID: session.currentMasterID,
                                             pixels: 1024, ink: .black),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            return showError("A camada precisa de um desenho com área para exportar.")
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "-") + ".png"
        panel.message = "Silhueta preta em PNG transparente, com até 1024 pixels."
        panel.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, let url = panel.url else { return }
            do { try data.write(to: url, options: .atomic) }
            catch { self?.showError(error.localizedDescription) }
        }
    }

    @objc func showGlyphPreview(_ sender: Any?) {
        if let panel = glyphPreview, panel.isVisible { return panel.orderOut(nil) }
        if glyphPreview == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 270, height: 260),
                                styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.isFloatingPanel = true
            panel.hidesOnDeactivate = true
            panel.backgroundColor = .white
            panel.minSize = NSSize(width: 104, height: 100)
            let image = NSImageView()
            image.imageScaling = .scaleProportionallyUpOrDown
            panel.contentView = image
            panel.center()
            glyphPreview = panel
        }
        glyphPreview?.orderFront(nil)
        refreshGlyphPreview()
    }

    func refreshGlyphPreview() {
        guard let panel = glyphPreview, panel.isVisible, let image = panel.contentView as? NSImageView else { return }
        panel.title = session.currentGlyph?.name ?? "Painel de visualização"
        let bitmap = session.currentLayer.flatMap {
            GlyphSample.bitmap($0, font: session.font, masterID: session.currentMasterID, pixels: 512, ink: .black)
        }
        image.image = bitmap.map { NSImage(cgImage: $0, size: .zero) }
    }
}

extension EditorView {
    func drawGlyphSamples(_ layer: Layer) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let font = session.font
        let master = session.currentMasterID
        var x: CGFloat = 12
        func sample(_ bitmap: CGImage, side: CGFloat, pixel: Bool) {
            let scale = side / CGFloat(max(bitmap.width, bitmap.height))
            let size = CGSize(width: CGFloat(bitmap.width) * scale, height: CGFloat(bitmap.height) * scale)
            let frame = NSRect(x: x, y: bounds.maxY - side - 12, width: side, height: side)
            UI.contentBackground.withAlphaComponent(0.94).setFill()
            NSBezierPath(roundedRect: frame, xRadius: 5, yRadius: 5).fill()
            context.saveGState()
            context.interpolationQuality = pixel ? .none : .high
            context.draw(bitmap, in: CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2,
                                            width: size.width, height: size.height))
            context.restoreGState()
            x += side + 6
        }
        if showPixelPreview, let bitmap = GlyphSample.bitmap(layer, font: font, masterID: master, pixels: 32,
                                                            ink: .labelColor, monochrome: true) {
            sample(bitmap, side: 96, pixel: true)
        }
        guard showGroupMembers, let active = session.currentGlyph,
              active.leftKerningGroup != nil || active.rightKerningGroup != nil else { return }
        for glyph in font.glyphs where glyph.name != active.name {
            guard x + 42 < bounds.maxX, x < 584 else { break }
            guard (active.leftKerningGroup != nil && active.leftKerningGroup == glyph.leftKerningGroup)
                || (active.rightKerningGroup != nil && active.rightKerningGroup == glyph.rightKerningGroup),
                  let other = glyph.layer(for: master),
                  let bitmap = GlyphSample.bitmap(other, font: font, masterID: master, pixels: 72, ink: .labelColor) else { continue }
            sample(bitmap, side: 42, pixel: false)
        }
    }

    func drawStemMeasurements(_ layer: Layer) {
        guard let box = session.font.outlineBounds(of: layer) else { return }
        let midX = (box.minX + box.maxX) / 2, midY = (box.minY + box.maxY) / 2
        let path = GlyphPathBuilder.path(for: layer, font: session.font, masterID: session.currentMasterID)
        func stems(_ start: CGPointLike, _ end: CGPointLike) {
            let points = session.font.measureCrossings(layer: layer, from: start, to: end)
            for (a, b) in zip(points, points.dropFirst()) {
                let middle = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                guard path.contains(middle) else { continue }
                let line = NSBezierPath()
                line.move(to: toView(a))
                line.line(to: toView(b))
                NSColor.systemTeal.setStroke()
                line.stroke()
                let label = String(format: " %.1f ", hypot(a.x - b.x, a.y - b.y)) as NSString
                let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
                    .foregroundColor: NSColor.labelColor, .backgroundColor: NSColor.systemTeal.withAlphaComponent(0.75)]
                let p = toView(middle)
                label.draw(at: CGPoint(x: p.x - label.size(withAttributes: attributes).width / 2, y: p.y - 6), withAttributes: attributes)
            }
        }
        stems(.init(x: box.minX - 1, y: midY), .init(x: box.maxX + 1, y: midY))
        stems(.init(x: midX, y: box.minY - 1), .init(x: midX, y: box.maxY + 1))
    }
}
