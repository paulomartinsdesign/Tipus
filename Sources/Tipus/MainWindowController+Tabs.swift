import AppKit
import TipusCore

/// Tab navigation: the font view is tab 1 and the Edit View tabs follow.
extension MainWindowController {

    /// Number of the tab showing (1 = font view).
    private var currentTabNumber: Int {
        mode == .font ? 1 : (selectedEditText ?? 0) + 2
    }

    /// Shows tab `number` (1 = font view, 2… = Edit View tabs).
    func showTab(number: Int) {
        if number <= 1 { return switchToFontView() }
        let i = number - 2
        guard editTexts.indices.contains(i) else { return NSSound.beep() }
        if i == selectedEditText { switchToEditView() } else { selectEditText(i) }
    }

    /// ⌥⌘1…⌥⌘9 (the menu item's tag holds the number).
    @objc func showTabAction(_ sender: Any?) {
        showTab(number: (sender as? NSMenuItem)?.tag ?? 1)
    }

    /// ⌃Tab / ⌃⇧Tab: the next or previous tab, wrapping around.
    @objc func showNextTabAction(_ sender: Any?) { showAdjacentTab(by: 1) }
    @objc func showPreviousTabAction(_ sender: Any?) { showAdjacentTab(by: -1) }

    private func showAdjacentTab(by step: Int) {
        let count = editTexts.count + 1
        guard count > 1 else { return NSSound.beep() }
        showTab(number: ((currentTabNumber - 1 + step) % count + count) % count + 1)
    }

    /// ⌘F: find glyphs and insert them into the active tab's text.
    @objc func findGlyphsAction(_ sender: Any?) {
        guard let window else { return }
        if mode == .font {
            if !sidebarVisible { toggleSidebarAction(sender) }
            sidebar.focusSearch()
            return
        }
        if selectedEditText == nil {
            guard session.font.glyphs.indices.contains(session.currentGlyphIndex) else { return NSSound.beep() }
            openGlyphInEditor(session.currentGlyphIndex)
        }
        let sheet = GlyphSearchSheet(font: session.font)
        sheet.onInsert = { [weak self] names in
            guard let self else { return }
            self.editor.insertGlyphs(names)
            self.window?.makeFirstResponder(self.editor)
        }
        glyphSearchSheet = sheet
        if let sheetWindow = sheet.window { window.beginSheet(sheetWindow) }
    }

    /// ⌘⌥⇧P: a placeholder (shows the glyph being edited) at the caret.
    @objc func addPlaceholderAction(_ sender: Any?) {
        guard mode == .edit, selectedEditText != nil else { return NSSound.beep() }
        editor.insertGlyphs([FontDocument.placeholderName])
    }

    /// Edit → Select Sample Text (⌥⌘F): inserts a sample string into the active tab.
    @objc func selectSampleTextAction(_ sender: Any?) {
        guard let window else { return }
        if mode != .edit || selectedEditText == nil {
            guard session.font.glyphs.indices.contains(session.currentGlyphIndex) else { return NSSound.beep() }
            openGlyphInEditor(session.currentGlyphIndex)
        }
        let sheet = SampleStringsSheet()
        sheet.onInsert = { [weak self] text in
            guard let self else { return }
            self.editor.insertGlyphs(self.session.font.editNames(inText: text))
            self.window?.makeFirstResponder(self.editor)
        }
        sampleStringsSheet = sheet
        if let sheetWindow = sheet.window { window.beginSheet(sheetWindow) }
    }

    /// Edit → Next / Previous Sample String: the active tab's text becomes the
    /// next (or previous) sample string, wrapping around.
    @objc func nextSampleStringAction(_ sender: Any?) { stepSampleString(by: 1) }
    @objc func previousSampleStringAction(_ sender: Any?) { stepSampleString(by: -1) }

    private func stepSampleString(by step: Int) {
        let samples = SampleStringsSheet.saved
        guard !samples.isEmpty, mode == .edit, let selected = selectedEditText, editTexts.indices.contains(selected) else {
            return NSSound.beep()
        }
        let current = samples.firstIndex(of: editTexts[selected])
        let next = current.map { (($0 + step) % samples.count + samples.count) % samples.count } ?? (step > 0 ? 0 : samples.count - 1)
        guard !session.font.glyphNames(inText: samples[next]).isEmpty else { return NSSound.beep() }
        editTexts[selected] = samples[next]
        selectEditText(selected)
        rebuildTabs()
    }

    /// Window → Text Preview.
    @objc func showTextPreview(_ sender: Any?) {
        let controller = textPreview ?? TextPreviewWindowController(session: session)
        textPreview = controller
        controller.showWindow(nil)
        controller.refresh()
    }

    /// ⌘⇧W: closes the active Edit View tab.
    @objc func closeTabAction(_ sender: Any?) {
        if !closeActiveEditTab() { NSSound.beep() }
    }

    /// Opens an Edit View text in a new tab and makes it active.
    func openTextInNewTab(_ text: String) {
        editTexts.append(text)
        selectEditText(editTexts.count - 1)
        rebuildTabs()
        window?.makeKeyAndOrderFront(nil)
    }

    /// ⌥⌘⇧W: opens the last closed tab again.
    @objc func reopenClosedTabAction(_ sender: Any?) {
        guard let text = closedEditTexts.popLast() else { return NSSound.beep() }
        editTexts.append(text)
        selectEditText(editTexts.count - 1)
        rebuildTabs()
    }
}
