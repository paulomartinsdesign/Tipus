import AppKit
import CoreImage
import TipusCore

final class EditPreviewView: NSView {
    var font = FontDocument()
    var masterID = ""
    var glyphIndex = 0
    /// Instances to show side by side, interpolated; empty shows the current master.
    var instances: [Instance] = []
    /// Text to set instead of the current glyph, with kerning ("/name" for glyphs
    /// without a character). Uses the current master, or the one instance shown.
    var text = "" { didSet { if oldValue != text { pan = 0; clearHitTargets() } } }
    var comparesInstances = false { didSet { if oldValue != comparesInstances { clearHitTargets() } } }
    var activePosition = 0
    var onActivate: ((Int) -> Void)?
    private var hitRects: [(Int, CGRect)] = []
    private var pan: CGFloat = 0
    private var dragStart: (x: CGFloat, pan: CGFloat)?

    private func clearHitTargets() {
        names.removeAll()
        caretPositions.removeAll()
        pairs.removeAll()
        pairIndices.removeAll()
        hitRects.removeAll()
    }
    private(set) var zoom: CGFloat = 1
    private var centersActiveGlyph = true
    var inverted = false { didSet { needsDisplay = true } }
    var flippedPreview = false { didSet { needsDisplay = true } }
    var blurRadius: CGFloat = 0 { didSet { needsDisplay = true } }
    private var paper: NSColor { inverted ? UI.canvasOutline : UI.canvasBackground }
    private var inkColor: NSColor { inverted ? UI.canvasBackground : UI.canvasOutline }
    private static let filters = CIContext(options: [.cacheIntermediates: false])
    /// The color palette color glyphs are drawn with.
    var paletteIndex = 0
    var checkerboard = false
    var automaticDirection = false
    var positioningFeatures = EditLineFeatures.all
    var showKerning = true
    var direction: EditLineDirection = .leftToRight
    /// Kerning cursor in the text: the pair is the glyphs before and after it.
    var cursor = 1
    /// Changes the pair's kerning by `delta`; `exception` stores it glyph to glyph.
    var onKern: ((_ left: String, _ right: String, _ delta: Double, _ exception: Bool, _ direction: EditLineDirection) -> Void)?
    var onRemoveKern: ((_ left: String, _ right: String, _ direction: EditLineDirection) -> Void)?
    private var caretPositions: [CGPoint] = []
    private var names: [String] = []
    private var pairs: [(previous: Int, direction: EditLineDirection)?] = []
    /// Only actual neighbours are editable. Skip the boundaries between runs.
    private var pairIndices: [Int] = []

    override var acceptsFirstResponder: Bool { !text.isEmpty && !comparesInstances && instances.isEmpty }

    override var isOpaque: Bool { true }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        func option(_ label: String, _ action: Selector, _ active: Bool, tag: Int = 0) {
            let item = menu.addItem(withTitle: label, action: action, keyEquivalent: "")
            item.target = self
            item.state = active ? .on : .off
            item.tag = tag
        }
        option("Centralizar glifo ativo", #selector(toggleCenter), centersActiveGlyph)
        option("Fundo quadriculado", #selector(toggleChecker), checkerboard)
        menu.addItem(.separator())
        for percent in [50, 75, 100, 150, 200] {
            option("Tamanho da prévia · \(percent)%", #selector(selectZoom(_:)),
                   CGFloat(percent) / 100 == zoom, tag: percent)
        }
        return menu
    }

    @objc private func toggleCenter() {
        centersActiveGlyph.toggle()
        pan = 0
        needsDisplay = true
    }

    @objc private func toggleChecker() {
        checkerboard.toggle()
        needsDisplay = true
    }

    @objc private func selectZoom(_ sender: NSMenuItem) {
        zoom = CGFloat(sender.tag) / 100
        pan = 0
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 0, bounds.height > 0, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if flippedPreview {
            ctx.translateBy(x: 0, y: bounds.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        // Keep ordinary drawing vector-based. Only allocate a bitmap for the
        // optional legibility test, and keep hit testing in view coordinates.
        if blurRadius > 0, let image = blurredPreview() {
            ctx.draw(image, in: bounds)
        } else {
            drawContents()
        }
    }

    private func blurredPreview() -> CGImage? {
        let factor = window?.backingScaleFactor ?? 1
        guard let bitmap = CGContext(data: nil, width: Int(ceil(bounds.width * factor)),
                                     height: Int(ceil(bounds.height * factor)), bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        bitmap.scaleBy(x: factor, y: factor)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: false)
        drawContents()
        NSGraphicsContext.restoreGraphicsState()
        guard let cgImage = bitmap.makeImage() else { return nil }
        let image = CIImage(cgImage: cgImage)
        let blurred = image.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [
            kCIInputRadiusKey: blurRadius * factor,
        ])
        return Self.filters.createCGImage(blurred, from: image.extent)
    }

    private func drawContents() {
        if checkerboard {
            drawCheckerboard()
        } else {
            paper.setFill()
            bounds.fill()
        }

        clearHitTargets()
        guard bounds.width > 0, bounds.height > 0, font.glyphs.indices.contains(glyphIndex) else { return }
        NSBezierPath(rect: bounds).addClip()
        let glyph = font.glyphs[glyphIndex]
        if comparesInstances {
            drawInstances(of: glyph)
        } else {
            drawText()
        }
    }

    /// The glyph once per instance, interpolated with its components; glyphs that
    /// cannot interpolate are drawn from the origin master in red.
    private func drawInstances(of glyph: Glyph) {
        let rendered: [(path: CGPath, width: Double, ok: Bool)] = instances.compactMap { instance in
            guard let (mini, problems) = try? font.instanceFont(instance, only: [glyph.name]),
                  let layer = mini.glyph(named: glyph.name)?.layers.first else {
                guard let id = font.originMaster?.id ?? font.primaryMaster?.id, let origin = glyph.layer(for: id) else { return nil }
                return (GlyphPathBuilder.path(for: origin, font: font, masterID: id), origin.width, false)
            }
            return (GlyphPathBuilder.path(for: layer, font: mini, masterID: "instance"), layer.width, problems.isEmpty)
        }
        guard !rendered.isEmpty, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let master = font.originMaster ?? font.primaryMaster
        let span = max(1.0, (master?.ascender ?? 800) - (master?.descender ?? -200))
        let gap = 0.12 * Double(font.unitsPerEm)
        let vertical = direction == .topToBottom
        let gaps = gap * Double(rendered.count - 1)
        let width = vertical ? rendered.map(\.width).max() ?? 0 : rendered.reduce(0) { $0 + $1.width } + gaps
        let height = vertical ? span * Double(rendered.count) + gaps : span
        let scale = min(Double(bounds.height - 50) / height, Double(bounds.width - 40) / max(width, 1)) * Double(zoom)
        guard scale > 0.001 else { return }
        var baseline = bounds.midY + (height / 2 - span - (master?.descender ?? -200)) * scale
        var x = (bounds.width - width * scale) / 2
        for item in direction == .rightToLeft ? rendered.reversed() : rendered {
            if vertical { x = bounds.midX - item.width * scale / 2 }
            ctx.saveGState()
            ctx.translateBy(x: x, y: baseline)
            ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            ctx.addPath(item.path)
            ctx.setFillColor(item.ok ? inkColor.cgColor : NSColor.systemRed.cgColor)
            ctx.fillPath(using: .winding) // nonzero, like font rasterizers: overlaps stay filled
            ctx.restoreGState()
            if vertical { baseline -= (span + gap) * scale } else { x += (item.width + gap) * scale }
        }
    }

    /// Glyph names for the preview text: characters by Unicode, "/name" by name.
    static func glyphNames(in text: String, font: FontDocument) -> [String] {
        font.glyphNames(inText: text)
    }

    /// Preserve paragraph boundaries when each line resolves its own direction.
    private func drawText() {
        // A one-glyph tab is one occurrence, even if there is room for more.
        let names = text.isEmpty ? [font.glyphs[glyphIndex].name] : font.editNames(inText: text).map {
            $0 == FontDocument.placeholderName ? font.glyphs[glyphIndex].name : $0
        }
        guard !names.isEmpty, let ctx = NSGraphicsContext.current?.cgContext else { return }
        var source = font, layerID = masterID
        if instances.count == 1 {
            do {
                source = try font.instanceFont(instances[0], only: Set(names)).font
            } catch {
                (error.localizedDescription as NSString).draw(
                    at: NSPoint(x: 16, y: bounds.midY), withAttributes: [.foregroundColor: NSColor.secondaryLabelColor])
                return
            }
            layerID = "instance"
        }
        let master = source.masters.first { $0.id == layerID } ?? source.primaryMaster
        let items = source.editLine(names: names, masterID: layerID, kerning: showKerning, direction: direction,
                                    automaticDirection: automaticDirection, features: positioningFeatures)
        guard !items.isEmpty else { return }
        let ink = items.compactMap(\.positionedInk).reduce(CGRect.null) { $0.union($1) }
        let minX = min(0, items.map(\.x).min() ?? 0, ink.minX)
        let maxX = max(0, items.map(\.maxX).max() ?? 0, ink.isNull ? 0 : ink.maxX)
        let width = maxX - minX
        let vertical = direction == .topToBottom
        let descent = master?.descender ?? -200
        let bottom = vertical ? items.map(\.bottomY).min() ?? 0 : min((items.last?.y ?? 0) + descent, ink.minY)
        let top = vertical ? items.map(\.topY).max() ?? 0 : max(master?.ascender ?? 800, ink.isNull ? -Double.infinity : ink.maxY)
        let span = max(1.0, top - bottom)
        let scale = min(Double(bounds.height - 50) / span, Double(bounds.width - 40) / max(width, 1)) * Double(zoom)
        guard scale > 0.001 else { return }
        let baseline = (bounds.height - CGFloat(span * scale)) / 2 - CGFloat(bottom * scale)
        var start = (bounds.width - CGFloat(width * scale)) / 2 - CGFloat(minX * scale)
        if !text.isEmpty, !vertical {
            if centersActiveGlyph, items.indices.contains(activePosition), items[activePosition].name == font.glyphs[glyphIndex].name {
                let centered = bounds.midX - items[activePosition].centerX * scale
                // Keep the whole tab visible at fit scale, even if the first glyph is active.
                let left = 20 - minX * scale, right = bounds.width - 20 - maxX * scale
                start = min(max(centered, min(left, right)), max(left, right))
            }
            start += pan
        }
        self.names = items.map(\.name)
        let lineSpan = max(1, (master?.ascender ?? 800) - descent)
        caretPositions = items.map {
            let x = start + (vertical ? $0.centerX : $0.leadingX(in: $0.direction)) * scale
            let y = baseline + (vertical ? $0.topY : $0.y + lineSpan * 0.3) * scale
            return CGPoint(x: x, y: y)
        }
        pairs = items.indices.map { i in
            guard showKerning, let previous = items.kerningPredecessor(at: i) else { return nil }
            return (previous, items[i].direction)
        }
        pairIndices = items.indices.filter { pairs[$0] != nil }
        if automaticDirection { pairIndices.sort { items[$0].visualIndex < items[$1].visualIndex } }
        if !pairIndices.contains(cursor) { cursor = pairIndices.first ?? 1 }
        drawKerningCursor(source: source, layerID: layerID, scale: scale, span: lineSpan)
        for (index, item) in items.enumerated() where !item.isLineBreak {
            let rect = CGRect(x: start + item.x * scale,
                              y: baseline + (vertical ? item.bottomY : item.y + descent) * scale,
                              width: max(4, item.width * scale), height: (vertical ? item.verticalAdvance : lineSpan) * scale)
            hitRects.append((index, rect))
            let glyph = source.glyphs[item.glyphIndex]
            guard let layer = glyph.layer(for: layerID) else { continue }
            ctx.saveGState()
            ctx.translateBy(x: start + CGFloat(item.drawX * scale), y: baseline + CGFloat(item.drawY * scale))
            ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            if !GlyphPathBuilder.drawColors(for: glyph, font: source, masterID: layerID,
                                            paletteIndex: paletteIndex, in: ctx, fallback: inkColor.cgColor) {
                ctx.addPath(GlyphPathBuilder.path(for: layer, font: source, masterID: layerID))
                ctx.setFillColor(inkColor.cgColor)
                ctx.fillPath(using: .winding)
            }
            ctx.restoreGState()
        }
    }

    /// The caret between the pair being kerned and its value.
    private func drawKerningCursor(source: FontDocument, layerID: String, scale: Double, span: Double) {
        guard window?.firstResponder === self, instances.count != 1,
              pairs.indices.contains(cursor), let (previousIndex, pairDirection) = pairs[cursor] else { return }
        let vertical = direction == .topToBottom
        let x = caretPositions[cursor].x
        let center = caretPositions[cursor].y
        let top = vertical ? center : center + span * scale * 0.55
        let caret = NSBezierPath()
        if vertical {
            let half = CGFloat(source.unitsPerEm) * scale / 2
            caret.move(to: NSPoint(x: x - half, y: top))
            caret.line(to: NSPoint(x: x + half, y: top))
        } else {
            caret.move(to: NSPoint(x: x, y: center - span * scale * 0.55))
            caret.line(to: NSPoint(x: x, y: top))
        }
        caret.lineWidth = 1.5
        Tokens.accent.setStroke()
        caret.stroke()
        let pair = source.editLineKerning(master: layerID, previous: names[previousIndex],
                                          current: names[cursor], direction: pairDirection)
        let value = pair.map { GlyphsFile.number($0.value) } ?? "0"
        let label = "\(names[previousIndex]) \(names[cursor])  \(value)" + (pair.map { $0.isLeftGroup || $0.isRightGroup ? "  (grupo)" : "" } ?? "")
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
                                                         .foregroundColor: Tokens.accent]
        let size = (label as NSString).size(withAttributes: attributes)
        (label as NSString).draw(at: NSPoint(x: min(max(x - size.width / 2, 4), bounds.width - size.width - 4), y: top + 4),
                                 withAttributes: attributes)
    }

    override func mouseDown(with event: NSEvent) {
        guard !text.isEmpty, !comparesInstances else { return }
        var point = convert(event.locationInWindow, from: nil)
        if flippedPreview { point.y = bounds.height - point.y }
        if event.clickCount == 2, let index = hitRects.first(where: { $0.1.contains(point) })?.0 {
            pan = 0
            onActivate?(index)
            return
        }
        dragStart = (point.x, pan)
        guard !pairIndices.isEmpty, instances.isEmpty else { return }
        window?.makeFirstResponder(self)
        let nearest = pairIndices.min {
            let a = caretPositions[$0], b = caretPositions[$1]
            return (abs(a.y - point.y), abs(a.x - point.x)) < (abs(b.y - point.y), abs(b.x - point.x))
        } ?? 1
        cursor = nearest
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStart, direction != .topToBottom else { return }
        let x = convert(event.locationInWindow, from: nil).x
        pan = max(-bounds.width, min(bounds.width, dragStart.pan + x - dragStart.x))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) { dragStart = nil }

    override func becomeFirstResponder() -> Bool { needsDisplay = true; return true }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return true }

    /// ←/→ move the cursor; ⌥←/⌥→ kern by 10 (⌥⇧ by 1, ⌥⌘ as an exception); ⌫ removes the pair.
    override func keyDown(with event: NSEvent) {
        guard !text.isEmpty, names.count > 1, instances.isEmpty, !comparesInstances, showKerning, let key = event.specialKey else { return super.keyDown(with: event) }
        let flags = event.modifierFlags
        guard let index = pairIndices.firstIndex(of: cursor), let (previousIndex, pairDirection) = pairs[cursor] else {
            return NSSound.beep()
        }
        let previous = names[previousIndex], current = names[cursor]
        let (left, right) = pairDirection != .rightToLeft ? (previous, current) : (current, previous)
        switch key {
        case .leftArrow, .rightArrow, .upArrow, .downArrow:
            guard (direction == .topToBottom) == (key == .upArrow || key == .downArrow) else { return super.keyDown(with: event) }
            let sign: Double = key == .leftArrow || key == .upArrow ? -1 : 1
            if flags.contains(.option) {
                onKern?(left, right, sign * (flags.contains(.shift) ? 1 : 10), flags.contains(.command), pairDirection)
            } else {
                let step = direction != .rightToLeft ? Int(sign) : -Int(sign)
                cursor = pairIndices[min(max(index + step, 0), pairIndices.count - 1)]
                needsDisplay = true
            }
        case .delete, .deleteForward:
            onRemoveKern?(left, right, pairDirection)
        default:
            super.keyDown(with: event)
        }
    }

    private func drawCheckerboard() {
        let size: CGFloat = 9
        let alternate = paper.blended(withFraction: 0.1, of: inkColor) ?? UI.canvasOutside
        var row = 0
        var y: CGFloat = 0
        while y < bounds.height {
            var col = 0
            var x: CGFloat = 0
            while x < bounds.width {
                let color = (row + col) % 2 == 0 ? paper : alternate
                color.setFill()
                NSRect(x: x, y: y, width: size, height: size).fill()
                x += size
                col += 1
            }
            y += size
            row += 1
        }
    }
}
