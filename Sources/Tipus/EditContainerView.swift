import AppKit
import TipusCore

final class EditContainerView: NSView {
    let editor: EditorView
    var onSelectMaster: ((String) -> Void)?
    /// The user changed the preview text (not set by code).
    var onPreviewTextEdited: ((String) -> Void)?
    var onToggleFill: ((Bool) -> Void)?

    private var session: FontSession
    let preview = EditPreviewView()
    let divider = PreviewDivider()
    let bottomBar = EditorBottomBarView()
    /// Floating box under the glyph: name, Unicode, sidebearings, width, groups.
    let metricsView = GlyphMetricsView()
    private let metricsBox = UI.roundedBackground(UI.bottomBarBackground, radius: 8)
    private let metricsTitle = UI.label("", size: 11, weight: .semibold)
    /// Shown when the current glyph's layers cannot interpolate.
    private let compatibilityBox = UI.roundedBackground(Tokens.rose.withAlphaComponent(0.14), radius: 8)
    private let compatibilityLabel = UI.label("", size: 11, weight: .medium)
    enum PreviewMode: Equatable { case current, allInstances, instance(Int) }
    private(set) var previewMode = PreviewMode.current
    private var excludedInstances = Set<Int>()
    private var splitConstraints = [NSLayoutConstraint]()
    private var previewSize: NSLayoutConstraint!
    private var dividerSize: NSLayoutConstraint!
    private var bottomHeight: CGFloat = 186
    private var rightWidth: CGFloat = 220
    var previewVisible: Bool { !preview.isHidden }
    var hudLimit: CGFloat { metricsBox.isHidden ? editor.bounds.width : metricsBox.frame.minX - 8 }

    init(session: FontSession) {
        self.session = session
        self.editor = EditorView(session: session)
        super.init(frame: .zero)
        build()
        editor.onZoomChanged = { [weak self] percent in
            self?.updateZoom(percent)
        }
        editor.onSpacePreviewChanged = { [weak self] active in
            guard let self else { return }
            self.metricsBox.isHidden = active || self.editor.tool == .annotation || self.editor.tool == .pixel
            self.compatibilityBox.isHidden = active || !self.editor.showCompatibility || self.compatibilityLabel.stringValue.isEmpty
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        UI.contentBackground.setFill()
        bounds.fill()
    }

    private func build() {
        editor.translatesAutoresizingMaskIntoConstraints = false
        addSubview(editor)

        preview.translatesAutoresizingMaskIntoConstraints = false
        addSubview(preview)
        preview.toolTip = "Duplo clique para editar um glifo. Clique direito para ajustar tamanho, centralização e fundo."
        preview.onKern = { [weak self] left, right, delta, exception, direction in
            guard let self else { return }
            let master = self.session.currentMasterID
            self.session.mutate {
                $0.adjustKerning(master: master, left: left, right: right, by: delta, exception: exception, direction: direction)
            }
        }
        preview.onRemoveKern = { [weak self] left, right, direction in
            guard let self else { return }
            let master = self.session.currentMasterID
            self.session.mutate { $0.removeKerning(master: master, left: left, right: right, direction: direction) }
        }

        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.toolTip = "Arraste para redimensionar a prévia. Clique duas vezes para restaurar."
        divider.onResize = { [weak self] size in self?.resizePreview(to: size) }
        divider.onReset = { [weak self] in
            guard let self else { return }
            self.resizePreview(to: self.editor.verticalText ? 220 : 186)
        }
        addSubview(divider)
        preview.onActivate = { [weak self] index in
            guard let self else { return }
            self.editor.activate(position: index)
            self.window?.makeFirstResponder(self.editor)
        }
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bottomBar)

        metricsBox.translatesAutoresizingMaskIntoConstraints = false
        metricsTitle.alignment = .center
        metricsTitle.translatesAutoresizingMaskIntoConstraints = false
        metricsView.translatesAutoresizingMaskIntoConstraints = false
        metricsBox.addSubview(metricsTitle)
        metricsBox.addSubview(metricsView)
        addSubview(metricsBox)

        NSLayoutConstraint.activate([
            editor.topAnchor.constraint(equalTo: topAnchor),
            editor.leadingAnchor.constraint(equalTo: leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: trailingAnchor),
            preview.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),

            bottomBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: bottomAnchor),
            bottomBar.heightAnchor.constraint(equalToConstant: 32),

            metricsBox.centerXAnchor.constraint(equalTo: editor.centerXAnchor),
            metricsBox.bottomAnchor.constraint(equalTo: editor.bottomAnchor, constant: -12),
            metricsBox.widthAnchor.constraint(equalToConstant: 190),
            metricsTitle.topAnchor.constraint(equalTo: metricsBox.topAnchor, constant: 6),
            metricsTitle.leadingAnchor.constraint(equalTo: metricsBox.leadingAnchor, constant: 8),
            metricsTitle.trailingAnchor.constraint(equalTo: metricsBox.trailingAnchor, constant: -8),
            metricsView.topAnchor.constraint(equalTo: metricsTitle.bottomAnchor, constant: 4),
            metricsView.leadingAnchor.constraint(equalTo: metricsBox.leadingAnchor, constant: 8),
            metricsView.trailingAnchor.constraint(equalTo: metricsBox.trailingAnchor, constant: -8),
            metricsView.bottomAnchor.constraint(equalTo: metricsBox.bottomAnchor, constant: -8),
        ])

        compatibilityBox.translatesAutoresizingMaskIntoConstraints = false
        compatibilityLabel.translatesAutoresizingMaskIntoConstraints = false
        compatibilityLabel.textColor = Tokens.rose
        compatibilityLabel.lineBreakMode = .byTruncatingTail
        compatibilityBox.addSubview(compatibilityLabel)
        compatibilityBox.isHidden = true
        addSubview(compatibilityBox)
        NSLayoutConstraint.activate([
            compatibilityBox.topAnchor.constraint(equalTo: editor.topAnchor, constant: 12),
            compatibilityBox.centerXAnchor.constraint(equalTo: editor.centerXAnchor),
            compatibilityBox.widthAnchor.constraint(lessThanOrEqualTo: editor.widthAnchor, constant: -40),
            compatibilityLabel.topAnchor.constraint(equalTo: compatibilityBox.topAnchor, constant: 6),
            compatibilityLabel.bottomAnchor.constraint(equalTo: compatibilityBox.bottomAnchor, constant: -6),
            compatibilityLabel.leadingAnchor.constraint(equalTo: compatibilityBox.leadingAnchor, constant: 10),
            compatibilityLabel.trailingAnchor.constraint(equalTo: compatibilityBox.trailingAnchor, constant: -10),
        ])

        buildBottomBar()
        configureSplit(vertical: false)
        setPreviewVisible(false)
    }

    private func configureSplit(vertical: Bool) {
        NSLayoutConstraint.deactivate(splitConstraints)
        divider.vertical = vertical
        if vertical {
            previewSize = preview.widthAnchor.constraint(equalToConstant: previewVisible ? rightWidth : 0)
            dividerSize = divider.widthAnchor.constraint(equalToConstant: previewVisible ? 9 : 0)
            splitConstraints = [
                editor.trailingAnchor.constraint(equalTo: divider.leadingAnchor),
                editor.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),
                divider.trailingAnchor.constraint(equalTo: preview.leadingAnchor),
                divider.topAnchor.constraint(equalTo: topAnchor),
                divider.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),
                preview.topAnchor.constraint(equalTo: topAnchor),
                preview.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.6),
            ]
        } else {
            previewSize = preview.heightAnchor.constraint(equalToConstant: previewVisible ? bottomHeight : 0)
            dividerSize = divider.heightAnchor.constraint(equalToConstant: previewVisible ? 9 : 0)
            splitConstraints = [
                editor.trailingAnchor.constraint(equalTo: trailingAnchor),
                editor.bottomAnchor.constraint(equalTo: divider.topAnchor),
                divider.bottomAnchor.constraint(equalTo: preview.topAnchor),
                divider.leadingAnchor.constraint(equalTo: leadingAnchor),
                divider.trailingAnchor.constraint(equalTo: trailingAnchor),
                preview.leadingAnchor.constraint(equalTo: leadingAnchor),
                preview.heightAnchor.constraint(lessThanOrEqualTo: heightAnchor, multiplier: 0.6),
            ]
        }
        previewSize.priority = .defaultHigh
        splitConstraints += [previewSize, dividerSize]
        NSLayoutConstraint.activate(splitConstraints)
    }

    override func layout() {
        super.layout()
        divider.extent = divider.vertical ? preview.frame.width : preview.frame.height
    }

    /// Keep the same font coordinate at the centre while changing the split.
    private func positionSplit(_ change: () -> Void) {
        let old = editor.bounds.size
        change()
        guard window != nil, !isHidden, old.width > 0, old.height > 0 else { return }
        layoutSubtreeIfNeeded()
        editor.origin.x += (editor.bounds.width - old.width) / 2
        editor.origin.y += (editor.bounds.height - old.height) / 2
        editor.needsDisplay = true
    }

    func resizePreview(to proposed: CGFloat) {
        guard previewVisible else { return }
        let limit = 0.6 * (divider.vertical ? bounds.width : bounds.height)
        let size = min(max(proposed, divider.vertical ? 100 : 76), limit)
        if divider.vertical { rightWidth = size } else { bottomHeight = size }
        positionSplit { previewSize.constant = size }
    }

    func setPreviewVisible(_ visible: Bool) {
        if !visible, let responder = window?.firstResponder,
           responder === preview || responder === bottomBar.text.currentEditor() {
            window?.makeFirstResponder(editor)
        }
        positionSplit {
            preview.isHidden = !visible
            divider.isHidden = !visible
            previewSize.constant = visible ? (divider.vertical ? rightWidth : bottomHeight) : 0
            dividerSize.constant = visible ? 9 : 0
            bottomBar.showPreview(visible)
        }
        preview.needsDisplay = true
    }

    @objc private func togglePreview() { setPreviewVisible(!previewVisible) }

    /// The first interpolation problem of the glyph (and how many more), or hidden.
    private func updateCompatibility(font: FontDocument, glyph: Glyph?) {
        let issues = glyph.map { font.masters.count > 1 || $0.layers.count > 1 ? font.compatibilityIssues(of: $0.drawnLayersForComparison) : [] } ?? []
        compatibilityBox.isHidden = metricsBox.isHidden || !editor.showCompatibility || issues.isEmpty
        guard let first = issues.first else {
            compatibilityLabel.stringValue = ""
            compatibilityBox.toolTip = nil
            return
        }
        let more = issues.count > 1 ? "  (+\(issues.count - 1))" : ""
        let problem = first.problem.replacingOccurrences(of: "paths", with: "contornos").replacingOccurrences(of: "path ", with: "contorno ")
        compatibilityLabel.stringValue = "⚠︎ \(first.layer) • \(problem)\(more)"
        compatibilityBox.toolTip = issues.map(\.description).joined(separator: "\n")
    }

    private func buildBottomBar() {
        let bar = bottomBar
        func bind(_ control: NSControl, _ action: Selector) {
            control.target = self
            control.action = action
        }
        bind(bar.eye, #selector(togglePreview))
        bar.source.useMenu { [weak self] in self?.makeInstanceMenu() }
        bind(bar.invert, #selector(invertToggled))
        bind(bar.flip, #selector(flipToggled))
        bind(bar.fill, #selector(fillToggled))
        editor.onFillChanged = { [weak self] filled in self?.bottomBar.fill.active = filled }
        bind(bar.slider, #selector(previewBlurChanged(_:)))
        bind(bar.text, #selector(previewTextEdited))
        bind(bar.kerning, #selector(cycleKerningMode))
        bar.features.useMenu { [weak self] in self?.makeFeaturesMenu() }
        bind(bar.automatic, #selector(setAutomatic))
        bind(bar.ltr, #selector(setLTR))
        bind(bar.rtl, #selector(setRTL))
        bind(bar.vertical, #selector(setVertical))
        bind(bar.minus, #selector(zoomOut(_:)))
        bind(bar.plus, #selector(zoomIn(_:)))
        bind(bar.zoom, #selector(zoomFit(_:)))
        updateDirectionButtons()
        updateKerningPill()
    }

    // MARK: - Update

    func update(font: FontDocument, session: FontSession) {
        self.session = session
        metricsBox.isHidden = editor.isPreviewingDrawing || editor.tool == .annotation || editor.tool == .pixel
        bottomBar.fill.active = editor.showFill
        updateFeaturesPill()
        updateKerningPill()
        updatePreviewMode(font: font)
        preview.font = font
        preview.paletteIndex = session.shownPalette
        preview.positioningFeatures = editor.positioningFeatures
        preview.showKerning = editor.kerningMode != .off
        preview.masterID = session.currentMasterID
        preview.activePosition = editor.activePosition
        preview.glyphIndex = session.currentGlyphIndex
        preview.needsDisplay = true
        let glyph = session.currentGlyph
        metricsTitle.stringValue = glyph.map { g in
            g.name + (g.unicode.map { String(format: "  %04X", $0) } ?? "")
        } ?? ""
        metricsView.configure(font: font, glyph: glyph, layer: session.currentLayer)
        metricsView.configureKerning(font: font, masterID: session.currentMasterID, pair: editor.kerningPair)
        updateCompatibility(font: font, glyph: glyph)
        updateZoom(editor.zoomPercent)
    }

    private func styles(in font: FontDocument) -> [Int] {
        font.instances.indices.filter { font.instances[$0].active && font.instances[$0].extra["type"]?.text != "variable" }
    }

    func resetPreviewSource() {
        previewMode = .current
        excludedInstances.removeAll()
    }

    private func updatePreviewMode(font: FontDocument) {
        let choices = styles(in: font)
        excludedInstances.formIntersection(choices)
        if choices.isEmpty { resetPreviewSource() }
        if excludedInstances.count == choices.count { excludedInstances.removeAll() }
        if case .instance(let index) = previewMode, !choices.contains(index) { previewMode = .current }
        preview.comparesInstances = previewMode == .allInstances
        let title: String
        switch previewMode {
        case .current:
            preview.instances = []
            title = font.masters.first { $0.id == session.currentMasterID }?.name ?? "Mestra atual"
        case .instance(let index):
            let instance = font.instances[index]
            preview.instances = [instance]
            title = instance.name
        case .allInstances:
            preview.instances = choices.filter { !excludedInstances.contains($0) }.map { font.instances[$0] }
            title = excludedInstances.isEmpty ? "Todas (\(choices.count))" : "\(preview.instances.count) de \(choices.count)"
        }
        bottomBar.source.caption = title
        bottomBar.source.toolTip = previewMode == .current ? "Mestra atual · \(title)" : "Prévia · \(title)"
        if choices.isEmpty { bottomBar.source.toolTip = "Mestra atual · \(title). Esta fonte não tem instâncias estáticas ativas." }
        bottomBar.source.setAccessibilityValue(title)
    }

    private func updateZoom(_ percent: CGFloat) {
        bottomBar.zoom.caption = "\(Int((percent * 2.4).rounded())) pt"
    }

    func makeInstanceMenu() -> NSMenu {
        let menu = NSMenu(title: "Prévia")
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector, checked: Bool = false, to parent: NSMenu? = nil) -> NSMenuItem {
            let item = (parent ?? menu).addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = checked ? .on : .off
            return item
        }
        let current = session.font.masters.first { $0.id == session.currentMasterID }?.name ?? "–"
        _ = add("Mestra atual · " + current, #selector(selectCurrent), checked: previewMode == .current)
        let choices = styles(in: session.font)
        if !choices.isEmpty {
            menu.addItem(.separator())
            _ = add("Mostrar todas as instâncias", #selector(selectAllInstances), checked: previewMode == .allInstances)
            let visibility = NSMenu()
            visibility.autoenablesItems = false
            let options = menu.addItem(withTitle: "Visíveis na comparação", action: nil, keyEquivalent: "")
            options.submenu = visibility
            menu.addItem(.separator())
            for index in choices {
                let title = session.font.instances[index].name
                let show = !excludedInstances.contains(index)
                let entry = add(title, #selector(toggleInstance(_:)), to: visibility)
                entry.tag = index
                entry.image = UI.symbol(show ? "eye" : "eye.slash")
                entry.isEnabled = !show || choices.count - excludedInstances.count > 1
                add(title, #selector(selectInstanceItem(_:)), checked: previewMode == .instance(index)).tag = index
            }
        }
        if session.font.masters.count > 1 {
            menu.addItem(.separator())
            let list = NSMenu()
            menu.addItem(withTitle: "Editar mestra", action: nil, keyEquivalent: "").submenu = list
            for master in session.font.masters {
                add(master.name, #selector(selectMasterItem(_:)), checked: session.currentMasterID == master.id,
                    to: list).representedObject = master.id
            }
        }
        return menu
    }

    private func updateDirectionButtons() {
        bottomBar.automatic.active = editor.automaticDirection
        bottomBar.ltr.active = !editor.automaticDirection && editor.writingDirection == .leftToRight
        bottomBar.rtl.active = editor.writingDirection == .rightToLeft
        bottomBar.vertical.active = editor.verticalText
    }

    func makeFeaturesMenu() -> NSMenu {
        let menu = NSMenu(title: "Recursos OpenType")
        menu.autoenablesItems = false
        let features = editor.positioningFeatures
        func add(_ title: String, _ feature: EditLineFeatures, enabled: Bool, active: Bool) {
            let item = menu.addItem(withTitle: title, action: #selector(togglePositioning(_:)), keyEquivalent: "")
            item.target = self
            item.tag = feature.rawValue
            item.isEnabled = enabled
            item.state = enabled && active ? .on : .off
        }
        let horizontal = !editor.verticalText
        add(horizontal ? "Kerning (kern)" : "Kerning vertical (vkrn)", [], enabled: true, active: editor.kerningMode != .off)
        menu.addItem(.separator())
        add("Encaixar marcas na base (mark)", .mark, enabled: horizontal, active: features.contains(.mark))
        add("Empilhar marcas (mkmk)", .mkmk, enabled: horizontal && features.contains(.mark), active: features.contains(.mkmk))
        add("Junções cursivas (curs)", .curs, enabled: horizontal && (editor.automaticDirection || editor.writingDirection == .rightToLeft),
            active: features.contains(.curs))
        return menu
    }

    @objc private func togglePositioning(_ sender: NSMenuItem) {
        guard sender.isEnabled else { return }
        if sender.tag == 0 {
            editor.kerningMode = editor.kerningMode == .off ? .on : .off
            updateKerningPill()
        } else {
            editor.positioningFeatures.formSymmetricDifference(EditLineFeatures(rawValue: sender.tag))
        }
        update(font: session.font, session: session)
        if editor.tool == .text { editor.scrollCaretVisible() }
    }

    private func updateFeaturesPill() {
        let features = editor.positioningFeatures
        let cursive = (editor.automaticDirection || editor.writingDirection == .rightToLeft) && features.contains(.curs)
        bottomBar.features.active = editor.kerningMode != .off || (!editor.verticalText && (features.contains(.mark) || cursive))
    }

    private func selectPreview(_ mode: PreviewMode) {
        previewMode = mode
        if window?.firstResponder === preview { window?.makeFirstResponder(editor) }
        update(font: session.font, session: session)
    }

    @objc private func selectCurrent() { selectPreview(.current) }
    @objc private func selectAllInstances() { selectPreview(.allInstances) }

    @objc private func toggleInstance(_ sender: NSMenuItem) {
        guard sender.isEnabled else { return }
        excludedInstances.formSymmetricDifference([sender.tag])
        selectPreview(.allInstances)
    }

    @objc private func selectMasterItem(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String {
            previewMode = .current
            onSelectMaster?(id)
        }
    }

    @objc private func selectInstanceItem(_ sender: NSMenuItem) { selectPreview(.instance(sender.tag)) }

    func setPreviewText(_ text: String) {
        bottomBar.text.stringValue = text
        previewTextChanged()
    }

    /// Puts the kerning cursor after the `cursor`-th glyph of the preview text.
    func focusKerning(cursor: Int) {
        selectPreview(.current)
        setPreviewVisible(true)
        preview.cursor = cursor
        window?.makeFirstResponder(preview)
        preview.needsDisplay = true
    }

    @objc private func previewTextEdited() {
        previewTextChanged()
        onPreviewTextEdited?(bottomBar.text.stringValue)
    }

    @objc private func previewTextChanged() {
        preview.text = bottomBar.text.stringValue
        preview.activePosition = editor.activePosition
        preview.needsDisplay = true
    }

    /// Kerning off → on → locked (spacing shortcuts off) → off.
    @objc private func cycleKerningMode() {
        switch editor.kerningMode {
        case .off: editor.kerningMode = .on
        case .on: editor.kerningMode = .locked
        case .locked: editor.kerningMode = .off
        }
        update(font: session.font, session: session)
    }

    private var lastKerningMode: EditorView.KerningMode?

    private func updateKerningPill() {
        let mode = editor.kerningMode
        guard lastKerningMode != mode else { return }
        lastKerningMode = mode
        bottomBar.kerning.active = mode != .off
        bottomBar.kerning.image = mode == .locked ? UI.symbol("lock.fill", size: 10, weight: .semibold) : nil
        bottomBar.kerning.imagePosition = mode == .locked ? .imageLeading : .noImage
        bottomBar.kerning.toolTip = switch mode {
        case .off: "Sem kerning (clique: kerning)"
        case .on: "Kerning (clique: kerning travado)"
        case .locked: "Kerning travado: atalhos de espaçamento desligados (clique: sem kerning)"
        }
        bottomBar.kerning.setAccessibilityLabel(bottomBar.kerning.toolTip)
    }

    @objc private func setAutomatic() { setWritingDirection(.leftToRight, automatic: true) }

    @objc private func setLTR() { setWritingDirection(.leftToRight) }

    @objc private func setRTL() { setWritingDirection(.rightToLeft) }

    @objc private func setVertical() { setWritingDirection(.topToBottom) }

    func setWritingDirection(_ direction: EditLineDirection, automatic: Bool = false) {
        guard direction != editor.writingDirection || automatic != editor.automaticDirection,
              window?.makeFirstResponder(editor) != false else { return }
        editor.automaticDirection = automatic
        preview.automaticDirection = automatic
        editor.writingDirection = direction
        preview.direction = direction
        updateFeaturesPill()
        updateDirectionButtons()
        if divider.vertical != editor.verticalText {
            positionSplit { configureSplit(vertical: editor.verticalText) }
        }
        preview.needsDisplay = true
        metricsView.configureKerning(font: session.font, masterID: session.currentMasterID, pair: editor.kerningPair)
        if editor.tool == .text { editor.scrollCaretVisible() }
    }

    @objc private func invertToggled() {
        preview.inverted.toggle()
        bottomBar.invert.active = preview.inverted
    }

    @objc private func flipToggled() {
        preview.flippedPreview.toggle()
        bottomBar.flip.active = preview.flippedPreview
    }

    @objc private func fillToggled() {
        editor.showFill.toggle()
        onToggleFill?(editor.showFill)
    }

    @objc private func previewBlurChanged(_ sender: NSSlider) {
        preview.blurRadius = CGFloat(sender.doubleValue)
    }

    @objc private func zoomIn(_ sender: Any?) { editor.zoom(by: 1.25) }
    @objc private func zoomOut(_ sender: Any?) { editor.zoom(by: 0.8) }
    @objc private func zoomFit(_ sender: Any?) { editor.fitToView() }
}
