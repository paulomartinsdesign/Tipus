import AppKit
import TipusCore

final class InspectorSectionView: NSView {
    let contentView: NSView
    private let header: SectionHeaderButton
    private let stack = NSStackView()
    private let separator = HairlineView()
    private var contentHeightConstraint: NSLayoutConstraint?
    private(set) var collapsed = false

    init(title: String, content: NSView, height: CGFloat? = nil) {
        contentView = content
        header = SectionHeaderButton(title: title, target: nil, action: nil)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        header.target = self
        header.action = #selector(toggleCollapsed(_:))

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        content.translatesAutoresizingMaskIntoConstraints = false
        if let height {
            contentHeightConstraint = content.heightAnchor.constraint(equalToConstant: height)
            contentHeightConstraint?.isActive = true
        }
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.heightAnchor.constraint(equalToConstant: 1).isActive = true

        stack.addArrangedSubview(header)
        stack.addArrangedSubview(content)
        stack.addArrangedSubview(separator)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            header.widthAnchor.constraint(equalTo: stack.widthAnchor),
            content.widthAnchor.constraint(equalTo: stack.widthAnchor),
            separator.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func releaseContent() {
        contentHeightConstraint?.isActive = false
        contentView.isHidden = false
    }

    func setContentHeight(_ height: CGFloat) {
        contentHeightConstraint?.constant = height
    }

    @objc private func toggleCollapsed(_ sender: Any?) {
        collapsed.toggle()
        header.collapsed = collapsed
        contentView.isHidden = collapsed
        separator.isHidden = collapsed
    }
}

final class InspectorView: NSView {
    enum Mode { case font, edit }

    var onSelectMaster: ((String) -> Void)?
    /// A master or brace/bracket layer row was clicked (master id or layer id).
    var onSelectLayer: ((String) -> Void)?
    var referenceIsVisible: ((String) -> Bool)?
    var referenceColor: ((String) -> NSColor)?
    var onToggleReference: ((String) -> Void)?
    var makeLayerMenu: ((String) -> NSMenu?)?
    var onEditLayer: ((String) -> Void)?
    var onAddMaster: (() -> Void)?
    var onRemoveMaster: (() -> Void)?
    var onWidthChange: ((Double) -> Void)?
    private(set) var mode: Mode = .font
    private var font = FontDocument()
    private var masterID = ""
    /// The layer being edited: the master id, or a brace/bracket layer id.
    private var layerID = ""
    private var currentGlyphIndex = 0
    private var layersSignature = ""

    private let scrollView = NSScrollView()
    private let stack = NSStackView()
    private let dimensions = DimensionsPreviewView()
    private let fitCurve = NSView()
    private let layersContent = NSView()
    private let layersStack = NSStackView()
    private let transforms = NSView()
    let palette = TransformPaletteView()
    var originPicker: TransformOriginPicker { palette.originPicker }
    private let glyphContent = NSView()
    /// The selected component (edit mode).
    let componentInspector = ComponentInspectorView()
    /// Position and size of the editor's selection (edit mode).
    let selectionInspector = SelectionInspectorView()

    var onFitCurve: ((CurveFit) -> Void)?
    private var fitFields: [NSTextField] = []
    private var fitButtons: [NSButton] = []
    private var fitValues = [56.0, 75.0]
    private var fitParameter: String?
    private var layerRows: [LayerRowView] = []
    private var layersSection: InspectorSectionView?
    private var widthField: NSTextField!
    private var glyphName = UI.label("—", size: 14, weight: .semibold)
    private var glyphUnicode = UI.label("—", size: 10, color: .secondaryLabelColor)
    private var glyphStats = UI.label("", size: 10, color: .secondaryLabelColor)
    private var lsbLabel = UI.label("", size: 11, color: .secondaryLabelColor)
    private var rsbLabel = UI.label("", size: 11, color: .secondaryLabelColor)

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        UI.inspectorBackground.setFill()
        bounds.fill()
    }

    private func build() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets()
        addSubview(scrollView)

        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stack)
        scrollView.documentView = doc

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            doc.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            doc.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            doc.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            doc.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            // Size the document to its sections. A tall viewport must not
            // stretch the gap below the diagram to fill the inspector.
            stack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 1),
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor),
        ])

        dimensions.setAccessibilityElement(true)
        dimensions.setAccessibilityRole(.image)
        dimensions.setAccessibilityLabel("Medidas verticais da mestra")
        buildFitCurve()
        buildLayers()
        buildTransforms()
        buildGlyphContent()
        rebuildSections()
    }

    // MARK: - Sections

    private func rebuildSections() {
        for view in stack.arrangedSubviews {
            (view as? InspectorSectionView)?.releaseContent()
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let layers = InspectorSectionView(title: "Camadas", content: layersContent, height: 150)
        layersSection = layers
        var sections = [
            InspectorSectionView(title: "Dimensões", content: dimensions, height: 100),
            InspectorSectionView(title: "Ajustar Curva", content: fitCurve, height: 50),
            layers,
            InspectorSectionView(title: "Transformações", content: transforms),
        ]
        if mode == .edit {
            sections.append(InspectorSectionView(title: "Seleção", content: selectionInspector))
            sections.append(InspectorSectionView(title: "Componente", content: componentInspector))
            sections.append(InspectorSectionView(title: "Glifo", content: glyphContent))
        }
        for section in sections {
            stack.addArrangedSubview(section)
            section.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        updateLayersHeight()
    }

    func configure(mode: Mode, font: FontDocument, masterID: String, currentGlyphIndex: Int, layerID: String? = nil) {
        let modeChanged = self.mode != mode
        self.mode = mode
        self.font = font
        self.masterID = masterID
        self.currentGlyphIndex = currentGlyphIndex
        if modeChanged { rebuildSections() }
        update(layerID: layerID)
    }

    func update(font: FontDocument? = nil, masterID: String? = nil, currentGlyphIndex: Int? = nil,
                layerID: String? = nil) {
        if let font { self.font = font }
        if let masterID { self.masterID = masterID }
        if let currentGlyphIndex { self.currentGlyphIndex = currentGlyphIndex }
        self.layerID = layerID ?? self.masterID
        let active = self.font.masters.first { $0.id == self.masterID }
        let baseline = active.flatMap { master in
            self.font.designMetrics(of: master).first { $0.type == "baseline" && $0.primary }?.position
        }
        dimensions.update(master: active, baseline: baseline ?? 0)
        let parameter = self.font.customParameters.first { !$0.disabled && $0.name == "Fit Curve Panel Settings" }?.value.editingText
        if parameter != fitParameter {
            fitParameter = parameter
            let values = parameter?.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) } ?? []
            fitValues = values.count == 2 && values.allSatisfy { (1...100).contains($0) } ? values : [56, 75]
            updateFitFields()
        }
        updateGlyphSection()
        let special = self.font.glyphs.indices.contains(self.currentGlyphIndex)
            ? self.font.glyphs[self.currentGlyphIndex].layers.filter { !$0.isMasterLayer } : []
        let signature = (self.font.masters.map { "\($0.id)|\($0.name)" }
            + special.map { "\($0.layerId)|\(self.font.displayName(of: $0))" }).joined(separator: ",")
        if signature != layersSignature {
            layersSignature = signature
            rebuildLayerRows()
        } else {
            updateLayerSelection()
        }
    }

    // MARK: - Fit curve

    private func buildFitCurve() {
        let endpoints = NSStackView()
        for i in fitValues.indices {
            if i == 1 { endpoints.addArrangedSubview(NSView()) }
            let field = makeField("")
            field.tag = i
            field.target = self
            field.action = #selector(changeFitLimits(_:))
            field.setAccessibilityLabel(i == 0 ? "Percentual inicial" : "Percentual final")
            endpoints.addArrangedSubview(field)
            fitFields.append(field)
        }
        let steps = NSStackView()
        steps.distribution = .fillEqually
        steps.spacing = 1
        for i in -1...8 {
            let button = NSButton(title: i == -1 ? "−" : (i == 8 ? "+" : "●"), target: self, action: #selector(clickFitStep(_:)))
            button.isBordered = false
            let dot = (0..<8).contains(i)
            button.imagePosition = .imageOnly
            button.image = UI.symbol(dot ? "circle.fill" : (i < 0 ? "minus" : "plus"), size: dot ? 8 : 11)
            button.contentTintColor = .secondaryLabelColor
            button.heightAnchor.constraint(equalToConstant: 18).isActive = true
            button.tag = i
            steps.addArrangedSubview(button)
            fitButtons.append(button)
        }
        for row in [endpoints, steps] {
            row.translatesAutoresizingMaskIntoConstraints = false
            fitCurve.addSubview(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: fitCurve.leadingAnchor, constant: 10),
                row.trailingAnchor.constraint(equalTo: fitCurve.trailingAnchor, constant: -10),
            ])
        }
        endpoints.topAnchor.constraint(equalTo: fitCurve.topAnchor, constant: 3).isActive = true
        steps.topAnchor.constraint(equalTo: endpoints.bottomAnchor, constant: 2).isActive = true
        updateFitFields()
    }

    private func updateFitFields() {
        for (index, field) in fitFields.enumerated() {
            field.stringValue = String(format: "%g%%", fitValues[index])
        }
        for button in fitButtons {
            let title: String
            switch button.tag {
            case -1: title = "Diminuir as alças"
            case 8: title = "Aumentar as alças"
            default: title = String(format: "Ajustar alças a %.1f%%", fitPercent(button.tag))
            }
            button.toolTip = title
            button.setAccessibilityLabel(title)
        }
    }

    func enableFitSteps(_ enabled: Bool) {
        for button in fitButtons { button.isEnabled = enabled && mode == .edit }
    }

    private func fitPercent(_ step: Int) -> Double {
        fitValues[0] + Double(step) * (fitValues[1] - fitValues[0]) / 7
    }

    func applyFitStep(_ step: Int) {
        guard mode == .edit, (0..<8).contains(step) else { return }
        onFitCurve?(.percentage(fitPercent(step)))
    }

    @objc private func changeFitLimits(_ sender: NSTextField) {
        let value = sender.stringValue.trimmingCharacters(in: CharacterSet(charactersIn: "% ").union(.whitespaces))
        if let percent = Double(value.replacingOccurrences(of: ",", with: ".")), (1...100).contains(percent) {
            fitValues[sender.tag] = percent
        }
        updateFitFields()
    }

    @objc private func clickFitStep(_ sender: NSButton) {
        switch sender.tag {
        case -1: onFitCurve?(.increment(-1))
        case 8: onFitCurve?(.increment(1))
        default: applyFitStep(sender.tag)
        }
    }

    // MARK: - Layers

    private func buildLayers() {
        layersContent.translatesAutoresizingMaskIntoConstraints = false
        layersStack.orientation = .vertical
        layersStack.alignment = .leading
        layersStack.spacing = 1
        layersStack.translatesAutoresizingMaskIntoConstraints = false
        layersContent.addSubview(layersStack)

        let plus = HoverIconButton(symbol: "plus", tooltip: "Nova mestra…",
                                   target: self, action: #selector(addMaster(_:)))
        let minus = HoverIconButton(symbol: "minus", tooltip: "Remover camada ou mestra…",
                                    target: self, action: #selector(removeMaster(_:)))
        let actions = HoverIconButton(symbol: "ellipsis.circle", tooltip: "Ações da camada",
                                      target: self, action: #selector(openLayerMenu(_:)))
        let buttonRow = NSStackView(views: [plus, minus, NSView(), actions])
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        buttonRow.spacing = 2
        buttonRow.translatesAutoresizingMaskIntoConstraints = false
        layersContent.addSubview(buttonRow)

        NSLayoutConstraint.activate([
            layersStack.topAnchor.constraint(equalTo: layersContent.topAnchor, constant: 5),
            layersStack.leadingAnchor.constraint(equalTo: layersContent.leadingAnchor, constant: 10),
            layersStack.trailingAnchor.constraint(equalTo: layersContent.trailingAnchor, constant: -10),

            buttonRow.topAnchor.constraint(equalTo: layersStack.bottomAnchor, constant: 4),
            buttonRow.leadingAnchor.constraint(equalTo: layersContent.leadingAnchor, constant: 10),
            buttonRow.trailingAnchor.constraint(equalTo: layersContent.trailingAnchor, constant: -10),
            buttonRow.heightAnchor.constraint(equalToConstant: 24),
            buttonRow.bottomAnchor.constraint(lessThanOrEqualTo: layersContent.bottomAnchor, constant: -2),
        ])
    }

    @objc private func openLayerMenu(_ sender: NSButton) {
        makeLayerMenu?(layerID)?.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
    }

    private func rebuildLayerRows() {
        for row in layerRows {
            layersStack.removeArrangedSubview(row)
            row.removeFromSuperview()
        }
        layerRows.removeAll()
        let glyph = font.glyphs.indices.contains(currentGlyphIndex) ? font.glyphs[currentGlyphIndex] : nil
        for master in font.masters {
            var rows = [LayerRowView(name: master.name, masterID: master.id)]
            // Brace and bracket layers of the current glyph, under their master.
            for layer in glyph?.layers ?? [] where layer.associatedMasterId == master.id {
                rows.append(LayerRowView(name: font.displayName(of: layer), masterID: layer.layerId, secondary: true))
            }
            for row in rows {
                row.onSelect = { [weak self] id in self?.onSelectLayer?(id) }
                row.onToggleReference = { [weak self] id in self?.onToggleReference?(id) }
                row.makeLayerMenu = { [weak self] id in self?.makeLayerMenu?(id) }
                row.onEditLayer = { [weak self] id in self?.onEditLayer?(id) }
                row.translatesAutoresizingMaskIntoConstraints = false
                layersStack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: layersStack.widthAnchor).isActive = true
                layerRows.append(row)
            }
        }
        updateLayersHeight()
        updateLayerSelection()
    }

    func updateLayerSelection() {
        let glyph = font.glyphs.indices.contains(currentGlyphIndex) ? font.glyphs[currentGlyphIndex] : nil
        let hasDesign = glyph?.layers.contains { $0.isMasterLayer && $0.hasDrawing } == true
        for row in layerRows {
            row.selected = row.masterID == layerID
            row.referenceColor = referenceColor?(row.masterID) ?? .systemBlue
            row.hiddenLayer = !(referenceIsVisible?(row.masterID) ?? true)
            let layer = glyph?.layers.first { $0.layerId == row.masterID }
            row.pendingDrawing = hasDesign && !row.secondary && layer?.hasDrawing != true
            row.toolTip = row.pendingDrawing ? "Sem desenho neste glifo. Desenhe nesta mestra para interpolar." : layer.map(font.displayName(of:))
        }
    }

    private func updateLayersHeight() {
        let rows = CGFloat(max(layerRows.count, 1))
        let height = rows * 23 + 39
        layersSection?.setContentHeight(height)
    }

    @objc private func addMaster(_ sender: Any?) { onAddMaster?() }
    @objc private func removeMaster(_ sender: Any?) { onRemoveMaster?() }

    // MARK: - Transformations

    private func buildTransforms() {
        palette.translatesAutoresizingMaskIntoConstraints = false
        transforms.addSubview(palette)
        NSLayoutConstraint.activate([
            palette.centerXAnchor.constraint(equalTo: transforms.centerXAnchor),
            palette.topAnchor.constraint(equalTo: transforms.topAnchor, constant: 3),
            palette.bottomAnchor.constraint(equalTo: transforms.bottomAnchor, constant: -8),
        ])
    }

    private func makeField(_ value: String, width: CGFloat = 54) -> NSTextField {
        let field = NSTextField(string: value)
        field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        field.alignment = .right
        field.controlSize = .small
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
        field.heightAnchor.constraint(equalToConstant: 20).isActive = true
        return field
    }

    // MARK: - Glyph info

    private func buildGlyphContent() {
        widthField = makeField("600", width: 70)
        widthField.target = self
        widthField.action = #selector(widthCommitted(_:))
        widthField.setAccessibilityLabel("Largura do glifo")
        let widthLabel = UI.label("Largura", size: 11, color: .secondaryLabelColor)
        let name = NSStackView(views: [glyphName, NSView(), glyphUnicode])
        name.alignment = .firstBaseline
        glyphName.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let metrics = NSStackView(views: [widthLabel, widthField, NSView(), lsbLabel, rsbLabel])
        metrics.spacing = 5
        metrics.alignment = .centerY
        lsbLabel.toolTip = "Margem esquerda"
        rsbLabel.toolTip = "Margem direita"
        let info = NSStackView(views: [name, glyphStats, metrics])
        info.orientation = .vertical
        info.alignment = .leading
        info.spacing = 6
        info.translatesAutoresizingMaskIntoConstraints = false
        glyphContent.addSubview(info)
        NSLayoutConstraint.activate([
            info.topAnchor.constraint(equalTo: glyphContent.topAnchor, constant: 2),
            info.leadingAnchor.constraint(equalTo: glyphContent.leadingAnchor, constant: 16),
            info.trailingAnchor.constraint(equalTo: glyphContent.trailingAnchor, constant: -16),
            info.bottomAnchor.constraint(equalTo: glyphContent.bottomAnchor, constant: -10),
            name.widthAnchor.constraint(equalTo: info.widthAnchor),
            metrics.widthAnchor.constraint(equalTo: info.widthAnchor),
            glyphStats.widthAnchor.constraint(lessThanOrEqualTo: info.widthAnchor),
        ])
    }

    private func updateGlyphSection() {
        guard mode == .edit else { return }
        guard font.glyphs.indices.contains(currentGlyphIndex) else {
            glyphName.stringValue = "—"
            glyphUnicode.stringValue = "—"
            glyphStats.stringValue = ""
            widthField?.stringValue = ""
            lsbLabel.stringValue = ""
            rsbLabel.stringValue = ""
            return
        }
        let glyph = font.glyphs[currentGlyphIndex]
        let layer = glyph.layer(for: layerID)
        glyphName.toolTip = glyph.name
        glyphName.stringValue = glyph.name
        glyphUnicode.stringValue = glyph.displayUnicode
        let paths = layer?.paths.count ?? 0
        let nodes = layer?.paths.reduce(0) { $0 + $1.nodes.count } ?? 0
        let anchors = layer?.anchors.count ?? 0
        glyphStats.stringValue = [paths == 1 ? "1 contorno" : "\(paths) contornos",
                                  nodes == 1 ? "1 nó" : "\(nodes) nós",
                                  anchors == 1 ? "1 âncora" : "\(anchors) âncoras"].joined(separator: " · ")
        if widthField.currentEditor() == nil {
            widthField?.stringValue = layer.map { String(format: "%.0f", $0.width) } ?? ""
        }
        lsbLabel.stringValue = String(format: "E %.0f", GlyphMetrics.lsb(font, glyph, layerID))
        rsbLabel.stringValue = String(format: "D %.0f", GlyphMetrics.rsb(font, glyph, layerID))
    }

    @objc private func widthCommitted(_ sender: Any?) {
        guard let value = Double(widthField.stringValue.replacingOccurrences(of: ",", with: ".")), value.isFinite else { return }
        onWidthChange?(value)
    }
}

// MARK: - Dimension preview

/// A schematic "Ap" with the active master's vertical proportions.
/// Reference lines and values follow the font even before it has any outlines.
final class DimensionsPreviewView: NSView {
    override var isFlipped: Bool { true }
    private let names = ["Ascendente", "Capitular", "Altura-x", "Base", "Descendente"]
    private(set) var heights: [Double] = []

    func update(master: FontMaster?, baseline: Double = 0) {
        let next = master.map { [$0.ascender, $0.capHeight, $0.xHeight, baseline, $0.descender] } ?? []
        let valid = next.allSatisfy { $0.isFinite && abs($0) <= 1e9 } ? next : []
        guard heights != valid else { return }
        heights = valid
        let values = zip(names, heights).map { "\($0) \(label($1))" }.joined(separator: ", ")
        setAccessibilityLabel(values.isEmpty ? "Sem medidas disponíveis" : values)
        toolTip = values.isEmpty ? nil : values
        needsDisplay = true
    }

    private func label(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard heights.count == names.count, let high = heights.max(), let low = heights.min(),
              let c = NSGraphicsContext.current?.cgContext, bounds.width > 0, bounds.height > 0 else { return }
        c.saveGState()
        defer { c.restoreGState() }
        let scale = min(1, bounds.width / 238, bounds.height / 100)
        c.translateBy(x: bounds.midX - 119 * scale, y: bounds.midY - 50 * scale)
        c.scaleBy(x: scale, y: scale)
        let span = max(1, high - low)
        let y = heights.map { 14 + CGFloat((high - $0) / span) * 72 }
        let accent = UI.nodeCorner
        let ink = NSColor.labelColor.withAlphaComponent(0.69)
        for i in names.indices {
            let primary = i == 3
            let ruler = NSBezierPath()
            ruler.lineWidth = primary ? 1.3 : 0.75
            if !primary { ruler.setLineDash([2, 2], count: 2, phase: 0) }
            ruler.move(to: CGPoint(x: 5, y: y[i]))
            ruler.line(to: CGPoint(x: 103, y: y[i]))
            (primary ? accent : NSColor.secondaryLabelColor.withAlphaComponent(0.56)).setStroke()
            ruler.stroke()
            let top = CGFloat(8 + i * 18)
            let color = primary ? accent : NSColor.secondaryLabelColor
            (names[i] as NSString).draw(at: CGPoint(x: 116, y: top), withAttributes: [
                .font: NSFont.systemFont(ofSize: 10.5), .foregroundColor: color])
            let value = label(heights[i]) as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
                .foregroundColor: primary ? accent : NSColor.labelColor]
            let width = value.size(withAttributes: attributes).width
            let shrink = min(1, 49 / max(width, 1))
            c.saveGState()
            c.translateBy(x: 233 - width * shrink, y: top)
            c.scaleBy(x: shrink, y: 1)
            value.draw(at: .zero, withAttributes: attributes)
            c.restoreGState()
        }
        let cap = y[1], xHeight = y[2], base = y[3], descender = y[4]
        guard base > cap + 8, base > xHeight + 8, descender >= base else { return }
        let pen = NSBezierPath()
        pen.lineWidth = 4
        pen.lineJoinStyle = .round
        pen.move(to: .init(x: 12, y: base))
        pen.line(to: .init(x: 32, y: cap + 2))
        pen.line(to: .init(x: 52, y: base))
        let bar = base - (base - cap) * 0.34
        pen.move(to: .init(x: 19, y: bar))
        pen.line(to: .init(x: 45, y: bar))
        pen.move(to: .init(x: 63, y: descender))
        pen.line(to: .init(x: 63, y: xHeight))
        pen.appendOval(in: NSRect(x: 63, y: xHeight + 2, width: 30, height: base - xHeight - 4))
        ink.setStroke()
        pen.stroke()
    }
}

// MARK: - Layer row

final class LayerRowView: NSView {
    let masterID: String
    var selected = false {
        didSet { updateAppearance() }
    }
    var pendingDrawing = false { didSet { if oldValue != pendingDrawing { needsDisplay = true } } }
    var referenceColor: NSColor = .systemBlue
    var hiddenLayer = false {
        didSet { updateAppearance() }
    }
    var onSelect: ((String) -> Void)?
    var onToggleReference: ((String) -> Void)?
    var makeLayerMenu: ((String) -> NSMenu?)?
    var onEditLayer: ((String) -> Void)?
    let secondary: Bool
    private let eyeButton = HoverIconButton(symbol: "eye", tooltip: "Mostrar/ocultar", width: 20)
    private let nameLabel: NSTextField
    private var tracking: NSTrackingArea?
    private var hovered = false

    init(name: String, masterID: String, secondary: Bool = false) {
        self.secondary = secondary
        self.masterID = masterID
        nameLabel = UI.label(name, size: 11, weight: .medium)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 22).isActive = true
        eyeButton.target = self
        eyeButton.action = #selector(toggleEye(_:))
        addSubview(eyeButton)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(nameLabel)
        NSLayoutConstraint.activate([
            eyeButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: secondary ? 16 : 2),
            eyeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            nameLabel.leadingAnchor.constraint(equalTo: eyeButton.trailingAnchor, constant: 3),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -20),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func updateAppearance() {
        eyeButton.image = UI.symbol(hiddenLayer ? "eye.slash" : "eye", size: 11)
        eyeButton.contentTintColor = hiddenLayer ? .tertiaryLabelColor : (selected ? .secondaryLabelColor : referenceColor)
        let label = (hiddenLayer ? "Mostrar " : "Ocultar ") + nameLabel.stringValue + " como referência"
        eyeButton.toolTip = label
        eyeButton.setAccessibilityLabel(label)
        nameLabel.textColor = selected || !secondary ? .labelColor : .secondaryLabelColor
        nameLabel.font = .systemFont(ofSize: 11, weight: selected || !secondary ? .semibold : .regular)
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        if selected {
            NSColor.controlAccentColor.withAlphaComponent(0.13).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 4, yRadius: 4).fill()
        } else if hovered {
            NSColor.labelColor.withAlphaComponent(0.05).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 4, yRadius: 4).fill()
        }
        if pendingDrawing {
            let circle = NSBezierPath(ovalIn: NSRect(x: bounds.maxX - 15, y: bounds.midY - 4, width: 8, height: 8))
            circle.setLineDash([2, 1.5], count: 2, phase: 0)
            NSColor.secondaryLabelColor.setStroke()
            circle.stroke()
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        return view === nameLabel ? self : view
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onEditLayer?(masterID) }
        else { onSelect?(masterID) }
    }

    override func menu(for event: NSEvent) -> NSMenu? { makeLayerMenu?(masterID) }

    @objc private func toggleEye(_ sender: Any?) {
        onToggleReference?(masterID)
    }
}
