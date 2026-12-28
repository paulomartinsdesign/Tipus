import AppKit
import UniformTypeIdentifiers
import TipusCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {

    private var windowController: MainWindowController?
    private var scriptsMenu: NSMenu?
    private var shortcutPanel: ShortcutPanel?
    private(set) var shortcutBindings: ShortcutBindings!
    @objc func showLicenses(_ sender: Any?) {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Licenses"),
              FileManager.default.fileExists(atPath: folder.path) else {
            windowController?.showError("Consulte THIRD_PARTY.md e LICENSES na pasta do projeto.")
            return
        }
        NSWorkspace.shared.open(folder)
    }

    @objc func showKeyboardShortcuts(_ sender: Any?) {
        let panel = shortcutPanel ?? ShortcutPanel(bindings: shortcutBindings)
        shortcutPanel = panel
        panel.refresh()
        panel.showWindow(nil)
    }
    // Launch Services can deliver its open request before the editor has been created.
    private var pendingOpens: [(url: URL, reply: ((Bool) -> Void)?)] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let env = ProductIdentity.environment()
        let readable = FontFile.readable.map { "." + $0 }
        let path = CommandLine.arguments.dropFirst().first { arg in readable.contains { arg.lowercased().hasSuffix($0) } }
        let welcome = pendingOpens.isEmpty && path == nil &&
            (env["TIPUS_WELCOME"] == "1" || (WelcomeWindowController.showsAtLaunch && env["TIPUS_SNAPSHOT"] == nil))
        // Prepare the editor offscreen. Only explicit demo and snapshot requests need the sample font.
        let snapshot = !welcome && env["TIPUS_SNAPSHOT"] != nil
        let session = FontSession(font: snapshot ? SampleFont.make() : .newDocument())
        let controller = MainWindowController(session: session)
        buildMenu(for: controller)
        let restored = pendingOpens.isEmpty && path == nil && env["TIPUS_SNAPSHOT"] == nil
            && controller.offerRecovery()
        if !welcome && !restored { controller.showWindow(nil) }

        if !pendingOpens.isEmpty {
            let requests = pendingOpens
            pendingOpens.removeAll()
            for request in requests {
                let opened = controller.open(url: request.url)
                request.reply?(opened)
            }
        } else if let path {
            controller.open(url: URL(fileURLWithPath: path))
        } else if welcome && !restored {
            controller.showWelcome(nil)
        }
        NSApp.activate(ignoringOtherApps: true)

        if env["TIPUS_VIEW"] == "list" {
            controller.setFontViewMode(.list)
        }
        // Snapshots of a given glyph and master: TIPUS_GLYPH=h TIPUS_MASTER=Light.
        if let name = env["TIPUS_GLYPH"],
           let index = controller.session.font.glyphIndex(named: name) {
            controller.session.selectGlyph(index: index)
        }
        if let name = env["TIPUS_MASTER"],
           let master = controller.session.font.masters.first(where: { $0.name == name }) {
            controller.session.selectMaster(id: master.id)
        }
        if env["TIPUS_OPEN_EDIT"] == "1" {
            controller.openCurrentGlyphInEditor()
        }
        // Tab to show (1 = font view), as ⌥⌘1…⌥⌘9 would.
        if let n = env["TIPUS_TAB"].flatMap(Int.init) {
            controller.showTab(number: n)
        }
        if env["TIPUS_TEXT_PREVIEW"] == "1" {
            controller.showTextPreview(nil)
            let env = ProductIdentity.environment()
            controller.textPreview?.show(text: env["TIPUS_PREVIEW_TEXT"], features: env["TIPUS_PREVIEW_FEATURES"],
                                         direction: env["TIPUS_PREVIEW_DIRECTION"])
        }
        if env["TIPUS_SAMPLES"] == "1" {
            controller.selectSampleTextAction(nil)
        }
        if let query = env["TIPUS_FIND"] {
            controller.findGlyphsAction(nil)
            controller.glyphSearchSheet?.search(query)
            if env["TIPUS_FIND_INSERT"] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { controller.glyphSearchSheet?.insert() }
            }
        }
        switch env["TIPUS_BACKGROUND"] {
        case "show": controller.toggleShowBackgroundAction(nil)
        case "edit": controller.toggleEditBackgroundAction(nil)
        default: break
        }
        // Layer to edit by name (brace, bracket or color layers): TIPUS_LAYER="Color 1".
        if let name = env["TIPUS_LAYER"],
           let layer = controller.session.currentGlyph?.layers.first(where: { $0.name == name }) {
            controller.session.selectLayer(id: layer.layerId)
        }
        switch env["TIPUS_TOOL"] {
        case "text": controller.textToolAction(nil)
        case "pen": controller.penToolAction(nil)
        case "rotate": controller.rotateToolAction(nil)
        case "scale": controller.scaleToolAction(nil)
        default: break
        }
        // Clicks on the editor, "x,y" in font units; several separated by ";".
        if let clicks = env["TIPUS_CLICK"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                for click in clicks.split(separator: ";") {
                    // Prefixes: "+" ⇧, "~" ⌥, "*" double click.
                    let prefix = click.prefix(while: { "+~*".contains($0) })
                    let xy = click.dropFirst(prefix.count).split(separator: ",").compactMap { Double($0) }
                    if xy.count == 2 {
                        controller.clickInEditor(x: xy[0], y: xy[1], shift: prefix.contains("+"),
                                                 option: prefix.contains("~"), double: prefix.contains("*"))
                    }
                }
            }
        }
        // Drags on the editor, "x0,y0>x1,y1" in font units; several separated by ";".
        if let drags = env["TIPUS_DRAG"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                // Switch tools through the editor shortcut after selecting items.
                if let keys = env["TIPUS_BEFORE_DRAG_KEYS"] { controller.typeInEditor(keys) }
                for drag in drags.split(separator: ";") {
                    let ends = drag.split(separator: ">").map { $0.split(separator: ",").compactMap { Double($0) } }
                    if ends.count == 2, ends.allSatisfy({ $0.count == 2 }) {
                        controller.dragInEditor(from: CGPoint(x: ends[0][0], y: ends[0][1]), to: CGPoint(x: ends[1][0], y: ends[1][1]))
                    }
                }
            }
        }
        // The editor's context menu at "x,y" (font units), printed to standard error.
        if let at = env["TIPUS_CONTEXT_MENU"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
                let xy = at.split(separator: ",").compactMap { Double($0) }
                guard xy.count == 2, let window = controller.window else { return }
                let location = controller.editor.convert(controller.editor.toView(CGPoint(x: xy[0], y: xy[1])), to: nil)
                if let event = NSEvent.mouseEvent(with: .rightMouseDown, location: location, modifierFlags: [], timestamp: 0,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                  clickCount: 1, pressure: 1),
                   let menu = controller.editor.menu(for: event) {
                    let titles = menu.items.map { $0.isSeparatorItem ? "—" : $0.title }.joined(separator: " | ")
                    FileHandle.standardError.write("context menu: \(titles)\n".data(using: .utf8)!)
                }
            }
        }
        // Window controller actions to run after the clicks, e.g. "addGuideAction:" (separated by ";").
        if let actions = env["TIPUS_ACTIONS"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                for name in actions.split(separator: ";") {
                    let selector = NSSelectorFromString(String(name))
                    if controller.responds(to: selector) { controller.perform(selector, with: nil) }
                }
            }
        }
        // Keys typed into the editor (⌫ ← → as keys), after the editor is up.
        if let typed = env["TIPUS_TYPE"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { controller.typeInEditor(typed) }
        }
        if env["TIPUS_HIDE_SIDEBAR"] == "1" {
            controller.toggleSidebarAction(nil)
        }
        if let name = env["TIPUS_SIDEBAR_GLYPH"],
           let index = controller.session.font.glyphIndex(named: name) {
            // Snapshot hook: a glyph picked in the sidebar.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { controller.sidebar.onSelectGlyph?(index) }
        }
        if let palette = env["TIPUS_PALETTE"].flatMap(Int.init) {
            // Snapshot hook: View → Color Palette → Palette n + 1.
            let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            item.tag = palette
            controller.showPaletteAction(item)
        }
        if env["TIPUS_HIDE_INSPECTOR"] == "1" {
            controller.toggleInspectorAction(nil)
        }
        if env["TIPUS_NEW_PROJECT"] == "1" {
            controller.newProject(nil)
        }
        if env["TIPUS_FEATURES"] == "1" {
            controller.showFeaturesSheet(nil)
        }
        if let folder = env["TIPUS_PLUGINS"] {
            PluginManagerPanel.show(folder: URL(fileURLWithPath: folder))
        }
        if env["TIPUS_KERNING"] == "1" {
            controller.showKerningSheet(nil)
            if let filter = env["TIPUS_KERNING_FILTER"] {
                controller.kerningWindow?.show(filter: filter)
            }
        }
        if env["TIPUS_PREVIEW_TEXT"] != nil || env["TIPUS_PREVIEW_OPEN"] == "1" {
            controller.editContainer.setPreviewVisible(true)
        }
        if let text = env["TIPUS_PREVIEW_TEXT"] {
            controller.setPreviewText(text)
            if let cursor = env["TIPUS_KERN_CURSOR"].flatMap(Int.init) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { controller.focusKerning(cursor: cursor) }
            }
        }
        if let tab = env["TIPUS_FONT_INFO"].flatMap(Int.init) {
            controller.showFontInfoSheet(nil)
            controller.fontInfoSheet?.selectTab(tab)
            // Snapshot hook: the translations dialog of property N (Font tab).
            if let property = env["TIPUS_TRANSLATIONS"].flatMap(Int.init) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { controller.fontInfoSheet?.showTranslations(property) }
            }
        }

        if let snapshotPath = env["TIPUS_SNAPSHOT"] {
            let delay = env["TIPUS_SNAPSHOT_DELAY"].flatMap(Double.init) ?? 1.2
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                // An open sheet is captured instead of the window, with its frame
                // view so the window background is drawn too.
                let welcome = env["TIPUS_WELCOME"] == "1"
                    ? NSApp.windows.first { $0.windowController is WelcomeWindowController } : nil
                let plugins = env["TIPUS_PLUGINS"] != nil
                    ? NSApp.windows.first { $0.title == "Plugins" } : nil
                let preview = env["TIPUS_TEXT_PREVIEW"] == "1"
                    ? NSApp.windows.first { $0.title == "Prévia de texto" } : nil
                let kerning = env["TIPUS_KERNING"] == "1" ? controller.kerningWindow?.window : nil
                let modal = env["TIPUS_TRANSLATIONS"] != nil
                    ? controller.fontInfoSheet?.window?.attachedSheet : nil
                let target = modal ?? welcome ?? plugins ?? preview ?? kerning ?? controller.fontInfoSheet?.window
                    ?? controller.window?.attachedSheet ?? controller.window
                if let view = target?.contentView?.superview ?? target?.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: snapshotPath))
                    }
                }
                // terminate(_:) waits for open sheets; a snapshot run just exits.
                exit(0)
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        windowController?.confirmClosing() == false ? .terminateCancel : .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        guard let first = filenames.first else {
            sender.reply(toOpenOrPrint: .failure)
            return
        }
        let url = URL(fileURLWithPath: first)
        guard windowController != nil else {
            pendingOpens.append((url, { opened in sender.reply(toOpenOrPrint: opened ? .success : .failure) }))
            return
        }
        sender.reply(toOpenOrPrint: openExternalDocument(url) ? .success : .failure)
    }

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        let url = URL(fileURLWithPath: filename)
        guard windowController != nil else {
            pendingOpens.append((url, nil))
            return true
        }
        return openExternalDocument(url)
    }

    private func openExternalDocument(_ url: URL) -> Bool {
        guard let controller = windowController, controller.mayReplaceDocument(),
              controller.open(url: url, errorWindow: controller.activeWelcome?.window) else { return false }
        controller.window?.makeKeyAndOrderFront(nil)
        controller.dismissWelcome()
        return true
    }

    // Resolve URLs only when the user opens this submenu. Keep file
    // names out of the shortcut catalog.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let urls = RecentFiles.urls
        let counts = Dictionary(grouping: urls, by: \.lastPathComponent)
        for url in urls {
            let title = counts[url.lastPathComponent]?.count == 1 ? url.lastPathComponent
                : url.lastPathComponent + " — " + url.deletingLastPathComponent().lastPathComponent
            let item = menu.addItem(withTitle: title, action: #selector(openRecent(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            item.toolTip = url.path
        }
        if urls.isEmpty {
            menu.addItem(withTitle: "Nenhum arquivo recente", action: nil, keyEquivalent: "")
        } else {
            menu.addItem(.separator())
            menu.addItem(withTitle: "Limpar menu", action: #selector(clearRecent(_:)), keyEquivalent: "").target = self
        }
    }

    @objc private func openRecent(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { _ = openExternalDocument(url) }
    }

    @objc private func clearRecent(_ sender: NSMenuItem) {
        RecentFiles.clear()
        windowController?.welcomeController?.reloadRecents()
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        windowController?.validateMenuItem(item) ?? true
    }

    // MARK: - Menu actions

    @objc func newDocument(_ sender: Any?) { windowController?.newDocument(sender) }
    @objc func newProject(_ sender: Any?) { windowController?.newProject(sender) }
    @objc func showWelcome(_ sender: Any?) { windowController?.showWelcome(sender) }
    @objc func openDocument(_ sender: Any?) { windowController?.openDocument(sender) }
    @objc func saveDocument(_ sender: Any?) { windowController?.saveDocument(sender) }
    @objc func saveGlyphs2Copy(_ sender: Any?) { windowController?.saveGlyphs2Copy(sender) }
    @objc func saveDocumentAs(_ sender: Any?) { windowController?.saveDocumentAs(sender) }
    @objc func showFontProof(_ sender: Any?) { windowController?.showFontProof(sender) }
    @objc func exportFont(_ sender: Any?) { windowController?.exportFont(sender) }
    @objc func exportEditableInstance(_ sender: Any?) { windowController?.exportEditableInstance(sender) }
    @objc func exportSources(_ sender: Any?) { windowController?.exportSources(sender) }
    @objc func checkCompatibility(_ sender: Any?) { windowController?.checkCompatibility(sender) }
    @objc func updateMetrics(_ sender: Any?) { windowController?.updateMetrics(sender) }
    @objc func editVerticalMetrics(_ sender: Any?) { windowController?.editVerticalMetrics(sender) }
    @objc func checkMetricsKeys(_ sender: Any?) { windowController?.checkMetricsKeys(sender) }
    @objc func editAxisMappings(_ sender: Any?) { windowController?.editAxisMappings(sender) }
    @objc func editVariableOrigin(_ sender: Any?) { windowController?.editVariableOrigin(sender) }
    @objc func renameKerningGroupAction(_ sender: Any?) { windowController?.renameKerningGroupAction(sender) }
    @objc func assignKerningGroupsAction(_ sender: Any?) { windowController?.assignKerningGroupsAction(sender) }
    @objc func nextMasterByNumber(_ sender: NSMenuItem) { windowController?.selectMaster(number: sender.tag) }
    @objc func newTextTab(_ sender: Any?) { windowController?.newTextTab() }
    @objc func newEmptyGlyph(_ sender: Any?) { windowController?.newEmptyGlyph() }
    @objc func openSelectedGlyphs(_ sender: Any?) { windowController?.openSelectedGlyphs() }
    @objc func repeatFilter(_ sender: Any?) { windowController?.repeatFilter() }
    @objc func correctAllMasters(_ sender: Any?) { windowController?.applyToMasters { $0.correctPathDirections() } }
    @objc func tidyAllMasters(_ sender: Any?) { windowController?.applyToMasters { $0.paths = $0.paths.map { $0.tidied() } } }
    @objc func addComponentAllMasters(_ sender: Any?) { windowController?.chooseComponent(allMasters: true) }
    @objc func componentFromSelection(_ sender: Any?) { windowController?.componentFromSelection() }
    @objc func addGlyphs(_ sender: Any?) { windowController?.addGlyphs(sender) }
    @objc func makeComposite(_ sender: Any?) { windowController?.makeComposite(sender) }
    @objc func showKerningSheet(_ sender: Any?) { windowController?.showKerningSheet(sender) }
    @objc func showFeaturesSheet(_ sender: Any?) { windowController?.showFeaturesSheet(sender) }
    @objc func addColorLayer(_ sender: Any?) { windowController?.addColorLayer(sender) }
    @objc func editColorFill(_ sender: Any?) { windowController?.editColorFill(sender) }
    @objc func addBraceLayer(_ sender: Any?) { windowController?.addBraceLayer(sender) }
    @objc func addBracketLayer(_ sender: Any?) { windowController?.addBracketLayer(sender) }
    @objc func deleteSpecialLayer(_ sender: Any?) { windowController?.deleteSpecialLayer(sender) }
    @objc func showFontInfoSheet(_ sender: Any?) { windowController?.showFontInfoSheet(sender) }

    @objc func undoEdit(_ sender: Any?) { windowController?.undoEdit(sender) }
    @objc func redoEdit(_ sender: Any?) { windowController?.redoEdit(sender) }
    @objc func deleteSelection(_ sender: Any?) { windowController?.deleteSelection(sender) }
    @objc func selectAllNodes(_ sender: Any?) { windowController?.selectAllNodes(sender) }
    @objc func deselectAllNodes(_ sender: Any?) { windowController?.deselectAllNodes(sender) }
    @objc func invertSelectionAction(_ sender: Any?) { windowController?.invertSelectionAction(sender) }

    @objc func deleteGlyph(_ sender: Any?) { windowController?.deleteGlyph(sender) }
    @objc func duplicateGlyphAction(_ sender: Any?) { windowController?.duplicateGlyphAction(sender) }

    @objc func zoomInAction(_ sender: Any?) { windowController?.zoomInAction(sender) }
    @objc func zoomOutAction(_ sender: Any?) { windowController?.zoomOutAction(sender) }
    @objc func zoomFitAction(_ sender: Any?) { windowController?.zoomFitAction(sender) }
    @objc func toggleMetrics(_ sender: Any?) { windowController?.toggleMetrics(sender) }

    @objc func selectToolAction(_ sender: Any?) { windowController?.selectToolAction(sender) }
    @objc func penToolAction(_ sender: Any?) { windowController?.penToolAction(sender) }
    @objc func knifeToolAction(_ sender: Any?) { windowController?.knifeToolAction(sender) }
    @objc func rectangleToolAction(_ sender: Any?) { windowController?.rectangleToolAction(sender) }
    @objc func ellipseToolAction(_ sender: Any?) { windowController?.ellipseToolAction(sender) }
    @objc func rotateToolAction(_ sender: Any?) { windowController?.rotateToolAction(sender) }
    @objc func scaleToolAction(_ sender: Any?) { windowController?.scaleToolAction(sender) }
    @objc func measureToolAction(_ sender: Any?) { windowController?.measureToolAction(sender) }
    @objc func textToolAction(_ sender: Any?) { windowController?.textToolAction(sender) }
    @objc func alignToMetricAction(_ sender: Any?) { windowController?.alignToMetricAction(sender) }
    @objc func alignSelectedPointsAction(_ sender: Any?) { windowController?.alignSelectedPointsAction(sender) }
    @objc func correctPathDirection(_ sender: Any?) { windowController?.correctPathDirection(sender) }
    @objc func reversePaths(_ sender: Any?) { windowController?.reversePaths(sender) }
    @objc func addExtremes(_ sender: Any?) { windowController?.addExtremes(sender) }
    @objc func tidyUpPaths(_ sender: Any?) { windowController?.tidyUpPaths(sender) }
    @objc func smartGlyphSettings(_ sender: Any?) { windowController?.smartGlyphSettings(sender) }
    @objc func smartComponentValues(_ sender: Any?) { windowController?.smartComponentValues(sender) }
    @objc func openCorners(_ sender: Any?) { windowController?.openCorners(sender) }
    @objc func makeNodeFirstAction(_ sender: Any?) { windowController?.makeNodeFirstAction(sender) }
    @objc func glyphInfoAction(_ sender: Any?) { windowController?.glyphInfoAction(sender) }
    @objc func addCornerComponentAction(_ sender: Any?) { windowController?.addCornerComponentAction(sender) }
    @objc func removeCornerComponentsAction(_ sender: Any?) { windowController?.removeCornerComponentsAction(sender) }
    @objc func closeOpenCorners(_ sender: Any?) { windowController?.closeOpenCorners(sender) }
    @objc func removeOverlap(_ sender: Any?) { windowController?.removeOverlap(sender) }
    @objc func unionPaths(_ sender: Any?) { windowController?.unionPaths(sender) }
    @objc func subtractPaths(_ sender: Any?) { windowController?.subtractPaths(sender) }
    @objc func intersectPaths(_ sender: Any?) { windowController?.intersectPaths(sender) }
    @objc func showMacroWindow(_ sender: Any?) { windowController?.showMacroWindow(sender) }
    @objc func openScriptsFolder(_ sender: Any?) { windowController?.openScriptsFolder(sender) }
    @objc func openPluginsFolder(_ sender: Any?) { windowController?.openPluginsFolder(sender) }
    @objc func showPluginManager(_ sender: Any?) { PluginManagerPanel.show(folder: MainWindowController.pluginsFolder) }
    @objc func offsetCurveFilter(_ sender: Any?) { windowController?.offsetCurveFilter(sender) }
    @objc func roundCornersFilter(_ sender: Any?) { windowController?.roundCornersFilter(sender) }
    @objc func roughenFilter(_ sender: Any?) { windowController?.roughenFilter(sender) }
    @objc func hatchOutlineFilter(_ sender: Any?) { windowController?.hatchOutlineFilter(sender) }
    @objc func handToolAction(_ sender: Any?) { windowController?.handToolAction(sender) }
    @objc func zoomToolAction(_ sender: Any?) { windowController?.zoomToolAction(sender) }
    @objc func setLineAction(_ sender: Any?) { windowController?.setLineAction(sender) }
    @objc func setCurveAction(_ sender: Any?) { windowController?.setCurveAction(sender) }
    @objc func setQCurveAction(_ sender: Any?) { windowController?.setQCurveAction(sender) }
    @objc func setOffcurveAction(_ sender: Any?) { windowController?.setOffcurveAction(sender) }

    @objc func showFontViewAction(_ sender: Any?) { windowController?.showFontViewAction(sender) }
    /// ⌘W: the active Edit View tab first, then the window.
    @objc func closeTabOrWindow(_ sender: Any?) {
        if let controller = windowController, NSApp.keyWindow === controller.window, controller.closeActiveEditTab() { return }
        NSApp.keyWindow?.performClose(sender)
    }
    @objc func showEditViewAction(_ sender: Any?) { windowController?.showEditViewAction(sender) }
    @objc func showTabAction(_ sender: Any?) { windowController?.showTabAction(sender) }
    @objc func findGlyphsAction(_ sender: Any?) { windowController?.findGlyphsAction(sender) }
    @objc func showTextPreview(_ sender: Any?) { windowController?.showTextPreview(sender) }
    @objc func selectSampleTextAction(_ sender: Any?) { windowController?.selectSampleTextAction(sender) }
    @objc func nextSampleStringAction(_ sender: Any?) { windowController?.nextSampleStringAction(sender) }
    @objc func previousSampleStringAction(_ sender: Any?) { windowController?.previousSampleStringAction(sender) }
    @objc func toggleEditBackgroundAction(_ sender: Any?) { windowController?.toggleEditBackgroundAction(sender) }
    @objc func toggleShowBackgroundAction(_ sender: Any?) { windowController?.toggleShowBackgroundAction(sender) }
    @objc func addAnchorAction(_ sender: Any?) { windowController?.addAnchorAction(sender) }
    @objc func addComponentAction(_ sender: Any?) { windowController?.addComponentAction(sender) }
    @objc func toggleComponentAlignmentAction(_ sender: Any?) { windowController?.toggleComponentAlignmentAction(sender) }
    @objc func openComponentBaseAction(_ sender: Any?) { windowController?.openComponentBaseAction(sender) }
    @objc func decomposeComponentsAction(_ sender: Any?) { windowController?.decomposeComponentsAction(sender) }
    @objc func addGuideAction(_ sender: Any?) { windowController?.addGuideAction(sender) }
    @objc func toggleShowHintsAction(_ sender: Any?) { windowController?.toggleShowHintsAction(sender) }
    @objc func trueTypeHintAction(_ sender: NSMenuItem) { windowController?.trueTypeHintAction(sender) }
    @objc func addHorizontalHintAction(_ sender: Any?) { windowController?.addHorizontalHintAction(sender) }
    @objc func addVerticalHintAction(_ sender: Any?) { windowController?.addVerticalHintAction(sender) }
    @objc func removeHintsAction(_ sender: Any?) { windowController?.removeHintsAction(sender) }
    @objc func selectionToBackgroundAction(_ sender: Any?) { windowController?.selectionToBackgroundAction(sender) }
    @objc func addSelectionToBackgroundAction(_ sender: Any?) { windowController?.addSelectionToBackgroundAction(sender) }
    @objc func swapWithBackgroundAction(_ sender: Any?) { windowController?.swapWithBackgroundAction(sender) }
    @objc func clearBackgroundAction(_ sender: Any?) { windowController?.clearBackgroundAction(sender) }
    @objc func addPlaceholderAction(_ sender: Any?) { windowController?.addPlaceholderAction(sender) }
    @objc func showNextTabAction(_ sender: Any?) { windowController?.showNextTabAction(sender) }
    @objc func showPreviousTabAction(_ sender: Any?) { windowController?.showPreviousTabAction(sender) }
    @objc func closeTabAction(_ sender: Any?) { windowController?.closeTabAction(sender) }
    @objc func reopenClosedTabAction(_ sender: Any?) { windowController?.reopenClosedTabAction(sender) }
    @objc func toggleViewModeAction(_ sender: Any?) { windowController?.toggleViewModeAction(sender) }
    @objc func toggleSidebarAction(_ sender: Any?) { windowController?.toggleSidebarAction(sender) }
    @objc func toggleInspectorAction(_ sender: Any?) { windowController?.toggleInspectorAction(sender) }

    // MARK: - Menu construction

    func buildMenu(for controller: MainWindowController, preferences: UserDefaults = .standard) {
        windowController = controller
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu(title: ProductIdentity.name)
        appItem.submenu = appMenu
        appMenu.addItem(withTitle: "Sobre \(ProductIdentity.name)",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                        keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Licenças de terceiros…", action: #selector(showLicenses(_:)), keyEquivalent: "")
        add(appMenu, "Atalhos de teclado…", #selector(showKeyboardShortcuts(_:)), ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Ocultar \(ProductIdentity.name)",
                        action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Ocultar outros",
                        action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
            .keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Encerrar \(ProductIdentity.name)",
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        func submenu(_ title: String, in parent: NSMenu) -> NSMenu {
            let menu = NSMenu(title: title)
            parent.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
            return menu
        }
        func menuIcon(_ name: String) -> NSImage? { NSImage(systemSymbolName: name, accessibilityDescription: nil) }

        let file = submenu("Arquivo", in: mainMenu)
        add(file, "Novo", #selector(newDocument(_:)), "n").image = menuIcon("plus")
        add(file, "Novo a partir de conjuntos de glifos…", #selector(MainWindowController.newFromGlyphSets(_:)), "")
        add(file, "Novo projeto…", #selector(newProject(_:)), "n", [.command, .option])
        add(file, "Abrir…", #selector(openDocument(_:)), "o").image = menuIcon("arrow.up.right.square")
        let recent = submenu("Abrir recentes", in: file)
        recent.delegate = self
        file.items.last?.image = menuIcon("clock")
        file.addItem(.separator())
        add(file, "Fechar", #selector(closeTabOrWindow(_:)), "w").image = menuIcon("xmark")
        add(file, "Salvar", #selector(saveDocument(_:)), "s").image = menuIcon("square.and.arrow.down")
        add(file, "Salvar como…", #selector(saveDocumentAs(_:)), "s", [.command, .shift]).image = menuIcon("square.and.arrow.down.on.square")
        add(file, "Salvar Tudo", #selector(MainWindowController.saveAllDocuments(_:)), "")
        add(file, "Reverter…", #selector(MainWindowController.revertDocument(_:)), "")
        add(file, "Salvar cópia em Glyphs 2…", #selector(saveGlyphs2Copy(_:)), "")
        file.addItem(.separator())
        add(file, "Dados da fonte…", #selector(showFontInfoSheet(_:)), "i").image = menuIcon("info.circle")
        let imports = submenu("Importar", in: file)
        add(imports, "Fonte como cópia editável…", #selector(MainWindowController.importFontCopy(_:)), "")
        add(imports, "Lista de glifos…", #selector(MainWindowController.importGlyphNames(_:)), "")
        add(file, "Exportar…", #selector(exportFont(_:)), "e").image = menuIcon("square.and.arrow.up")
        add(file, "Gerar instância editável…", #selector(exportEditableInstance(_:)), "")
        add(file, "Exportar UFO/DesignSpace…", #selector(exportSources(_:)), "")
        file.addItem(.separator())
        add(file, "Configuração da página…", #selector(MainWindowController.pageSetup(_:)), "p", [.command, .shift])
        add(file, "Imprimir…", #selector(showFontProof(_:)), "p").image = menuIcon("printer")

        let edit = submenu("Editar", in: mainMenu)
        add(edit, "Desfazer", #selector(undoEdit(_:)), "z")
        add(edit, "Refazer", #selector(redoEdit(_:)), "z", [.command, .shift])
        edit.addItem(.separator())
        add(edit, "Cortar", #selector(NSText.cut(_:)), "x")
        add(edit, "Copiar", #selector(NSText.copy(_:)), "c")
        add(edit, "Colar", #selector(NSText.paste(_:)), "v")
        add(edit, "Excluir", #selector(deleteSelection(_:)), "\u{8}")
        add(edit, "Selecionar todos", #selector(selectAllNodes(_:)), "a")
        add(edit, "Desfazer seleção", #selector(deselectAllNodes(_:)), "a", [.command, .option])
        add(edit, "Inverter seleção", #selector(invertSelectionAction(_:)), "i", [.command, .option, .shift])
        add(edit, "Manter as seleções sincronizadas nas camadas", #selector(MainWindowController.toggleSelectionSync(_:)), "")
        edit.addItem(.separator())
        let find = submenu("Localizar", in: edit)
        add(find, "Buscar glifos…", #selector(findGlyphsAction(_:)), "f")
        add(find, "Próximo texto de exemplo", #selector(nextSampleStringAction(_:)), "")
        add(find, "Texto de exemplo anterior", #selector(previousSampleStringAction(_:)), "")
        add(edit, "Selecionar texto de exemplo…", #selector(selectSampleTextAction(_:)), "f", [.command, .option])
        add(edit, "Adicionar coringa", #selector(addPlaceholderAction(_:)), "p", [.command, .option, .shift])
        add(edit, "Mostrar todas as mestras", #selector(MainWindowController.toggleDisplayOption(_:)), "").tag = DisplayOption.allMasters.rawValue
        add(edit, "Info para seleção", #selector(MainWindowController.showSelectionInfo(_:)), "i", [.command, .option])
        let otherEdit = submenu("Outros", in: edit)
        add(otherEdit, "Abrir seleção em nova aba", #selector(openSelectedGlyphs(_:)), "\u{f701}")
        add(otherEdit, "Adicionar guia", #selector(addGuideAction(_:)), "")
        add(otherEdit, "Métricas verticais…", #selector(editVerticalMetrics(_:)), "")
        edit.addItem(.separator())
        add(edit, "Validar fonte…", #selector(MainWindowController.validateFont(_:)), "")
        add(edit, "Comparar fontes…", #selector(MainWindowController.compareFonts(_:)), "")
        add(edit, "Comparar família…", #selector(MainWindowController.compareFamily(_:)), "")

        let glyph = submenu("Glifo", in: mainMenu)
        add(glyph, "Adicionar glifos…", #selector(addGlyphs(_:)), "g", [.command, .shift])
        alias(glyph, "Adicionar glifos…", #selector(addGlyphs(_:)), "n", [.command, .shift])
        add(glyph, "Novo glifo", #selector(newEmptyGlyph(_:)), "n", [.command, .option, .shift])
        add(glyph, "Remover glifo", #selector(deleteGlyph(_:)), "\u{8}", [.command, .shift])
        add(glyph, "Duplicar glifo", #selector(duplicateGlyphAction(_:)), "d")
        add(glyph, "Atualizar dados do glifo", #selector(MainWindowController.updateGlyphData(_:)), "")
        add(glyph, "Atualizar métricas", #selector(updateMetrics(_:)), "m", [.command, .control])
        add(glyph, "Transformar métricas…", #selector(MainWindowController.transformMetrics(_:)), "")
        glyph.addItem(.separator())
        add(glyph, "Adicionar componente…", #selector(addComponentAction(_:)), "c", [.command, .shift])
        add(glyph, "Criar compósito", #selector(makeComposite(_:)), "c", [.command, .control])
        add(glyph, "Decompor componentes", #selector(decomposeComponentsAction(_:)), "d", [.command, .shift])
        add(glyph, "Componente a partir da seleção…", #selector(componentFromSelection(_:)), "c", [.command, .control, .shift])
        add(glyph, "Adicionar imagem…", #selector(MainWindowController.addImage(_:)), "")
        glyph.addItem(.separator())
        add(glyph, "Definir âncoras", #selector(MainWindowController.setDefaultAnchors(_:)), "u")
        add(glyph, "Resetar âncoras", #selector(MainWindowController.resetDefaultAnchors(_:)), "u", [.command, .shift])
        add(glyph, "Adicionar âncora…", #selector(addAnchorAction(_:)), "")
        glyph.addItem(.separator())
        let layers = submenu("Camadas", in: glyph)
        add(layers, "Nova layer intermediária (brace)…", #selector(addBraceLayer(_:)), "")
        add(layers, "Nova layer alternativa (bracket)…", #selector(addBracketLayer(_:)), "")
        add(layers, "Nova camada de cor", #selector(addColorLayer(_:)), "")
        add(layers, "Editar preenchimento…", #selector(editColorFill(_:)), "")
        add(layers, "Excluir camada especial", #selector(deleteSpecialLayer(_:)), "")
        let components = submenu("Componentes", in: glyph)
        add(components, "Adicionar componente em todas as mestras…", #selector(addComponentAllMasters(_:)), "c", [.command, .option, .shift])
        add(components, "Configurar smart glyph…", #selector(smartGlyphSettings(_:)), "")
        add(components, "Valores dos smart components…", #selector(smartComponentValues(_:)), "")
        let fontMenu = submenu("Fonte", in: glyph)
        add(fontMenu, "Features…", #selector(showFeaturesSheet(_:)), "f", [.command, .option, .shift])
        add(fontMenu, "Verificar métricas…", #selector(checkMetricsKeys(_:)), "")
        add(fontMenu, "Mapeamento de eixos…", #selector(editAxisMappings(_:)), "")
        add(fontMenu, "Origem da fonte variável…", #selector(editVariableOrigin(_:)), "")
        add(fontMenu, "Renomear grupo de kerning…", #selector(renameKerningGroupAction(_:)), "")
        add(fontMenu, "Atribuir grupos de kerning…", #selector(assignKerningGroupsAction(_:)), "")
        add(fontMenu, "Verificar compatibilidade…", #selector(checkCompatibility(_:)), "k", [.command, .option])

        let paths = submenu("Vetores", in: mainMenu)
        add(paths, "Reverter contornos", #selector(reversePaths(_:)), "r", [.command, .option, .control])
        add(paths, "Corrigir direção dos vetores", #selector(correctPathDirection(_:)), "r", [.command, .shift])
        add(paths, "Arredondar coordenadas", #selector(MainWindowController.roundCoordinates(_:)), "")
        add(paths, "Limpar contornos", #selector(tidyUpPaths(_:)), "t", [.command, .shift])
        add(paths, "Adicionar extremos", #selector(addExtremes(_:)), "")
        add(paths, "Remover sobreposição", #selector(removeOverlap(_:)), "o", [.command, .shift])
        add(paths, "Transformações…", #selector(MainWindowController.transformOutlines(_:)), "")
        paths.addItem(.separator())
        add(paths, "Alinhar seleção", #selector(alignSelectedPointsAction(_:)), "a", [.command, .shift])
        alias(paths, "Alinhar seleção", #selector(alignSelectedPointsAction(_:)), "a", [.command, .option, .shift])
        add(paths, "Alinhar à métrica…", #selector(alignToMetricAction(_:)), "")
        paths.addItem(.separator())
        add(paths, "Editar plano de fundo", #selector(toggleEditBackgroundAction(_:)), "b")
        add(paths, "Seleção para o plano de fundo", #selector(selectionToBackgroundAction(_:)), "j")
        alias(paths, "Seleção para o plano de fundo", #selector(selectionToBackgroundAction(_:)), "k")
        alias(paths, "Seleção para o plano de fundo", #selector(selectionToBackgroundAction(_:)), "b", [.command, .option])
        add(paths, "Definir plano de fundo…", #selector(MainWindowController.setBackgroundFromLayer(_:)), "")
        add(paths, "Trocar com plano de fundo", #selector(swapWithBackgroundAction(_:)), "j", [.command, .control])
        add(paths, "Interpolar com plano de fundo…", #selector(MainWindowController.interpolateBackground(_:)), "")
        add(paths, "Adicionar seleção ao plano de fundo", #selector(addSelectionToBackgroundAction(_:)), "j", [.command, .option])
        add(paths, "Limpar plano de fundo", #selector(clearBackgroundAction(_:)), "")
        paths.addItem(.separator())
        let more = submenu("Outro", in: paths)
        add(more, "Reconectar nós", #selector(MainWindowController.reconnectNodes(_:)), "")
        add(more, "Abrir cantos", #selector(openCorners(_:)), "")
        add(more, "Afiar canto", #selector(MainWindowController.sharpenCorner(_:)), "")
        add(more, "Fechar cantos abertos", #selector(closeOpenCorners(_:)), "")
        add(more, "Converter para cúbico", #selector(MainWindowController.convertToCubic(_:)), "")
        add(more, "Converter para quadrático", #selector(MainWindowController.convertToQuadratic(_:)), "")
        more.addItem(.separator())
        add(more, "Adicionar hint horizontal", #selector(addHorizontalHintAction(_:)), "")
        add(more, "Adicionar hint vertical", #selector(addVerticalHintAction(_:)), "")
        add(more, "Remover hints PostScript", #selector(removeHintsAction(_:)), "")
        more.addItem(TrueTypeHintCommand.menuItem())
        more.addItem(.separator())
        add(more, "Tornar primeiro nó", #selector(makeNodeFirstAction(_:)), "")
        add(more, "Nó de linha", #selector(setLineAction(_:)), "")
        add(more, "Nó de curva", #selector(setCurveAction(_:)), "")
        add(more, "Nó quadrático", #selector(setQCurveAction(_:)), "")
        add(more, "Nó fora da curva", #selector(setOffcurveAction(_:)), "")
        add(more, "Adicionar corner component…", #selector(addCornerComponentAction(_:)), "")
        add(more, "Remover corner components", #selector(removeCornerComponentsAction(_:)), "")
        more.addItem(.separator())
        add(more, "Corrigir direção em todas as mestras", #selector(correctAllMasters(_:)), "r", [.command, .option, .shift])
        add(more, "Limpar contornos em todas as mestras", #selector(tidyAllMasters(_:)), "t", [.command, .option, .shift])
        let boolean = submenu("Operações booleanas", in: paths)
        add(boolean, "Unir", #selector(unionPaths(_:)), "")
        add(boolean, "Subtrair", #selector(subtractPaths(_:)), "")
        add(boolean, "Interseção", #selector(intersectPaths(_:)), "")

        let filters = submenu("Filtro", in: mainMenu)
        add(filters, "Re-executar último filtro", #selector(repeatFilter(_:)), "r")
        filters.addItem(.separator())
        add(filters, "Ordem das formas…", #selector(MainWindowController.shapeOrderFilter(_:)), "")
        add(filters, "Extrudar…", #selector(MainWindowController.extrudeFilter(_:)), "")
        add(filters, "Glifo como imagem…", #selector(MainWindowController.exportGlyphImage(_:)), "")
        add(filters, "Expandir vetores…", #selector(offsetCurveFilter(_:)), "")
        add(filters, "Hachurar…", #selector(hatchOutlineFilter(_:)), "")
        add(filters, "Arredondar cantos…", #selector(roundCornersFilter(_:)), "")
        add(filters, "Criar linhas…", #selector(MainWindowController.makeLinesFilter(_:)), "")
        add(filters, "Fonte arredondada…", #selector(MainWindowController.roundedFontFilter(_:)), "")
        add(filters, "Roughenizer…", #selector(roughenFilter(_:)), "")

        let view = submenu("Visualizar", in: mainMenu)
        alias(view, "Ampliar", #selector(zoomInAction(_:)), "=")
        add(view, "Ampliar", #selector(zoomInAction(_:)), "+")
        add(view, "Reduzir", #selector(zoomOutAction(_:)), "-")
        add(view, "Zoom para a camada ativa", #selector(zoomFitAction(_:)), "0")
        add(view, "Zoom para tamanho real", #selector(MainWindowController.actualSize(_:)), "0", [.command, .option])
        view.addItem(.separator())
        add(view, "Nova aba", #selector(newTextTab(_:)), "t")
        add(view, "Fechar aba", #selector(closeTabAction(_:)), "w", [.command, .shift])
        let navigation = submenu("Navegação", in: view)
        add(navigation, "Visualização de fonte", #selector(showFontViewAction(_:)), "1", [.command, .option])
        add(navigation, "Visualização de edição", #selector(showEditViewAction(_:)), "")
        let masters = submenu("Mestras", in: navigation)
        for n in 1...9 {
            add(masters, "Mestra \(n)", #selector(nextMasterByNumber(_:)), String(n)).tag = n
        }
        let tabsMenu = submenu("Abas", in: navigation)
        for n in 2...9 {
            add(tabsMenu, "Aba \(n)", #selector(showTabAction(_:)), String(n), [.command, .option]).tag = n
        }
        tabsMenu.addItem(.separator())
        add(tabsMenu, "Próxima aba", #selector(showNextTabAction(_:)), "\t", [.control])
        add(tabsMenu, "Aba anterior", #selector(showPreviousTabAction(_:)), "\t", [.control, .shift])
        add(tabsMenu, "Reabrir última aba fechada", #selector(reopenClosedTabAction(_:)), "w", [.command, .option, .shift])
        navigation.addItem(.separator())
        add(navigation, "Alternar grade/lista", #selector(toggleViewModeAction(_:)), "l", [.command, .option])
        let gridOrderMenu = submenu("Ordem da grade", in: navigation)
        for order in FontOverviewView.GridOrder.allCases {
            add(gridOrderMenu, order.title, #selector(MainWindowController.setGridOrderAction(_:)), "").tag = order.rawValue
        }
        add(navigation, "Restaurar ordem da lista", #selector(MainWindowController.resetListOrderAction(_:)), "")
        view.addItem(.separator())
        let nodes = submenu("Mostrar nós", in: view)
        add(nodes, "Nós", #selector(MainWindowController.toggleDisplayOption(_:)), "").tag = DisplayOption.nodes.rawValue
        add(nodes, "Alças de controle", #selector(MainWindowController.toggleDisplayOption(_:)), "").tag = DisplayOption.handles.rawValue
        add(view, "Mostrar métricas", #selector(toggleMetrics(_:)), "m", [.command, .shift])
        add(view, "Mostrar nomes de métricas", #selector(MainWindowController.toggleDisplayOption(_:)), "").tag = DisplayOption.metricNames.rawValue
        add(view, "Mostrar hints", #selector(toggleShowHintsAction(_:)), "")
        add(view, "Mostrar âncoras", #selector(MainWindowController.toggleDisplayOption(_:)), "").tag = DisplayOption.anchors.rawValue
        add(view, "Mostrar dados", #selector(MainWindowController.toggleDisplayOption(_:)), "i", [.command, .shift]).tag = DisplayOption.data.rawValue
        add(view, "Mostrar plano de fundo", #selector(toggleShowBackgroundAction(_:)), "b", [.command, .shift])
        add(view, "Mostrar imagem", #selector(MainWindowController.toggleReferenceImage(_:)), "")
        add(view, "Mostrar guias", #selector(MainWindowController.toggleDisplayOption(_:)), "l", [.command, .shift]).tag = DisplayOption.guides.rawValue
        add(view, "Mostrar linha de medida", #selector(MainWindowController.toggleDisplayOption(_:)), "l", [.command, .control]).tag = DisplayOption.measurement.rawValue
        add(view, "Mostrar anotações", #selector(MainWindowController.toggleDisplayOption(_:)), "").tag = DisplayOption.annotations.rawValue
        add(view, "Mostrar caixa de seleção", #selector(MainWindowController.toggleDisplayOption(_:)), "b", [.command, .option, .shift]).tag = DisplayOption.bounds.rawValue
        add(view, "Mostrar limites da camada", #selector(MainWindowController.toggleDisplayOption(_:)), "").tag = DisplayOption.layerBounds.rawValue
        add(view, "Preencher prévia", #selector(MainWindowController.toggleDisplayOption(_:)), "").tag = DisplayOption.previewFill.rawValue
        view.addItem(.separator())
        add(view, "Mostrar compatibilidade de mestras", #selector(MainWindowController.toggleDisplayOption(_:)), "n", [.command, .option, .control]).tag = DisplayOption.compatibility.rawValue
        add(view, "Mostrar pré-visualização pixel", #selector(MainWindowController.toggleDisplayOption(_:)), "").tag = DisplayOption.pixelPreview.rawValue
        add(view, "Mostrar membros do grupo", #selector(MainWindowController.toggleDisplayOption(_:)), "").tag = DisplayOption.groupMembers.rawValue
        add(view, "Mostrar distância entre dois pontos", #selector(MainWindowController.toggleDisplayOption(_:)), "").tag = DisplayOption.distance.rawValue
        add(view, "Mostrar espessura das hastes", #selector(MainWindowController.toggleDisplayOption(_:)), "s", [.control]).tag = DisplayOption.stemThickness.rawValue
        add(view, "Mostrar medidas no centro do glifo", #selector(MainWindowController.toggleDisplayOption(_:)), "").tag = DisplayOption.centerStems.rawValue
        view.addItem(.separator())
        add(view, "Mostrar/ocultar barra lateral", #selector(toggleSidebarAction(_:)), "s", [.command, .option])
        let paletteMenu = submenu("Paleta de cor", in: view)
        for n in 0..<8 { add(paletteMenu, "Paleta \(n + 1)", #selector(MainWindowController.showPaletteAction(_:)), "").tag = n }
        let toolsMenu = submenu("Ferramentas", in: view)
        func drawingTool(_ tool: EditorView.Tool) {
            add(toolsMenu, tool.presentation.title, #selector(MainWindowController.chooseDrawingTool(_:)), "").tag = tool.rawValue
        }
        add(toolsMenu, "Selecionar", #selector(selectToolAction(_:)), "v", [.command, .option])
        drawingTool(.allLayers)
        drawingTool(.lasso)
        add(toolsMenu, "Caneta", #selector(penToolAction(_:)), "p", [.command, .option])
        drawingTool(.eraser)
        add(toolsMenu, "Estilete", #selector(knifeToolAction(_:)), "x", [.command, .option])
        drawingTool(.pencil)
        drawingTool(.pixel)
        add(toolsMenu, "Retângulo", #selector(rectangleToolAction(_:)), "r", [.command, .option])
        add(toolsMenu, "Elipse", #selector(ellipseToolAction(_:)), "e", [.command, .option])
        add(toolsMenu, "Girar", #selector(rotateToolAction(_:)), "")
        add(toolsMenu, "Escalar", #selector(scaleToolAction(_:)), "")
        add(toolsMenu, "Texto", #selector(textToolAction(_:)), "t", [.command, .option])
        drawingTool(.annotation)
        add(toolsMenu, "Mover", #selector(handToolAction(_:)), "")
        add(toolsMenu, "Zoom", #selector(zoomToolAction(_:)), "z", [.command, .option])
        add(toolsMenu, "Medir", #selector(measureToolAction(_:)), "")
        drawingTool(.superTool)
        drawingTool(.instructor)
        view.addItem(.separator())
        add(view, "Entrar em Tela Cheia", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])

        let scripts = submenu("Script", in: mainMenu)
        add(scripts, "Executar último script", #selector(MainWindowController.repeatScript(_:)), "")
        add(scripts, "Abrir pasta de scripts", #selector(openScriptsFolder(_:)), "y", [.command, .shift])
        add(scripts, "Abrir pasta de plugins", #selector(openPluginsFolder(_:)), "")
        scriptsMenu = scripts
        scripts.delegate = controller

        let windows = submenu("Janela", in: mainMenu)
        add(windows, "Minimizar", #selector(NSWindow.performMiniaturize(_:)), "m")
        add(windows, "Zoom", #selector(NSWindow.performZoom(_:)), "")
        // AppKit supplies the alternate for Minimize All, and the tiling
        // commands (including Center) from macOS 15 onward.
        if #unavailable(macOS 15) {
            add(windows, "Centralizar", #selector(MainWindowController.centerWindow(_:)), "")
        }
        add(windows, "Trazer tudo para frente", #selector(NSApplication.arrangeInFront(_:)), "")
        windows.addItem(.separator())
        add(windows, "Informação do glifo…", #selector(glyphInfoAction(_:)), "i", [.command, .control])
        add(windows, "Painel de macros", #selector(showMacroWindow(_:)), "m", [.command, .option])
        add(windows, "Paleta", #selector(toggleInspectorAction(_:)), "")
        add(windows, "Kerning", #selector(showKerningSheet(_:)), "k", [.command, .option, .shift])
        add(windows, "Janela de início", #selector(showWelcome(_:)), "1", [.command, .shift])
        add(windows, "Painel de glifos", #selector(MainWindowController.showGlyphsPanel(_:)), "")
        add(windows, "Administrador de plugins…", #selector(showPluginManager(_:)), "")
        add(windows, "Painel de visualização", #selector(MainWindowController.showGlyphPreview(_:)), "")
        add(windows, "Visualização do texto", #selector(showTextPreview(_:)), "")
        NSApp.windowsMenu = windows

        let help = submenu("Ajuda", in: mainMenu)
        add(help, "Ajuda do \(ProductIdentity.name)", #selector(MainWindowController.showMenuHelp(_:)), "")
        add(help, "Copiar diagnósticos", #selector(MainWindowController.copyDiagnostics(_:)), "")
        add(help, "Registro de alterações", #selector(MainWindowController.showChanges(_:)), "")
        NSApp.helpMenu = help

        // Commands implemented only by the document controller must also
        // work while a floating panel or an auxiliary window has focus.
        for item in KeyboardShortcuts.items(in: mainMenu) where item.target == nil {
            guard let action = item.action, !responds(to: action), controller.responds(to: action) else { continue }
            item.target = controller
        }
        let bindings = ShortcutBindings(menu: mainMenu, preferences: preferences)
        shortcutBindings = bindings
        controller.editor.shortcutBindings = bindings
        controller.overview.shortcutBindings = bindings
        bindings.didApply = { [weak controller] in controller?.refreshShortcutHints() }
        controller.refreshShortcutHints()
        NSApp.mainMenu = mainMenu
    }

    private func alias(_ menu: NSMenu, _ title: String, _ action: Selector,
                       _ key: String, _ modifiers: NSEvent.ModifierFlags = [.command]) {
        let item = add(menu, title, action, key, modifiers)
        item.isHidden = true
        item.allowsKeyEquivalentWhenHidden = true
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector,
                     _ key: String, _ modifiers: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
        // AppKit also uses the case of the key equivalent to distinguish ⇧⌘R from ⌘R.
        let item = NSMenuItem(title: title, action: action, keyEquivalent: modifiers.contains(.shift) ? key.uppercased() : key)
        item.keyEquivalentModifierMask = modifiers
        menu.addItem(item)
        return item
    }
}
