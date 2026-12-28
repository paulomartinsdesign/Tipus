import AppKit
import TipusCore

/// Macro window, Scripts menu and plugins.
extension MainWindowController: NSMenuDelegate {

    private static let macroCodeKey = "MacroCode"
    private static let scriptItemTag = 9100
    private static var macroWindow: NSPanel?
    private static var codeView: NSTextView?
    private static var outputView: NSTextView?
    private static var python: URL?

    static var scriptsFolder: URL { PluginLoader.directory(for: .scripts) }
    static var pluginsFolder: URL { PluginLoader.directory(for: .plugins) }

    // MARK: - Macro window

    @objc func showMacroWindow(_ sender: Any?) {
        if let panel = Self.macroWindow { panel.makeKeyAndOrderFront(nil); return }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 520),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        panel.title = "Macros"
        panel.isFloatingPanel = false
        panel.hidesOnDeactivate = false
        func textArea(editable: Bool) -> (NSScrollView, NSTextView) {
            let scroll = NSTextView.scrollableTextView()
            let text = scroll.documentView as! NSTextView
            text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            text.isEditable = editable
            text.isAutomaticQuoteSubstitutionEnabled = false
            text.isAutomaticDashSubstitutionEnabled = false
            text.isAutomaticTextReplacementEnabled = false
            text.isAutomaticSpellingCorrectionEnabled = false
            return (scroll, text)
        }
        let (codeScroll, code) = textArea(editable: true)
        code.string = UserDefaults.standard.string(forKey: Self.macroCodeKey)
            ?? "from TipusApp import Tipus\n\nfont = Tipus.font\nfor layer in font.selectedLayers:\n    print(layer.parent.name, layer.LSB, layer.RSB)\n"
        let (outputScroll, output) = textArea(editable: false)
        let split = NSSplitView()
        split.isVertical = false
        split.dividerStyle = .thin
        split.addArrangedSubview(codeScroll)
        split.addArrangedSubview(outputScroll)
        let run = NSButton(title: "Executar", target: self, action: #selector(runMacro(_:)))
        run.keyEquivalent = "\r"
        run.keyEquivalentModifierMask = [.command]
        let clear = NSButton(title: "Limpar saída", target: self, action: #selector(clearMacroOutput(_:)))
        let cancel = NSButton(title: "Cancelar execução", target: self, action: #selector(cancelScript(_:)))
        let buttons = NSStackView(views: [clear, NSView(), cancel, run])
        let stack = NSStackView(views: [split, buttons])
        stack.orientation = .vertical
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        panel.contentView = stack
        split.setPosition(320, ofDividerAt: 0)
        panel.center()
        Self.macroWindow = panel
        Self.codeView = code
        Self.outputView = output
        panel.makeKeyAndOrderFront(nil)
    }

    @objc func runMacro(_ sender: Any?) {
        guard let code = Self.codeView?.string else { return }
        UserDefaults.standard.set(code, forKey: Self.macroCodeKey)
        runScript(code: code, title: "Macro")
    }

    @objc func cancelScript(_ sender: Any?) { scriptCancellation?.cancel() }

    @objc func clearMacroOutput(_ sender: Any?) { Self.outputView?.string = "" }

    private func log(_ text: String) {
        if Self.outputView == nil { showMacroWindow(nil) }
        guard let output = Self.outputView else { return }
        output.string += text
        output.scrollToEndOfDocument(nil)
    }

    /// Runs Python against the open font; a changed font is applied as one undoable step.
    func runScript(code: String, title: String) {
        guard !runningScript else { return NSSound.beep() }
        if Self.python == nil { Self.python = ScriptRunner.findPython() }
        guard let python = Self.python else {
            showError("Nenhum Python 3 encontrado. Verifique a instalação ou defina TIPUS_PYTHON antes de abrir o Tipus.")
            return
        }
        let font = session.font
        let document = session.editingContextID
        let token = ScriptCancellation()
        scriptCancellation = token
        let context = ScriptContext(currentGlyph: session.currentGlyph?.name, currentMasterID: session.currentMasterID,
                                    currentLayerID: session.currentLayerID, filePath: fileURL?.path)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let outcome = Result { try ScriptRunner.run(code: code, font: font, context: context, python: python, cancellation: token) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.scriptCancellation = nil
                switch outcome {
                case .failure(let error):
                    self.log("— \(title): \(error.localizedDescription)\n")
                case .success(let result):
                    if !result.output.isEmpty || result.failed || Self.outputView != nil {
                        self.log(result.output + (result.failed ? "— \(title) falhou\n" : ""))
                    }
                    if !result.failed { self.lastScript = (code, title) }
                    if let edited = result.font {
                        guard document == self.session.editingContextID, font == self.session.font else {
                            self.log("— \(title) terminou depois de outra edição. O resultado foi descartado.\n")
                            return
                        }
                        let index = self.session.currentGlyphIndex
                        self.session.mutate { $0 = edited }
                        self.session.selectGlyph(index: min(index, max(edited.glyphs.count - 1, 0)))
                    }
                }
            }
        }
    }

    // MARK: - Scripts menu

    @objc func repeatScript(_ sender: Any?) {
        guard let lastScript else { return }
        runScript(code: lastScript.code, title: lastScript.title)
    }

    @objc func openScriptsFolder(_ sender: Any?) { reveal(Self.scriptsFolder) }
    @objc func openPluginsFolder(_ sender: Any?) { reveal(Self.pluginsFolder) }

    private func reveal(_ folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    @objc func runScriptItem(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL,
              let code = try? String(contentsOf: url, encoding: .utf8) else { return }
        runScript(code: code, title: sender.title)
    }

    @objc func toggleReporter(_ sender: NSMenuItem) {
        guard let script = sender.representedObject as? URL else { return }
        var scripts = editor.reporters.scripts
        if let index = scripts.firstIndex(of: script) { scripts.remove(at: index) }
        else { scripts.append(script) }
        editor.reporters.configure(scripts, editor: editor)
    }

    @objc func selectPluginTool(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? ScriptItem else { return }
        activateTool(.plugin)
        editor.pluginTool.item = item
        editor.needsDisplay = true
    }

    @objc func reloadLayerPlugins() {
        guard editor.pluginTool.item != nil || !editor.reporters.scripts.isEmpty else { return }
        let available = PluginLoader.plugins(in: Self.pluginsFolder, disabled: PluginManagerPanel.disabled)
        if let item = editor.pluginTool.item {
            if let updated = available.first(where: { $0.script == item.script && $0.kind == .tool }) {
                editor.pluginTool.item = updated
            } else { editor.tool = .select }
        }
        let enabled = Set(available.filter { $0.kind == .reporter }.map(\.script))
        editor.reporters.configure(editor.reporters.scripts.filter(enabled.contains), editor: editor)
    }

    /// Rebuilds the plugin and script entries below the fixed items each time the menu opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        while let item = menu.items.last, item.tag == Self.scriptItemTag { menu.removeItem(item) }
        func entry(_ item: ScriptItem) -> NSMenuItem {
            let menuItem = NSMenuItem(title: item.title, action: #selector(runScriptItem(_:)), keyEquivalent: "")
            menuItem.representedObject = item.script
            if item.kind == .tool {
                menuItem.action = #selector(selectPluginTool(_:))
                menuItem.representedObject = item
                menuItem.state = editor.pluginTool.item?.script == item.script ? .on : .off
            } else if item.kind == .reporter {
                menuItem.action = #selector(toggleReporter(_:))
                menuItem.state = editor.reporters.scripts.contains(item.script) ? .on : .off
            }
            menuItem.target = self
            menuItem.tag = Self.scriptItemTag
            return menuItem
        }
        let plugins = PluginLoader.plugins(in: Self.pluginsFolder, disabled: PluginManagerPanel.disabled)
        if !plugins.isEmpty {
            let separator = NSMenuItem.separator()
            separator.tag = Self.scriptItemTag
            menu.addItem(separator)
            plugins.forEach { menu.addItem(entry($0)) }
        }
        let scripts = PluginLoader.scripts(in: Self.scriptsFolder)
        guard !scripts.isEmpty else { return }
        let separator = NSMenuItem.separator()
        separator.tag = Self.scriptItemTag
        menu.addItem(separator)
        var submenus: [String: NSMenu] = [:]
        for script in scripts {
            var target = menu
            var path = ""
            for folder in script.group {
                path += "/" + folder
                if let existing = submenus[path] { target = existing; continue }
                let sub = NSMenu(title: folder)
                let holder = NSMenuItem(title: folder, action: nil, keyEquivalent: "")
                holder.submenu = sub
                holder.tag = Self.scriptItemTag
                target.addItem(holder)
                submenus[path] = sub
                target = sub
            }
            target.addItem(entry(script))
        }
    }
}
