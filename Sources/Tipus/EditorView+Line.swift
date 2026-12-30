import AppKit
import TipusCore

/// The text around the glyph being edited: the active tab's text set in the
/// current master (Return starts a new line), neighbours drawn filled, double
/// click (select tool) to edit another glyph, and the text tool to type.
extension EditorView {

    var verticalText: Bool { writingDirection == .topToBottom }
    private var halfColumn: Double { Double(session.font.unitsPerEm) / 2 }

    var lineItems: [EditLineItem] {
        session.font.editLine(names: lineNames, masterID: session.currentMasterID, kerning: kerningMode != .off,
                              placeholder: session.currentGlyph?.name, direction: writingDirection,
                              automaticDirection: automaticDirection, features: positioningFeatures)
    }

    /// The pair before the glyph being edited, shown in the Info box while the
    /// text tool is active and kerning is shown.
    var kerningPair: (left: String, right: String, direction: EditLineDirection)? {
        guard tool == .text, kerningMode != .off else { return nil }
        let items = lineItems
        guard let active = activeItemIndex(in: items), let predecessor = items.kerningPredecessor(at: active) else { return nil }
        let direction = items[active].direction
        let previous = items[predecessor].name, current = items[active].name
        return direction != .rightToLeft ? (previous, current, direction) : (current, previous, direction)
    }

    /// Position of the glyph being edited in the line, nil when the line doesn't have it.
    func activeItemIndex(in items: [EditLineItem]) -> Int? {
        if items.indices.contains(activePosition), items[activePosition].glyphIndex == session.currentGlyphIndex {
            return activePosition
        }
        return items.firstIndex { $0.glyphIndex == session.currentGlyphIndex }
    }

    /// Drawing position of the glyph being edited: the coordinate origin of the view.
    func activeOffset(_ items: [EditLineItem]) -> (x: Double, y: Double) {
        activeItemIndex(in: items).map { (items[$0].drawX, items[$0].drawY) } ?? (0, 0)
    }

    var metrics: (ascender: Double, descender: Double) {
        let master = session.font.masters.first { $0.id == session.currentMasterID } ?? session.font.primaryMaster
        return (master?.ascender ?? 800, master?.descender ?? -200)
    }

    /// Palette color of a palette entry (in the palette shown), nil for the text color.
    func paletteColor(_ index: Int) -> NSColor? {
        let palettes = session.font.colorPalettes
        guard !palettes.isEmpty else { return nil }
        let palette = palettes[min(max(session.shownPalette, 0), palettes.count - 1)]
        guard palette.indices.contains(index) else { return nil }
        let c = palette[index]
        return NSColor(srgbRed: CGFloat(c.red) / 255, green: CGFloat(c.green) / 255,
                       blue: CGFloat(c.blue) / 255, alpha: CGFloat(c.alpha) / 255)
    }

    /// Fills a glyph at the context's current transform: its color layers in
    /// their palette colors when it has them, else `fallback`.
    func fillGlyph(_ glyph: Glyph, in ctx: CGContext, fallback: NSColor) {
        let master = session.currentMasterID
        if GlyphPathBuilder.drawColors(for: glyph, font: session.font, masterID: master,
                                        paletteIndex: session.shownPalette, in: ctx, fallback: fallback.cgColor) { return }
        guard let layer = glyph.layer(for: master) else { return }
        ctx.addPath(GlyphPathBuilder.path(for: layer, font: session.font, masterID: master))
        ctx.setFillColor(fallback.cgColor)
        ctx.fillPath(using: .winding)
    }

    func drawNeighbours(items: [EditLineItem], active: Int, ink: NSColor = UI.canvasOutline.withAlphaComponent(0.82)) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let base = (x: items[active].drawX, y: items[active].drawY)
        let m = metrics
        for (i, item) in items.enumerated() where i != active && !item.isLineBreak {
            let glyph = session.font.glyphs[item.glyphIndex]
            let corner = toView(CGPoint(x: item.drawX - base.x, y: item.drawY - base.y))
            let cell = item.positionedInk ?? textCell(item, metrics: m)
            let low = toView(CGPoint(x: cell.minX - base.x, y: cell.minY - base.y))
            let high = toView(CGPoint(x: cell.maxX - base.x, y: cell.maxY - base.y))
            guard high.x >= 0, low.x < bounds.width, high.y > 0, low.y < bounds.height else { continue }
            ctx.saveGState()
            ctx.translateBy(x: corner.x, y: corner.y)
            ctx.scaleBy(x: scale, y: scale)
            fillGlyph(glyph, in: ctx, fallback: ink)
            ctx.restoreGState()
        }
    }

    /// Kerning values above the pairs that have them (text tool, kerning shown):
    /// rose for negative, green for positive, outlined for glyph exceptions.
    func drawKerningValues(items: [EditLineItem]) {
        guard kerningMode != .off else { return }
        let base = activeOffset(items)
        let ascender = metrics.ascender
        let font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold)
        for i in items.indices.dropFirst() where items[i].kerning != 0 {
            let item = items[i]
            let labelX = verticalText ? item.centerX + halfColumn : item.leadingX(in: item.direction)
            let labelY = verticalText ? item.topY : item.y + ascender
            let p = toView(CGPoint(x: labelX - base.x, y: labelY - base.y))
            guard p.x > -40, p.x < bounds.width + 40, p.y > -20, p.y < bounds.height else { continue }
            let value = items[i].kerning
            let text = (value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value))
                .replacingOccurrences(of: "-", with: "−") as NSString
            let color = value < 0 ? Tokens.rose : Tokens.positive
            let size = text.size(withAttributes: [.font: font])
            let box = NSRect(x: p.x - size.width / 2 - 4, y: p.y + 6, width: size.width + 8, height: size.height + 3)
            let shape = NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3)
            guard let previous = items.kerningPredecessor(at: i) else { continue }
            let pair = session.font.editLineKerning(master: session.currentMasterID,
                                                  previous: items[previous].name, current: items[i].name,
                                                  direction: item.direction)
            let exception = pair.map { !$0.isLeftGroup && !$0.isRightGroup } ?? false
            if exception {
                color.setStroke()
                shape.lineWidth = 1
                shape.stroke()
            } else {
                color.withAlphaComponent(0.85).setFill()
                shape.fill()
            }
            text.draw(at: NSPoint(x: box.minX + 4, y: box.minY + 1.5),
                      withAttributes: [.font: font, .foregroundColor: exception ? color : NSColor.white])
        }
    }

    /// Pen position of the caret position `c` (a line break moves it to the
    /// start of the next line).
    private func caretPoint(_ c: Int, items: [EditLineItem]) -> (x: Double, y: Double) {
        guard !items.isEmpty else { return (0, 0) }
        if verticalText {
            if c <= 0 { return (items[0].centerX, items[0].topY) }
            let previous = items[min(c, items.count) - 1]
            if previous.isLineBreak { return (previous.x - session.font.editLineHeight, 0) }
            return (previous.centerX, previous.bottomY)
        }
        if automaticDirection {
            let p = mixedCaret(c, trailing: trailingCaret, items: items)
            return (p.x, p.y)
        }
        if c <= 0 { return (items[0].leadingX(in: writingDirection), items[0].y) }
        let previous = items[min(c, items.count) - 1]
        if previous.isLineBreak { return (0, previous.y - session.font.editLineHeight) }
        return (previous.trailingX(in: writingDirection), previous.y)
    }

    func drawCaret(items: [EditLineItem]) {
        let base = activeOffset(items)
        let p = caretPoint(caret, items: items)
        let x = p.x - base.x, y = p.y - base.y
        let path = NSBezierPath()
        if verticalText {
            path.move(to: toView(CGPoint(x: x - halfColumn, y: y)))
            path.line(to: toView(CGPoint(x: x + halfColumn, y: y)))
        } else {
            let m = metrics
            path.move(to: toView(CGPoint(x: x, y: y + m.descender)))
            path.line(to: toView(CGPoint(x: x, y: y + m.ascender)))
        }
        path.lineWidth = 1.5
        NSColor.controlAccentColor.setStroke()
        path.stroke()
    }

    private func textCell(_ item: EditLineItem, metrics: (ascender: Double, descender: Double)) -> CGRect {
        if verticalText {
            return CGRect(x: item.centerX - halfColumn, y: item.bottomY, width: 2 * halfColumn, height: item.verticalAdvance)
        }
        if item.attachmentBase != nil {
            let padding = 2 / max(scale, 0.001)
            let ink = item.positionedInk ?? CGRect(x: item.drawX, y: item.drawY, width: 0, height: 0)
            return ink.insetBy(dx: -padding, dy: -padding)
        }
        return CGRect(x: item.x, y: item.drawY + metrics.descender, width: item.width, height: metrics.ascender - metrics.descender)
    }

    /// Selection shading and clicks use the same advance cell.
    func drawTextSelection(items: [EditLineItem]) {
        let selected = textSelection.clamped(to: items.count).indices
        guard !selected.isEmpty else { return }
        let base = activeOffset(items)
        let m = metrics
        NSColor.selectedTextBackgroundColor.withAlphaComponent(0.6).setFill()
        for i in selected where !items[i].isLineBreak {
            let item = items[i]
            let cell = textCell(item, metrics: m)
            let a = toView(CGPoint(x: cell.minX - base.x, y: cell.minY - base.y))
            let b = toView(CGPoint(x: cell.maxX - base.x, y: cell.maxY - base.y))
            NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y)).fill()
        }
    }

    /// The glyph under a point (font units, relative to the glyph being edited).
    func linePosition(at point: CGPoint) -> Int? {
        let items = lineItems
        let base = activeOffset(items)
        let x = Double(point.x) + base.x, y = Double(point.y) + base.y
        let m = metrics
        let location = CGPoint(x: x, y: y)
        // A zero-advance mark occupies its base's cell. Hit the mark first.
        if let mark = items.indices.reversed().first(where: {
            items[$0].attachmentBase != nil && textCell(items[$0], metrics: m).contains(location)
        }) { return mark }
        return items.firstIndex { !$0.isLineBreak && textCell($0, metrics: m).contains(location) }
    }

    /// Runs `body` keeping the text where it is on screen while the glyph being
    /// edited (the coordinate origin) changes.
    private func keepingLineStill(_ body: () -> Void) {
        let before = activeOffset(lineItems)
        let start = CGPoint(x: origin.x - CGFloat(before.x) * scale, y: origin.y - CGFloat(before.y) * scale)
        body()
        let after = activeOffset(lineItems)
        origin = CGPoint(x: start.x + CGFloat(after.x) * scale, y: start.y + CGFloat(after.y) * scale)
        needsDisplay = true
    }

    /// Makes the glyph at `position` the one being edited, without moving the text.
    func activate(position: Int) {
        let items = lineItems
        guard items.indices.contains(position), !items[position].isLineBreak else { return }
        keepingLineStill {
            activePosition = position
            lastGlyphIndex = items[position].glyphIndex
            session.selectGlyph(index: items[position].glyphIndex)
        }
        onActivePositionChanged?(position)
    }

    /// Home/End: the previous or next glyph of the font takes the place of the
    /// current one in the text (with `visibleOnly`, of the glyphs the font view shows).
    func stepGlyph(forward: Bool, visibleOnly: Bool) {
        let order = visibleOnly ? (visibleGlyphOrder?() ?? []) : Array(session.font.glyphs.indices)
        guard !order.isEmpty else { return NSSound.beep() }
        let index: Int
        if let here = order.firstIndex(of: session.currentGlyphIndex) {
            let next = forward ? here + 1 : here - 1
            guard order.indices.contains(next) else { return NSSound.beep() }
            index = order[next]
        } else {
            index = forward ? order[0] : order[order.count - 1]
        }
        replaceActiveGlyph(with: index)
    }

    /// The glyph `index` takes the place of the one being edited in the text
    /// (Home/End, or a glyph picked in the sidebar); without one in the text,
    /// it just becomes the glyph being edited.
    func replaceActiveGlyph(with index: Int) {
        guard session.font.glyphs.indices.contains(index) else { return }
        let items = lineItems
        guard let active = activeItemIndex(in: items) else {
            lastGlyphIndex = index
            session.selectGlyph(index: index)
            return
        }
        var names = lineNames
        // A placeholder stays one: it (and every other placeholder) shows the new glyph.
        if names[active] != FontDocument.placeholderName { names[active] = session.font.glyphs[index].name }
        keepingLineStill {
            lineNames = names
            activePosition = active
            lastGlyphIndex = index
            onLineEdited?(names, active)
            session.selectGlyph(index: index)
        }
        onActivePositionChanged?(active)
    }

    // MARK: - Copy and paste (text tool)

    /// ⌘C with the text tool: the selected stretch, or the tab's whole text,
    /// as plain text ("/name" where a glyph has no character).
    @objc func copy(_ sender: Any?) {
        if tool != .text { return copyShapes() }
        guard !lineNames.isEmpty else { return NSSound.beep() }
        let selected = textSelection.clamped(to: lineNames.count).indices
        let names = selected.isEmpty ? lineNames : selected.map { lineNames[$0] }
        editPasteboard.clearContents()
        editPasteboard.setString(session.font.editText(forNames: names), forType: .string)
    }

    /// ⌘X with the text tool: copies the selected stretch and takes it out.
    @objc func cut(_ sender: Any?) {
        if tool != .text { return cutShapes() }
        guard !textSelection.clamped(to: lineNames.count).indices.isEmpty else { return NSSound.beep() }
        copy(sender)
        replaceTextSelection(with: [])
    }

    /// ⌘V with the text tool: the pasted text's glyphs at the caret, in place
    /// of the selected stretch.
    @objc func paste(_ sender: Any?) {
        if tool != .text { return pasteShapes(from: editPasteboard) }
        guard let text = editPasteboard.string(forType: .string) else { return NSSound.beep() }
        let names = session.font.editNames(inText: text)
        guard !names.isEmpty else { return NSSound.beep() }
        insertGlyphs(names)
    }

    // MARK: - Copy and paste (shapes)

    /// Paths with a selected node, and the selected components and anchors.
    private var shapeClip: LayerClip? {
        guard let layer = session.currentLayer else { return nil }
        let clip = layer.clip(pathsWithSelection: Set(session.selection.map(\.path)),
                              components: session.selectedComponents, anchors: session.selectedAnchors)
        return clip.isEmpty ? nil : clip
    }

    /// ⌘C outside the text tool: the selected shapes (all of the layer when
    /// nothing is selected).
    func copyShapes() {
        guard let data = shapeClip?.data() else { return NSSound.beep() }
        editPasteboard.clearContents()
        editPasteboard.setData(data, forType: NSPasteboard.PasteboardType(LayerClip.pasteboardType))
    }

    /// ⌘X: copies the selected shapes and removes them (whole paths).
    func cutShapes() {
        guard !session.selection.isEmpty || !session.selectedComponents.isEmpty || !session.selectedAnchors.isEmpty
        else { return NSSound.beep() }
        copyShapes()
        let paths = Set(session.selection.map(\.path)), components = session.selectedComponents, anchors = session.selectedAnchors
        session.mutateCurrentLayer { layer in
            layer.removePaths(paths)
            layer.removeComponents(components)
            layer.removeAnchors(anchors)
        }
        session.selection.removeAll()
        needsDisplay = true
    }

    /// ⌘V: the copied shapes into the current layer, selected.
    func pasteShapes(from board: NSPasteboard) {
        if let clip = VectorPaste.native(from: board) { return insertShapes(clip, external: false) }
        if let clip = VectorPaste.external(from: board) { return insertShapes(clip, external: true) }
        toolPalette.message("Sem contornos. No Illustrator, ative PDF na área de transferência e copie novamente.", in: self)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.toolPalette.hideMessage() }
        NSSound.beep()
    }

    func insertShapes(_ clip: LayerClip, external: Bool) {
        guard !clip.isEmpty, session.currentLayer != nil else { return NSSound.beep() }
        toolPalette.hideMessage()
        if external, tool != .select { tool = .select }
        var added: (paths: Range<Int>, components: Range<Int>, anchors: Range<Int>) = (0..<0, 0..<0, 0..<0)
        session.mutateCurrentLayer { added = $0.paste(clip) }
        guard let layer = session.currentLayer else { return }
        session.selection = Set(added.paths.flatMap { p in layer.paths[p].nodes.indices.map { NodeRef(path: p, node: $0) } })
        session.selectedComponents = Set(added.components)
        session.selectedAnchors = Set(added.anchors)
        session.selectedGuides.removeAll()
        if external, !bounds.isEmpty {
            let visible = bounds.insetBy(dx: 12, dy: 12)
            if clip.paths.contains(where: { path in
                path.nodes.contains { !visible.contains(toView($0.point)) }
            }) { fitToView() }
        }
        needsDisplay = true
    }

    /// Editar → Selecionar tudo with the text tool: the whole text.
    func selectAllText() {
        textSelection = EditTextSelection(caret: lineNames.count, anchor: 0)
        textSelection = textSelection.clamped(to: lineNames.count)
    }

    /// Puts `names` in place of the selected stretch (or at the caret).
    private func replaceTextSelection(with names: [String]) {
        guard let result = textSelection.replacing(in: lineNames, with: names) else { return NSSound.beep() }
        caret = result.caret
        trailingCaret = automaticDirection && !names.isEmpty && names.last != FontDocument.lineBreakName
        commitLine(result.names)
    }

    /// Inserts glyphs at the caret, replacing the selected stretch (text tool),
    /// or after the glyph being edited.
    func insertGlyphs(_ names: [String]) {
        guard !names.isEmpty else { return }
        if lineNames.isEmpty {
            lineNames = []
            caret = 0
        } else if tool != .text {
            caret = min(lineNames.count, (activeItemIndex(in: lineItems) ?? lineNames.count - 1) + 1)
        }
        replaceTextSelection(with: names)
    }

    // MARK: - Text tool

    /// Puts the caret at the position nearest to `point`; with `extend` the
    /// selected stretch reaches it.
    func placeCaret(at point: CGPoint, extend: Bool = false) {
        let items = lineItems
        guard !items.isEmpty else { return }
        let base = activeOffset(items)
        let x = Double(point.x) + base.x, y = Double(point.y) + base.y
        let m = metrics
        let vertical = verticalText
        let across = vertical ? x : y - (m.ascender + m.descender) / 2
        if let i = items.indices.reversed().first(where: {
            items[$0].attachmentBase != nil && textCell(items[$0], metrics: m).contains(CGPoint(x: x, y: y))
        }) {
            if automaticDirection {
                moveMixedCaret(to: MixedCaret(item: items[i], index: i, right: items[i].direction == .rightToLeft),
                               extend: extend)
            } else {
                textSelection.move(to: i, extend: extend)
                followCaret()
            }
            return
        }
        if automaticDirection {
            moveMixedCaret(to: nearestMixedCaret(x: x, y: across, items: items), extend: extend)
            return
        }
        let along = vertical ? y : x
        let positions = (0...items.count).map { index -> (index: Int, across: Double, along: Double) in
            let p = caretPoint(index, items: items)
            return vertical ? (index, p.x, p.y) : (index, p.y, p.x)
        }
        guard let position = positions.min(by: {
            (abs($0.across - across), abs($0.along - along)) < (abs($1.across - across), abs($1.along - along))
        })?.index else { return }
        guard extend || position != caret || textSelection.anchor != nil else { return followCaret() }
        textSelection.move(to: position, extend: extend)
        followCaret()
    }

    /// The glyph after the caret is the one being edited; at the end of a line
    /// (or of the text) the one before it.
    private func glyphPosition(forCaret c: Int, names: [String]) -> Int? {
        let isGlyph = { (i: Int) in names.indices.contains(i) && names[i] != FontDocument.lineBreakName }
        if isGlyph(c) { return c }
        if isGlyph(c - 1) { return c - 1 }
        return names.indices.reversed().first { $0 < c && isGlyph($0) } ?? names.indices.first { isGlyph($0) }
    }

    func followCaret() {
        let items = lineItems
        let preferPrevious = automaticDirection && trailingCaret && caret > 0 && !items.sameRun(before: caret)
        let target = preferPrevious ? caret - 1 : caret
        if let position = glyphPosition(forCaret: target, names: lineNames), position != activeItemIndex(in: items) {
            activate(position: position)
        } else {
            needsDisplay = true
        }
        scrollCaretVisible()
    }

    /// Pans the view so the caret stays inside it.
    func scrollCaretVisible() {
        let items = lineItems
        guard !items.isEmpty else { return }
        let base = activeOffset(items)
        let p = caretPoint(caret, items: items)
        let m = metrics
        let x = origin.x + CGFloat(p.x - base.x) * scale
        let top = origin.y + CGFloat(p.y - base.y + (verticalText ? 0 : m.ascender)) * scale
        let bottom = origin.y + CGFloat(p.y - base.y + (verticalText ? 0 : m.descender)) * scale
        let margin = verticalText ? min(halfColumn * scale + 20, bounds.width / 2) : min(80, bounds.width / 4)
        if x < margin { origin.x += margin - x }
        if x > bounds.width - margin { origin.x -= x - (bounds.width - margin) }
        if bottom < 20 { origin.y += 20 - bottom }
        if top > bounds.height - 20 { origin.y -= top - (bounds.height - 20) }
        needsDisplay = true
    }

    private func commitLine(_ names: [String]) {
        guard let position = glyphPosition(forCaret: caret, names: names),
              let index = names[position] == FontDocument.placeholderName ? session.currentGlyphIndex
                : session.font.glyphIndex(named: names[position]) else { return NSSound.beep() }
        keepingLineStill {
            lineNames = names
            activePosition = position
            lastGlyphIndex = index
            onLineEdited?(names, position)
            session.selectGlyph(index: index)
        }
        onActivePositionChanged?(position)
        scrollCaretVisible()
    }

    /// Whether the text still has a glyph after removing index `i`.
    private func keepsAGlyph(removing i: Int) -> Bool {
        lineNames.indices.contains { $0 != i && lineNames[$0] != FontDocument.lineBreakName }
    }

    /// Spacing and kerning with the text tool: ⌃ arrows the left sidebearing
    /// (← widens), ⌘ arrows the right one (→ widens), ⌃⌘ shifts the outline,
    /// ⌥⌃ kerns with the glyph on the left and ⌥⌘ with the one on the right
    /// (→ opens the pair). ⇧ steps by 10.
    private func spacingShortcut(flags: NSEvent.ModifierFlags, delta: Double) {
        let items = lineItems
        guard let active = activeItemIndex(in: items), let li = session.currentLayerIndex else { return }
        let g = items[active].glyphIndex
        let master = session.currentMasterID
        let control = flags.contains(.control), option = flags.contains(.option), command = flags.contains(.command)
        if option && (control || command) {
            guard kerningMode != .off else { return NSSound.beep() }
            let direction = items[active].direction
            let rtl = direction == .rightToLeft
            guard let end = control != rtl ? active : items.kerningSuccessor(after: active),
                  let start = items.kerningPredecessor(at: end) else { return NSSound.beep() }
            let left = items[rtl ? end : start].name, right = items[rtl ? start : end].name
            session.mutate { $0.adjustKerning(master: master, left: left, right: right, by: delta, direction: direction) }
        } else if verticalText || kerningMode == .locked {
            NSSound.beep()
        } else if control && command {
            session.mutate { $0.adjustSidebearings(glyph: g, layer: li, left: delta, right: -delta) }
        } else if control {
            session.mutate { $0.adjustSidebearings(glyph: g, layer: li, left: -delta, right: 0) }
        } else if command {
            session.mutate { $0.adjustSidebearings(glyph: g, layer: li, left: 0, right: delta) }
        }
    }

    func applyTextAdjustment(_ event: NSEvent) -> Bool {
        var key = ShortcutKey(event)
        if verticalText && (123...126).contains(event.keyCode) {
            guard event.keyCode >= 125 else { return false }
            key = ShortcutKey(event.keyCode == 125 ? "\u{f703}" : "\u{f702}", key.flags)
        }
        guard let adjustment = (shortcutBindings?.text ?? TextAdjustment.defaults)[key] else { return false }
        spacingShortcut(flags: adjustment.original.flags, delta: adjustment.delta)
        return true
    }

    func textToolKeyDown(_ event: NSEvent) {
        if applyTextAdjustment(event) { return }
        switch event.keyCode {
        case 53: // Escape: edit the glyph after the caret (Esc again comes back)
            tool = .select
            escapeReturnsToText = true
        case 123...126:
            let vertical = verticalText
            let along = vertical ? event.keyCode >= 125 : event.keyCode <= 124
            let flags = event.modifierFlags.intersection([.control, .option, .command, .shift])
            let extend = flags.contains(.shift)
            if along {
                let positive = event.keyCode == (vertical ? 125 : 124)
                if !flags.isDisjoint(with: [.control, .option, .command]) {
                    return
                }
                if automaticDirection {
                    return stepMixedCaret(right: positive, extend: extend, items: lineItems)
                }
                let advances = positive != (writingDirection == .rightToLeft)
                let sel = textSelection.clamped(to: lineNames.count)
                if !extend, let range = sel.range {
                    caret = advances ? range.upperBound : range.lowerBound
                } else {
                    textSelection.move(to: advances ? min(lineNames.count, sel.caret + 1) : max(0, sel.caret - 1),
                                       extend: extend)
                }
            } else {
                let items = lineItems
                let here = caretPoint(caret, items: items)
                let step = event.keyCode == (vertical ? 124 : 126) ? 1.0 : -1.0
                let target = (vertical ? here.x : here.y) + step * session.font.editLineHeight
                if automaticDirection {
                    let stop = nearestMixedCaret(x: here.x, y: target, items: items)
                    guard abs(stop.y - target) < 0.0001 else { return NSSound.beep() }
                    return moveMixedCaret(to: stop, extend: extend)
                }
                var best: Int?
                var distance = Double.infinity
                for index in 0...items.count {
                    let p = caretPoint(index, items: items)
                    guard abs((vertical ? p.x : p.y) - target) < 0.0001 else { continue }
                    let delta = abs(vertical ? p.y - here.y : p.x - here.x)
                    if delta < distance { distance = delta; best = index }
                }
                guard let best else { return NSSound.beep() }
                textSelection.move(to: best, extend: extend)
            }
            followCaret()
        case 115, 119: // Home/End (fn ←/→): previous/next glyph of the font in its place
            stepGlyph(forward: event.keyCode == 119, visibleOnly: event.modifierFlags.contains(.shift))
        case 36, 76: // Return: a new line
            replaceTextSelection(with: [FontDocument.lineBreakName])
        case 51: // Delete the selected stretch, or the glyph (or line break) before the caret; the text keeps one glyph
            if !textSelection.clamped(to: lineNames.count).indices.isEmpty { return replaceTextSelection(with: []) }
            guard caret > 0, keepsAGlyph(removing: caret - 1) else { return NSSound.beep() }
            var names = lineNames
            names.remove(at: caret - 1)
            caret -= 1
            commitLine(names)
        case 117: // Forward delete
            if !textSelection.clamped(to: lineNames.count).indices.isEmpty { return replaceTextSelection(with: []) }
            guard caret < lineNames.count, keepsAGlyph(removing: caret) else { return NSSound.beep() }
            var names = lineNames
            names.remove(at: caret)
            commitLine(names)
        default:
            let typed = session.font.glyphNames(typing: event.characters ?? "")
            guard !typed.isEmpty else { return super.keyDown(with: event) }
            replaceTextSelection(with: typed)
        }
    }
}
