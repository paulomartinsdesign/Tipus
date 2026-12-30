import AppKit
import UniformTypeIdentifiers
import TipusCore

extension MainWindowController {

    // MARK: - Refresh

    func structureSignature() -> String {
        var parts = [session.font.familyName,
                     String(session.font.unitsPerEm),
                     String(session.font.masters.count),
                     String(session.font.glyphs.count),
                     session.font.keepsAlternatesTogether ? "1" : "0"]
        for master in session.font.masters {
            parts.append(master.id)
            parts.append(master.name)
        }
        for glyph in session.font.glyphs {
            parts.append(glyph.name)
            parts.append(glyph.unicode.map(String.init) ?? "-")
            parts.append(glyph.export ? "1" : "0")
        }
        return parts.joined(separator: "|")
    }

    func sessionChanged() {
        let signature = structureSignature()
        if signature != lastStructureSignature {
            lastStructureSignature = signature
            refreshLists()
        } else {
            updateLightweight()
        }
        updateChrome()
        window?.isDocumentEdited = session.hasUnsavedChanges
        recovery.schedule(self)
        refreshGlyphPreview()
        textPreview?.documentChanged()
        kerningWindow?.documentChanged()
    }

    func refreshLists() {
        editor.clearStemProbe()
        if mode == .font {
            refreshOverview()
        }
        sidebar.configure(mode: mode == .edit ? .edit : .font,
                          font: session.font,
                          masterID: session.currentMasterID,
                          currentGlyphIndex: session.currentGlyphIndex,
                          filter: filter)
        inspector.configure(mode: mode == .edit ? .edit : .font,
                            font: session.font,
                            masterID: session.currentMasterID,
                            currentGlyphIndex: session.currentGlyphIndex,
                            layerID: session.currentLayerID)
        updateComponentInspector()
        editContainer.update(font: session.font, session: session)
        sidebar.metricsView.configure(font: session.font, glyph: session.currentGlyph, layer: session.currentLayer)
        updateChrome()
    }

    func updateLightweight() {
        if mode == .font && overview.needsListRefresh(font: session.font, masterID: session.currentMasterID) {
            refreshOverview()
        } else {
            overview.updateSelection(index: session.currentGlyphIndex)
        }
        sidebar.updateSelection(currentGlyphIndex: session.currentGlyphIndex,
                                masterID: session.currentMasterID)
        inspector.update(font: session.font,
                         masterID: session.currentMasterID,
                         currentGlyphIndex: session.currentGlyphIndex,
                         layerID: session.currentLayerID)
        updateComponentInspector()
        editContainer.update(font: session.font, session: session)
        sidebar.metricsView.configure(font: session.font, glyph: session.currentGlyph, layer: session.currentLayer)
        editor.glyphDidChange()
        updateChrome()
    }

    func refreshOverview() {
        let entries = filteredIndices()
        overview.paletteIndex = session.shownPalette
        overview.configure(font: session.font,
                           masterID: session.currentMasterID,
                           entries: entries,
                           selectedIndex: session.currentGlyphIndex,
                           sectionTitle: overviewTitle,
                           mode: fontViewMode)
    }

    func filteredIndices() -> [Int] {
        session.font.glyphs.indices.filter { filter.matches(session.font.glyphs[$0]) }
    }

    var overviewTitle: String {
        if !filter.query.trimmingCharacters(in: .whitespaces).isEmpty {
            return "Resultados"
        }
        if filter.isEmpty { return "Letter, Latin" }
        return filter.title
    }

    /// Title line of the document tab: the file name when the document was saved,
    /// otherwise the family name — the subtitle is always the family name, matching
    /// a "Family / Style" tab.
    var documentName: String {
        fileURL?.deletingPathExtension().lastPathComponent ?? session.font.familyName
    }

    func updateChrome() {
        window?.title = "\(session.font.familyName) — \(ProductIdentity.name)"
        if let source = importedFontURL {
            documentTitle.stringValue = "Cópia de \(source.lastPathComponent)"
            documentTitle.toolTip = Self.importNote
        } else {
            documentTitle.stringValue = fileURL?.lastPathComponent ?? "Sem título"
            documentTitle.toolTip = nil
        }
        documentFamily.stringValue = session.font.familyName + (session.hasUnsavedChanges ? " — Editado" : "")
        fontTab.toolTip = documentName
        if let index = openedGlyphIndex, session.font.glyphs.indices.contains(index) {
            let glyph = session.font.glyphs[index]
            // The master name, or the brace/bracket layer being edited.
            let layer = session.currentLayer.map { session.font.displayName(of: $0) }
            let title = selectedEditText.map { editTabTitle(editTexts[$0]) } ?? glyph.name
            editTab?.setTitle(title)
            editTab?.toolTip = [title, layer].compactMap { $0 }.joined(separator: " · ")
        }
        fontTab.selectedTab = mode == .font
        for view in tabStack.arrangedSubviews {
            guard let tab = view as? ToolbarTabButton, tab !== fontTab else { continue }
            tab.selectedTab = mode == .edit && tab === editTab
        }
        viewModeControl.selectedSegment = fontViewMode == .grid ? 0 : 1
        updateToolButtons()
    }

    func selectDefaultGlyph() {
        guard !session.font.glyphs.isEmpty else { return }
        let index = session.font.glyphIndex(named: "A")
            ?? session.font.glyphs.firstIndex(where: { $0.unicode != nil && $0.unicode != 0x20 })
            ?? 0
        session.currentGlyphIndex = index
        session.selection.removeAll()
    }

    // MARK: - Modes and tabs

    @objc func fontTabTapped(_ sender: Any?) {
        switchToFontView()
    }

    @objc func editTabTapped(_ sender: Any?) {
        if let tab = sender as? ToolbarTabButton, editTexts.indices.contains(tab.tag), tab.tag != selectedEditText {
            return selectEditText(tab.tag)
        }
        switchToEditView()
    }

    /// A tab's title: the glyph name of a "/name" tab, else its text (shortened,
    /// line breaks shown as ¶).
    func editTabTitle(_ text: String) -> String {
        if text.isEmpty { return "Nova aba" }
        let names = session.font.glyphNames(inText: text)
        if text.hasPrefix("/"), names.count == 1 { return names[0] }
        let line = text.replacingOccurrences(of: "\n", with: "¶")
        return line.count > 18 ? String(line.prefix(17)) + "…" : line
    }

    func rebuildTabs() {
        for view in tabStack.arrangedSubviews {
            tabStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        tabStack.addArrangedSubview(fontTab)
        editTab = nil
        for (i, text) in editTexts.enumerated() {
            let tab = ToolbarTabButton(title: editTabTitle(text), target: self, action: #selector(editTabTapped(_:)))
            tab.tag = i
            tab.toolTip = text
            tabStack.addArrangedSubview(tab)
            if i == selectedEditText { editTab = tab }
        }
        updateChrome()
    }

    /// Closes the active Edit View tab (the next one, or the font view, takes
    /// over). False when the font view is showing, so the window closes instead.
    @discardableResult
    func closeActiveEditTab() -> Bool {
        guard mode == .edit, let selected = selectedEditText, editTexts.indices.contains(selected) else { return false }
        closedEditTexts.append(editTexts.remove(at: selected))
        selectedEditText = nil
        if editTexts.isEmpty {
            openedGlyphIndex = nil
            rebuildTabs()
            switchToFontView()
        } else {
            selectEditText(min(selected, editTexts.count - 1))
            rebuildTabs()
        }
        return true
    }

    /// Opens the file's DisplayStrings as Edit View tabs, the last one active,
    /// as Glyphs does when it opens a file.
    func openDisplayStrings() {
        documentTabs = DocumentTabs(font: session.font)
        let strings = documentTabs.texts
        guard !strings.isEmpty else { return }
        editTexts = strings
        selectEditText(strings.count - 1)
    }

    /// Shows tab `i`: its first glyph in the editor, its text in the preview
    /// (a single-glyph tab follows the glyph currently being edited).
    func selectEditText(_ i: Int) {
        guard editTexts.indices.contains(i) else { return }
        selectedEditText = i
        let text = editTexts[i]
        if text.isEmpty, session.currentGlyph != nil {
            setPreviewText("")
            showGlyphInEditor(session.currentGlyphIndex)
            editor.tool = .text
            editor.caret = 0
            return
        }
        let names = session.font.glyphNames(inText: text)
        setPreviewText(text.hasPrefix("/") && names.count == 1 ? "" : text)
        guard let first = names.first, let index = session.font.glyphIndex(named: first) else { return }
        showGlyphInEditor(index)
    }

    /// Opens a glyph for editing: it stays in the active tab when the tab's
    /// text has it, else goes to its own tab (reused or new).
    func openGlyphInEditor(_ index: Int) {
        guard session.font.glyphs.indices.contains(index) else { return }
        let name = session.font.glyphs[index].name
        if let selected = selectedEditText, editTexts.indices.contains(selected),
           session.font.glyphNames(inText: editTexts[selected]).contains(name) {
            // Same tab.
        } else if let existing = editTexts.firstIndex(of: "/" + name) {
            selectedEditText = existing
            setPreviewText("")
        } else {
            editTexts.append("/" + name)
            selectedEditText = editTexts.count - 1
            setPreviewText("")
        }
        showGlyphInEditor(index)
    }

    /// Gives the editor the active tab's glyphs, keeping the position being
    /// edited when it still holds the current glyph.
    func syncEditorLine() {
        guard let selected = selectedEditText, editTexts.indices.contains(selected) else {
            editor.lineNames = []
            return
        }
        let names = session.font.editNames(inText: editTexts[selected])
        let current = session.currentGlyph?.name ?? ""
        if !(names.indices.contains(editor.activePosition) && names[editor.activePosition] == current) {
            editor.activePosition = names.firstIndex(of: current) ?? 0
        }
        editor.lineNames = names
        editor.caret = min(editor.activePosition, names.count)
    }

    private func showGlyphInEditor(_ index: Int) {
        openedGlyphIndex = index
        mode = .edit
        overview.isHidden = true
        editContainer.isHidden = false
        session.selectGlyph(index: index, notify: false)
        syncEditorLine()
        session.notifyChange()
        rebuildTabs()
        refreshLists()
        updateChrome()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.mode == .edit else { return }
            self.editor.glyphDidChange()
            self.editor.fitToView()
            self.window?.makeFirstResponder(self.editor)
        }
    }

    func openCurrentGlyphInEditor() {
        openGlyphInEditor(session.currentGlyphIndex)
    }

    @objc func setGridOrderAction(_ sender: NSMenuItem) {
        guard let order = FontOverviewView.GridOrder(rawValue: sender.tag) else { return }
        overview.setGridOrder(order)
    }

    @objc func resetListOrderAction(_ sender: Any?) {
        overview.resetListOrder()
    }

    func setFontViewMode(_ mode: FontOverviewView.Mode) {
        fontViewMode = mode
        viewModeControl.selectedSegment = mode == .grid ? 0 : 1
        if self.mode == .font {
            refreshOverview()
        }
    }

    func switchToEditView() {
        guard openedGlyphIndex != nil else { return }
        mode = .edit
        overview.isHidden = true
        editContainer.isHidden = false
        refreshLists()
        updateChrome()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.mode == .edit else { return }
            self.editor.glyphDidChange()
            self.window?.makeFirstResponder(self.editor)
        }
    }

    func switchToFontView() {
        mode = .font
        overview.isHidden = false
        editContainer.isHidden = true
        viewModeControl.isHidden = false
        refreshLists()
        updateChrome()
        window?.makeFirstResponder(overview)
    }

    @objc func viewModeChanged(_ sender: NSSegmentedControl) {
        fontViewMode = sender.selectedSegment == 0 ? .grid : .list
        if mode == .font { refreshOverview() } else { fontTabTapped(sender) }
    }
}
