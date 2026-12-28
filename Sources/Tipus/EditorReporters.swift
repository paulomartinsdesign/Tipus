import AppKit
import TipusCore

/// Cache geometry in font units so panning and zooming only repaint it.
final class EditorReporters {
    private struct Input: Equatable {
        var glyph: String
        var layer: Layer
    }
    private(set) var scripts: [URL] = []
    private let queue = DispatchQueue(label: "Tipus.reporters", qos: .userInitiated)
    private var python: URL? // Accessed only on queue.
    private var input: Input?
    private var generation = 0
    private var pending: DispatchWorkItem?
    private var marks: [ReporterMark] = []
    private var errors: [String] = []

    func configure(_ scripts: [URL], editor: EditorView) {
        self.scripts = scripts
        generation += 1
        pending?.cancel()
        input = nil
        marks = []
        errors = []
        editor.needsDisplay = true
    }

    func draw(glyph: String, layer: Layer, in editor: EditorView) {
        guard !scripts.isEmpty else { return }
        let current = Input(glyph: glyph, layer: layer)
        if input != current {
            input = current
            generation += 1
            marks = []
            errors = []
            pending?.cancel()
            let request = generation
            let job = DispatchWorkItem { [weak self, weak editor, scripts] in
                guard let self else { return }
                if self.python == nil { self.python = ScriptRunner.findPython() }
                var drawing: [ReporterMark] = []
                var problems: [String] = []
                if let python = self.python {
                    for script in scripts {
                        do {
                            drawing += try ReporterRunner.marks(script: script, glyph: glyph, layer: layer, python: python)
                        } catch {
                            problems.append(script.deletingLastPathComponent().lastPathComponent + " — " + error.localizedDescription)
                        }
                    }
                } else { problems.append("Plugins de desenho requerem Python 3.") }
                DispatchQueue.main.async { [weak self, weak editor] in
                    guard let self, self.generation == request else { return }
                    self.marks = drawing
                    self.errors = problems
                    editor?.needsDisplay = true
                }
            }
            pending = job
            queue.asyncAfter(deadline: .now() + .milliseconds(80), execute: job)
        }
        func color(_ rgb: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
        func point(_ x: Double, _ y: Double) -> CGPoint { editor.toView(CGPoint(x: x, y: y)) }
        for mark in marks {
            switch mark {
            case let .line(x1, y1, x2, y2, rgb):
                color(rgb).setStroke()
                NSBezierPath.strokeLine(from: point(x1, y1), to: point(x2, y2))
            case let .circle(x, y, radius, rgb):
                let center = point(x, y), r = radius * editor.scale
                color(rgb).setStroke()
                NSBezierPath(ovalIn: NSRect(x: center.x - r, y: center.y - r, width: 2*r, height: 2*r)).stroke()
            case let .text(x, y, label, rgb):
                (label as NSString).draw(at: point(x, y), withAttributes: [.foregroundColor: color(rgb), .font: NSFont.systemFont(ofSize: 12)])
            }
        }
        for (index, error) in errors.enumerated() {
            (error as NSString).draw(at: CGPoint(x: 12, y: editor.bounds.maxY - CGFloat(index + 1) * 18),
                                     withAttributes: [.foregroundColor: NSColor.systemRed, .backgroundColor: UI.canvasBackground])
        }
    }
}
