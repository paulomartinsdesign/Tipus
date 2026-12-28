import AppKit
import TipusCore

/// The controls belong to a single editor. None of their display choices
/// (including ppem) should modify the document or its undo stack.
final class CanvasToolPalette: NSObject {
    weak var editor: EditorView?
    var selection: (context: DrawingContext, index: Int, value: PlistValue)?
    private let controls = NSStackView()
    private let notice = NSTextField(labelWithString: "")
    private let notes = NSSegmentedControl()
    private let value = NSTextField(labelWithString: "12 px")
    private let stepper = NSStepper()
    private let rendering = NSPopUpButton()
    var noteType: Int {
        get { notes.selectedSegment }
        set { notes.selectedSegment = newValue }
    }
    var pixels: Int { stepper.integerValue }
    var monochrome: Bool { rendering.indexOfSelectedItem == 1 }

    override init() {
        super.init()
        let types = [("cursorarrow", "Selecionar e mover"), ("textformat", "Texto"), ("arrow.up.right", "Seta"),
                     ("circle", "Círculo"), ("plus", "Mais"), ("minus", "Menos")]
        notes.segmentCount = types.count
        notes.trackingMode = .selectOne
        for (index, type) in types.enumerated() {
            notes.setImage(UI.symbol(type.0, size: 13, weight: .medium), forSegment: index)
            notes.setToolTip(type.1, forSegment: index)
            notes.setWidth(29, forSegment: index)
        }
        notes.selectedSegment = 0
        notes.target = self
        notes.action = #selector(change)
        stepper.minValue = 4
        stepper.maxValue = 256
        stepper.integerValue = 12
        stepper.valueWraps = false
        stepper.controlSize = .small
        stepper.setAccessibilityLabel("Pixels por em")
        stepper.target = self
        stepper.action = #selector(change)
        value.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        rendering.addItems(withTitles: ["Tons de cinza", "Monocromático"])
        rendering.controlSize = .small
        rendering.target = self
        rendering.action = #selector(change)
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.spacing = 5
        controls.edgeInsets = .init(top: 3, left: 6, bottom: 3, right: 6)
        controls.wantsLayer = true
        controls.layer?.cornerRadius = 7
        notice.font = .systemFont(ofSize: 11, weight: .medium)
        notice.drawsBackground = true
        notice.backgroundColor = .controlBackgroundColor
        notice.textColor = .labelColor
    }

    @objc private func change() {
        value.stringValue = "\(pixels) px"
        if editor?.tool == .annotation { selection = nil }
        if let editor {
            layout(in: editor)
            editor.window?.makeFirstResponder(editor)
            editor.needsDisplay = true
        }
    }

    func update(in editor: EditorView) {
        self.editor = editor
        selection = nil
        hideMessage()
        controls.removeFromSuperview()
        for view in controls.arrangedSubviews {
            controls.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        switch editor.tool {
        case .annotation: controls.addArrangedSubview(notes)
        case .instructor:
            controls.addArrangedSubview(value)
            controls.addArrangedSubview(stepper)
            controls.addArrangedSubview(rendering)
            controls.toolTip = "Prévia do contorno. Clique com o botão direito nos nós para editar instruções TrueType."
        default: return
        }
        editor.addSubview(controls)
        layout(in: editor)
    }

    func setPreviewing(_ preview: Bool) {
        controls.isHidden = preview
        notice.isHidden = preview
    }

    func message(_ text: String, in editor: EditorView) {
        notice.stringValue = "  \(text)  "
        editor.addSubview(notice)
        layout(in: editor)
    }

    func hideMessage() { notice.removeFromSuperview() }

    func layout(in editor: EditorView) {
        if controls.superview != nil {
            let size = controls.fittingSize
            let x = editor.tool == .instructor ? editor.bounds.maxX - size.width - 12 : editor.bounds.midX - size.width / 2
            controls.frame = CGRect(x: max(0, x.rounded()), y: 12, width: size.width, height: size.height)
            controls.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.96).cgColor
        }
        if notice.superview != nil {
            notice.sizeToFit()
            let w = min(notice.frame.width, editor.bounds.width)
            notice.frame = CGRect(x: (editor.bounds.width - w) / 2, y: 50, width: w, height: 20)
        }
    }
}

extension EditorView {
    /// Rasterize at the requested pixels per em, aligned to the font origin.
    /// This preview samples outlines and doesn't execute external hint programs.
    func instructorBitmap(_ layer: Layer) -> CGImage? {
        let path = GlyphPathBuilder.path(for: layer, font: session.font, masterID: session.currentMasterID)
        let box = path.boundingBoxOfPath
        let factor = CGFloat(toolPalette.pixels) / CGFloat(max(1, session.font.unitsPerEm))
        let target = box.applying(CGAffineTransform(scaleX: factor, y: factor)).integral.insetBy(dx: -1, dy: -1)
        guard !box.isEmpty, target.origin.x.isFinite, target.origin.y.isFinite,
              (1...1024).contains(target.width), (1...1024).contains(target.height),
              let context = CGContext(data: nil, width: Int(target.width), height: Int(target.height),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setShouldAntialias(!toolPalette.monochrome)
        context.translateBy(x: -target.minX, y: -target.minY)
        context.scaleBy(x: factor, y: factor)
        context.setFillColor(NSColor.labelColor.cgColor)
        context.addPath(path)
        context.fillPath()
        return context.makeImage()
    }

    func drawInstructorPreview(_ layer: Layer) {
        guard let image = instructorBitmap(layer), let context = NSGraphicsContext.current?.cgContext else { return }
        let side = CGFloat(max(image.width, image.height))
        let zoom = max(1, floor(132 / side))
        let factor = min(150 / side, zoom)
        let w = CGFloat(image.width) * factor, h = CGFloat(image.height) * factor
        let rect = CGRect(x: bounds.maxX - w - 20, y: 56, width: w, height: h)
        NSColor.controlBackgroundColor.setFill()
        NSBezierPath(roundedRect: rect.insetBy(dx: -5, dy: -5), xRadius: 6, yRadius: 6).fill()
        context.saveGState()
        context.interpolationQuality = .none
        context.draw(image, in: rect)
        context.restoreGState()
    }
}
