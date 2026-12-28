import AppKit
import TipusCore

private struct CanvasNote {
    var fields: PlistExtras
    var position: CGPoint
    var kind: Int { fields["type"]?.text.flatMap(Int.init) ?? 1 }
    var text: String { fields["text"]?.text ?? "" }
    var width: Double { fields["width"]?.text.flatMap(Double.init) ?? 100 }
    var angle: Double { (fields["angle"]?.text.flatMap(Double.init) ?? 0) * .pi / 180 }

    init?(_ record: PlistValue) {
        guard let dict = record.dict else { return nil }
        fields = dict
        let raw = dict["pos"] ?? dict["position"]
        let values = raw?.array?.compactMap { $0.text.flatMap(Double.init) }
            ?? raw?.text?.trimmingCharacters(in: CharacterSet(charactersIn: "{}()"))
                .split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) } ?? [0, 0]
        guard values.count == 2, values.allSatisfy(\.isFinite) else { return nil }
        position = CGPoint(x: values[0], y: values[1])
        guard width.isFinite, angle.isFinite, abs(width) <= 1e7 else { return nil }
    }

    init(from start: CGPoint, to end: CGPoint, type: Int) {
        fields = ["type": .number(String(type))]
        position = start
        let length = hypot(end.x - start.x, end.y - start.y)
        if length > 0, type > 1 {
            fields["width"] = .number(GlyphsFile.number(type == 3 ? 2 * length : length))
            if type == 2 {
                fields["angle"] = .number(GlyphsFile.number(atan2(end.y - start.y, end.x - start.x) * 180 / .pi))
            }
        }
    }

    func record(legacy: Bool) -> PlistValue {
        var dict = fields
        let x = GlyphsFile.number(position.x), y = GlyphsFile.number(position.y)
        dict["position"] = legacy ? .string("{\(x), \(y)}") : nil
        dict["pos"] = legacy ? nil : .array([.number(x), .number(y)])
        return .dict(dict)
    }

    func shape(in editor: EditorView) -> NSBezierPath {
        let p = editor.toView(position)
        let size = max(4, abs(width) * editor.scale)
        let path = NSBezierPath()
        switch kind {
        case 2:
            let q = CGPoint(x: p.x + cos(angle) * size, y: p.y + sin(angle) * size)
            path.move(to: p)
            path.line(to: q)
            for delta in [-0.48, 0.48] {
                let arm = min(size * 0.5, 10)
                path.move(to: q)
                path.line(to: CGPoint(x: q.x - cos(angle + delta) * arm, y: q.y - sin(angle + delta) * arm))
            }
        case 3:
            path.appendOval(in: CGRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size))
        case 4, 5:
            path.move(to: CGPoint(x: p.x - size / 2, y: p.y))
            path.line(to: CGPoint(x: p.x + size / 2, y: p.y))
            if kind == 4 {
                path.move(to: CGPoint(x: p.x, y: p.y - size / 2))
                path.line(to: CGPoint(x: p.x, y: p.y + size / 2))
            }
        default: path.appendOval(in: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4))
        }
        return path
    }

    func hit(_ point: CGPoint, in editor: EditorView) -> Bool {
        let p = editor.toView(position)
        if hypot(point.x - p.x, point.y - p.y) < 8 { return true }
        if kind == 1 {
            let w = (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width
            return CGRect(x: p.x, y: p.y - 10, width: w + 10, height: 20).contains(point)
        }
        let size = max(4, abs(width) * editor.scale)
        let x = point.x - p.x, y = point.y - p.y
        if kind == 3 { return abs(hypot(x, y) - size / 2) <= 6 }
        if kind == 2 {
            let projection = x * cos(angle) + y * sin(angle)
            return projection >= -6 && projection <= size + 6 && abs(x * sin(angle) - y * cos(angle)) <= 6
        }
        return (abs(y) <= 6 && abs(x) <= size / 2 + 6)
            || (kind == 4 && abs(x) <= 6 && abs(y) <= size / 2 + 6)
    }

    func draw(in editor: EditorView, selected: Bool) {
        let p = editor.toView(position)
        let color: NSColor = selected ? .controlAccentColor : .systemOrange
        color.setStroke()
        let path = shape(in: editor)
        path.lineWidth = 1.7
        path.lineCapStyle = .round
        path.stroke()
        if selected {
            color.setFill()
            NSBezierPath(ovalIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)).fill()
        }
        if !text.isEmpty {
            (text as NSString).draw(at: CGPoint(x: p.x + 7, y: p.y - 8),
                withAttributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: color])
        }
    }
}

extension EditorView {
    func drawAnnotations(_ layer: Layer) {
        let notes = layer.extra["annotations"]?.array ?? []
        for (i, item) in notes.enumerated() where sketch?.noteIndex != i {
            CanvasNote(item)?.draw(in: self, selected: tool == .annotation && toolPalette.selection?.index == i)
        }
    }

    func selectAnnotation(at p: CGPoint, clicks: Int, gesture: SketchGesture) -> Bool {
        let notes = gesture.original.extra["annotations"]?.array ?? []
        toolPalette.selection = nil
        session.selection = []
        session.selectedAnchors = []
        session.selectedComponents = []
        session.selectedGuides = []
        needsDisplay = true
        guard toolPalette.noteType == 0 else { return true }
        guard let index = notes.indices.reversed().first(where: { CanvasNote(notes[$0])?.hit(toView(p), in: self) == true })
        else { return false }
        toolPalette.selection = (gesture.context, index, notes[index])
        gesture.noteIndex = index
        if clicks == 2, let note = CanvasNote(notes[index]), note.kind == 1 {
            editAnnotationText(note, index: index, draft: gesture)
            return false
        }
        return true
    }

    private func draftNote(_ draft: SketchGesture) -> CanvasNote? {
        if let index = draft.noteIndex, let items = draft.original.extra["annotations"]?.array,
           items.indices.contains(index), var note = CanvasNote(items[index]) {
            note.position.x += draft.end.x - draft.start.x
            note.position.y += draft.end.y - draft.start.y
            return note
        }
        guard toolPalette.noteType > 0 else { return nil }
        return CanvasNote(from: draft.start, to: draft.end, type: toolPalette.noteType)
    }

    func drawAnnotationDraft(_ draft: SketchGesture) {
        draftNote(draft)?.draw(in: self, selected: true)
    }

    func finishAnnotation(_ draft: SketchGesture) {
        guard let note = draftNote(draft) else { return }
        if draft.noteIndex != nil && draft.start == draft.end { return }
        if note.kind == 1, draft.noteIndex == nil {
            editAnnotationText(note, index: nil, draft: draft)
        } else { storeNote(note, index: draft.noteIndex, draft: draft) }
    }

    private func editAnnotationText(_ existing: CanvasNote, index: Int?, draft: SketchGesture) {
        let alert = NSAlert()
        alert.messageText = "Anotação"
        let field = NSTextField(string: existing.text)
        field.frame = CGRect(x: 0, y: 0, width: 300, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancelar")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty else { return }
        var note = existing
        note.fields["text"] = .string(field.stringValue)
        storeNote(note, index: index, draft: draft)
    }

    private func storeNote(_ note: CanvasNote, index: Int?, draft: SketchGesture) {
        guard DrawingContext(session) == draft.context, session.currentLayer == draft.original else { return }
        var notes = draft.original.extra["annotations"]?.array ?? []
        let record = note.record(legacy: session.font.sourceFormatVersion < 3)
        if let index {
            guard notes.indices.contains(index), notes[index] != record else { return }
            notes[index] = record
        } else { notes.append(record) }
        toolPalette.selection = (draft.context, index ?? notes.count - 1, record)
        session.mutateCurrentLayer { $0.extra["annotations"] = .array(notes) }
    }

    func deleteAnnotation() -> Bool {
        guard let selected = toolPalette.selection, selected.context == DrawingContext(session),
              var notes = session.currentLayer?.extra["annotations"]?.array, notes.indices.contains(selected.index),
              notes[selected.index] == selected.value else { return false }
        notes.remove(at: selected.index)
        toolPalette.selection = nil
        session.mutateCurrentLayer { $0.extra["annotations"] = notes.isEmpty ? nil : .array(notes) }
        return true
    }
}
