import AppKit
import UniformTypeIdentifiers
import TipusCore

extension MainWindowController {

    // MARK: - Interface

    func buildInterface() {
        guard let window else { return }
        let root = RootBackgroundView()
        root.translatesAutoresizingMaskIntoConstraints = false
        window.contentView = root
        rootView = root

        topBar = buildTopBar()
        root.addSubview(topBar)

        sidebar = SidebarView()
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(sidebar)

        sidebarSeparator = HairlineView()
        sidebarSeparator.vertical = true
        sidebarSeparator.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(sidebarSeparator)

        centerHost = NSView()
        centerHost.translatesAutoresizingMaskIntoConstraints = false
        centerHost.wantsLayer = true
        root.addSubview(centerHost)

        inspectorSeparator = HairlineView()
        inspectorSeparator.vertical = true
        inspectorSeparator.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(inspectorSeparator)

        inspector = InspectorView()
        inspector.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(inspector)

        overview = FontOverviewView()
        overview.translatesAutoresizingMaskIntoConstraints = false
        centerHost.addSubview(overview)

        editContainer = EditContainerView(session: session)
        editContainer.translatesAutoresizingMaskIntoConstraints = false
        editContainer.isHidden = true
        centerHost.addSubview(editContainer)
        editor = editContainer.editor

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: root.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: UI.toolbarHeight),

            sidebar.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            sidebarSeparator.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            sidebarSeparator.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            sidebarSeparator.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            centerHost.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            centerHost.leadingAnchor.constraint(equalTo: sidebarSeparator.trailingAnchor),
            centerHost.trailingAnchor.constraint(equalTo: inspectorSeparator.leadingAnchor),
            centerHost.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            inspectorSeparator.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            inspectorSeparator.trailingAnchor.constraint(equalTo: inspector.leadingAnchor),
            inspectorSeparator.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            inspector.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            inspector.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            inspector.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            overview.topAnchor.constraint(equalTo: centerHost.topAnchor),
            overview.leadingAnchor.constraint(equalTo: centerHost.leadingAnchor),
            overview.trailingAnchor.constraint(equalTo: centerHost.trailingAnchor),
            overview.bottomAnchor.constraint(equalTo: centerHost.bottomAnchor),

            editContainer.topAnchor.constraint(equalTo: centerHost.topAnchor),
            editContainer.leadingAnchor.constraint(equalTo: centerHost.leadingAnchor),
            editContainer.trailingAnchor.constraint(equalTo: centerHost.trailingAnchor),
            editContainer.bottomAnchor.constraint(equalTo: centerHost.bottomAnchor),
        ])

        sidebarWidth = sidebar.widthAnchor.constraint(equalToConstant: UI.sidebarWidth)
        inspectorWidth = inspector.widthAnchor.constraint(equalToConstant: UI.inspectorWidth)
        sidebarSeparatorWidth = sidebarSeparator.widthAnchor.constraint(equalToConstant: 1)
        inspectorSeparatorWidth = inspectorSeparator.widthAnchor.constraint(equalToConstant: 1)
        NSLayoutConstraint.activate([sidebarWidth, inspectorWidth,
                                     sidebarSeparatorWidth, inspectorSeparatorWidth])

        wireCallbacks()
    }

    func buildTopBar() -> NSView {
        let bar = WindowDragBar()
        bar.translatesAutoresizingMaskIntoConstraints = false
        let hairline = UI.hairlineView()
        bar.addSubview(hairline)

        sidebarToggle = HoverIconButton(symbol: "sidebar.left",
                                        tooltip: "Mostrar ou ocultar a barra lateral",
                                        target: self, action: #selector(toggleSidebarAction(_:)))
        sidebarToggle.active = true
        infoButton = HoverIconButton(symbol: "info.circle", tooltip: "Dados da fonte (⌘I)",
                                     target: self, action: #selector(showFontInfoSheet(_:)))
        viewModeControl = NSSegmentedControl(images: [gridIcon(), listIcon()],
                                             trackingMode: .selectOne,
                                             target: self,
                                             action: #selector(viewModeChanged(_:)))
        viewModeControl.translatesAutoresizingMaskIntoConstraints = false
        viewModeControl.segmentStyle = .rounded
        viewModeControl.controlSize = .small
        viewModeControl.selectedSegment = 0
        viewModeControl.setWidth(24, forSegment: 0)
        viewModeControl.setWidth(24, forSegment: 1)
        viewModeControl.widthAnchor.constraint(equalToConstant: 52).isActive = true
        viewModeControl.heightAnchor.constraint(equalToConstant: 22).isActive = true
        viewModeControl.toolTip = "Visualização em grade ou lista"

        tabStack = NSStackView()
        tabStack.orientation = .horizontal
        tabStack.alignment = .centerY
        tabStack.spacing = 1
        tabStack.distribution = .fillEqually
        tabStack.translatesAutoresizingMaskIntoConstraints = false
        fontTab = ToolbarTabButton(title: "Fonte", target: self, action: #selector(fontTabTapped(_:)))
        tabStack.addArrangedSubview(fontTab)
        bar.addSubview(tabStack)

        documentTitle = NSTextField(labelWithString: documentName)
        documentTitle.font = .systemFont(ofSize: 12, weight: .semibold)
        documentFamily = NSTextField(labelWithString: session.font.familyName)
        documentFamily.font = .systemFont(ofSize: 10.5)
        documentFamily.textColor = .secondaryLabelColor
        for field in [documentTitle!, documentFamily!] {
            field.lineBreakMode = .byTruncatingTail
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let caption = NSStackView(views: [documentTitle, documentFamily])
        caption.orientation = .vertical
        caption.alignment = .leading
        caption.spacing = 0
        caption.widthAnchor.constraint(lessThanOrEqualToConstant: 240).isActive = true

        toolsStack = NSStackView()
        toolsStack.orientation = .horizontal
        toolsStack.alignment = .centerY
        toolsStack.spacing = 0
        toolsStack.translatesAutoresizingMaskIntoConstraints = false

        buildDrawingTools()
        let fit = HoverIconButton(symbol: "arrow.up.left.and.down.right.magnifyingglass",
                                  tooltip: "Ajustar à janela",
                                  target: self, action: #selector(zoomFitAction(_:)))
        metricsButton = HoverIconButton(symbol: "lines.measurement.horizontal", tooltip: "Mostrar métricas",
                                        target: self, action: #selector(toggleMetrics(_:)))
        metricsButton.active = true
        let undo = HoverIconButton(symbol: "arrow.uturn.backward", tooltip: "Desfazer",
                                   target: self, action: #selector(undoEdit(_:)))
        let redo = HoverIconButton(symbol: "arrow.uturn.forward", tooltip: "Refazer",
                                   target: self, action: #selector(redoEdit(_:)))

        inspectorToggle = HoverIconButton(symbol: "sidebar.right",
                                          tooltip: "Mostrar ou ocultar o inspetor",
                                          target: self, action: #selector(toggleInspectorAction(_:)))
        inspectorToggle.active = true

        let leading = NSStackView(views: [sidebarToggle, infoButton, viewModeControl, caption])
        leading.spacing = 5
        let trailing = NSStackView(views: [metricsButton, fit, undo, redo, inspectorToggle])
        trailing.spacing = 3
        for strip in [leading, toolsStack!, trailing] {
            strip.translatesAutoresizingMaskIntoConstraints = false
            bar.addSubview(strip)
            strip.centerYAnchor.constraint(equalTo: bar.topAnchor, constant: 19).isActive = true
        }
        let divider = UI.hairlineView()
        bar.addSubview(divider)
        NSLayoutConstraint.activate([
            leading.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 78),
            leading.trailingAnchor.constraint(lessThanOrEqualTo: toolsStack.leadingAnchor, constant: -8),
            toolsStack.centerXAnchor.constraint(equalTo: bar.centerXAnchor),
            trailing.leadingAnchor.constraint(greaterThanOrEqualTo: toolsStack.trailingAnchor, constant: 8),
            trailing.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -10),
            divider.topAnchor.constraint(equalTo: bar.topAnchor, constant: 38),
            divider.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            tabStack.topAnchor.constraint(equalTo: divider.bottomAnchor),
            tabStack.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            tabStack.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            tabStack.bottomAnchor.constraint(equalTo: hairline.topAnchor),
            hairline.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            hairline.bottomAnchor.constraint(equalTo: bar.bottomAnchor)
        ])
        return bar
    }

    func gridIcon() -> NSImage {
        let image = UI.symbol("square.grid.2x2", size: 12, weight: .medium) ?? NSImage()
        image.isTemplate = true
        return image
    }

    func listIcon() -> NSImage {
        let image = UI.symbol("list.bullet", size: 12, weight: .medium) ?? NSImage()
        image.isTemplate = true
        return image
    }

    func wireCallbacks() {
        overview.onSelectGlyph = { [weak self] index in
            guard let self else { return }
            self.session.selectGlyph(index: index)
        }
        overview.onOpenGlyph = { [weak self] index in
            self?.openGlyphInEditor(index)
        }
        overview.onOpenSelected = { [weak self] in self?.openSelectedGlyphs() }
        overview.onRename = { [weak self] index, name in self?.renameGridGlyph(index, name: name) }
        overview.onGlyphInfo = { [weak self] in self?.glyphInfoAction(nil) }
        overview.onCutGlyphs = { [weak self] in self?.cutGridGlyphs(to: $0) }
        overview.onCopyGlyphs = { [weak self] in self?.copyGridGlyphs(to: $0) }
        overview.onPasteGlyphs = { [weak self] in self?.pasteGridGlyphs(from: $0) }
        overview.onToggleExport = { [weak self] index in
            guard let self, self.session.font.glyphs.indices.contains(index) else { return }
            self.session.mutate { $0.glyphs[index].export.toggle() }
        }

        sidebar.onFilterChange = { [weak self] filter in
            guard let self else { return }
            self.filter = filter
            if self.mode == .font {
                self.refreshOverview()
            }
            self.updateChrome()
        }
        sidebar.onSelectGlyph = { [weak self] index in
            guard let self else { return }
            if self.mode == .edit {
                // The picked glyph replaces the one being edited in the tab's text.
                guard index != self.session.currentGlyphIndex else { return }
                self.editor.replaceActiveGlyph(with: index)
                self.editor.glyphDidChange()
            } else {
                self.session.selectGlyph(index: index)
            }
        }
        sidebar.onOpenGlyph = { [weak self] index in
            self?.openGlyphInEditor(index)
        }
        sidebar.onSelectMaster = { [weak self] id in
            self?.session.selectMaster(id: id)
        }
        sidebar.onAddGlyph = { [weak self] in self?.addGlyphs(nil) }
        sidebar.onDeleteGlyph = { [weak self] in self?.deleteGlyph(nil) }
        sidebar.onToggleExport = { [weak self] index in
            guard let self, self.session.font.glyphs.indices.contains(index) else { return }
            self.session.mutate { $0.glyphs[index].export.toggle() }
        }
        sidebar.onUnicodeTagClick = { [weak self] text in
            guard let self else { return }
            self.filter.query = text
            self.sidebar.configure(mode: self.mode == .edit ? .edit : .font,
                                   font: self.session.font,
                                   masterID: self.session.currentMasterID,
                                   currentGlyphIndex: self.session.currentGlyphIndex,
                                   filter: self.filter)
            self.refreshOverview()
        }

        inspector.onSelectMaster = { [weak self] id in
            self?.session.selectMaster(id: id)
        }
        sidebar.metricsView.onCommit = { [weak self] field, text in self?.applyMetricEdit(field, text) }
        editContainer.metricsView.onCommit = { [weak self] field, text in self?.applyMetricEdit(field, text) }
        editContainer.metricsView.onToggleLock = { [weak self] leftSide, locked in
            guard let self, let pair = self.editor.kerningPair else { return }
            let master = self.session.currentMasterID
            self.session.mutate {
                $0.setKerningLock(master: master, left: pair.left, right: pair.right, leftSide: leftSide,
                                 locked: locked, direction: pair.direction)
            }
        }
        inspector.onSelectLayer = { [weak self] id in self?.selectPaletteLayer(id) }
        inspector.referenceIsVisible = { [weak self] id in
            guard let self else { return false }
            return self.session.layerReferences.visible(id, in: self.session.font)
        }
        inspector.referenceColor = { [weak self] id in self?.session.layerReferences.color(for: id) ?? .systemBlue }
        inspector.onToggleReference = { [weak self] id in self?.toggleReference(id) }
        inspector.makeLayerMenu = { [weak self] id in self?.layerMenu(for: id) }
        inspector.onEditLayer = { [weak self] id in self?.editLayerName(id) }
        editor.onReferenceChange = { [weak self] in self?.inspector.updateLayerSelection() }
        inspector.onAddMaster = { [weak self] in self?.addMaster() }
        inspector.componentInspector.onChange = { [weak self] component in self?.changeSelectedComponent(component) }
        inspector.selectionInspector.onChange = { [weak self] box in self?.changeSelectionBox(box) }
        inspector.selectionInspector.onRenameAnchor = { [weak self] name in self?.renameSelectedAnchor(name) }
        editor.onFitStep = { [weak self] step in self?.inspector.applyFitStep(step) }
        inspector.onFitCurve = { [weak self] fit in self?.session.fitSelectedCurves(fit) }
        inspector.componentInspector.onOpenBase = { [weak self] name in
            guard let self, let index = self.session.font.glyphIndex(named: name) else { return NSSound.beep() }
            self.openGlyphInEditor(index)
        }
        session.onComponentSelectionChange = { [weak self] in self?.updateComponentInspector() }
        editor.onResizePreview = { [weak self] layer in
            guard let self else { return }
            if let layer {
                self.inspector.selectionInspector.show(self.editor.resizeFrame(for: layer)?.box)
            } else {
                self.updateComponentInspector()
            }
            guard self.editContainer.previewVisible, !self.session.editingBackground,
                  let li = self.session.currentLayerIndex else { return }
            let preview = self.editContainer.preview
            if let layer {
                preview.font.glyphs[self.session.currentGlyphIndex].layers[li] = layer
            } else {
                preview.font = self.session.font
            }
            preview.needsDisplay = true
        }
        editor.effectivePivot = { [weak self] in
            let p = self?.transformationOrigin() ?? (0, 0)
            return CGPoint(x: p.0, y: p.1)
        }
        editor.hasFreePivot = { [weak self] in self?.inspector.originPicker.hasReference == true }
        editor.onSetPivot = { [weak self] point in self?.inspector.originPicker.freePoint = point }
        inspector.originPicker.onChange = { [weak self] in self?.editor.needsDisplay = true }
        editor.onRenameAnchor = { [weak self] index in self?.renameAnchor(index) }
        inspector.onRemoveMaster = { [weak self] in self?.removeMaster() }
        inspector.onWidthChange = { [weak self] value in
            guard let self, value >= 0, value <= 10000 else { return }
            self.session.mutateCurrentLayer { $0.width = value.rounded() }
        }
        inspector.palette.onAction = { [weak self] in self?.applyPaletteAction($0) }

        // Text typed in the preview becomes the active tab's text (an empty
        // field gives a single-glyph tab back its glyph).
        editContainer.onPreviewTextEdited = { [weak self] text in
            guard let self, let selected = self.selectedEditText, self.editTexts.indices.contains(selected) else { return }
            let glyph = self.openedGlyphIndex.map { "/" + self.session.font.glyphs[$0].name } ?? ""
            self.editTexts[selected] = text.isEmpty ? glyph : text
            self.syncEditorLine()
            self.rebuildTabs()
        }
        // Typing in the canvas (text tool) rewrites the active tab's text.
        editor.onLineEdited = { [weak self] names, _ in
            guard let self, let selected = self.selectedEditText, self.editTexts.indices.contains(selected) else { return }
            let text = self.session.font.editText(forNames: names)
            self.editTexts[selected] = text
            self.setPreviewText(names.count == 1 && text.hasPrefix("/") ? "" : text)
            self.rebuildTabs()
        }
        editor.visibleGlyphOrder = { [weak self] in
            guard let self else { return [] }
            self.refreshOverview() // The font view can be hidden and out of date during editing.
            return self.overview.glyphIndicesInDisplayOrder
        }
        editor.onActivePositionChanged = { [weak self] _ in
            guard let self else { return }
            self.openedGlyphIndex = self.session.currentGlyphIndex
            self.updateChrome()
        }
        editContainer.onSelectMaster = { [weak self] id in
            self?.session.selectMaster(id: id)
        }
    }
}
