import AppKit
import TipusCore

/// Used both as the second page of the welcome window and as a document sheet.
final class ProjectChooser: LaunchPage, NSSearchFieldDelegate {
    private static let selectionKey = "NewProjectGlyphSets"
    private let preferences: UserDefaults
    var onCreate: ((FontDocument) -> Bool)?
    let search = NSSearchField()
    let prepare = NSSwitch()
    let nameField = NSTextField(string: "Nova Fonte")
    let upmField = NSTextField(string: "1000")
    private let details = NSButton()
    private let form = FlippedView()
    private let options = NSScrollView()
    private let choices = FlippedView()
    private let countLabel = UI.label("", size: 11, color: .secondaryLabelColor)
    private let scripts = ProjectScript.catalog
    private var tiles: [LaunchTile] = []
    private var selection: Set<String>
    private var editingGroup: String?
    private var query: String { search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
    var chosen: [GlyphSet] {
        prepare.state == .on ? GlyphSets.all.filter { selection.contains($0.id) } : []
    }

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        let saved = preferences.stringArray(forKey: Self.selectionKey) ?? []
        selection = Set(saved).intersection(GlyphSets.all.map(\.id))
        super.init()
        for (index, script) in scripts.enumerated() {
            let tile = LaunchTile(script.title, artwork: .script(script.mark), target: self, action: #selector(toggleScript(_:)))
            tile.tag = index
            tile.outline = script.outline()
            tile.toolTip = script.sets.count == 1 ? script.sets[0].title : "\(script.title) · \(script.sets.count) conjuntos"
            tiles.append(tile)
        }
        buildSidebar()
        filterGallery()
        refreshOptions()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func buildSidebar() {
        search.placeholderString = "Buscar"
        search.setAccessibilityLabel("Buscar escrita ou conjunto de caracteres")
        search.delegate = self
        search.frame = NSRect(x: 20, y: 11, width: 230, height: 23)
        sidebar.addSubview(search)
        let rule = NSBox(frame: NSRect(x: 0, y: 40, width: 270, height: 2))
        rule.boxType = .separator
        sidebar.addSubview(rule)
        prepare.sizeToFit()
        prepare.setFrameOrigin(NSPoint(x: 20, y: (64 - prepare.bounds.height / 2).rounded()))
        prepare.state = selection.isEmpty ? .off : .on
        prepare.target = self
        prepare.action = #selector(togglePrepare)
        prepare.setAccessibilityLabel("Preparar glifos")
        sidebar.addSubview(prepare)
        let label = UI.label("Preparar glifos para", size: 13, weight: .medium)
        label.frame = NSRect(x: prepare.frame.maxX + 9, y: 55, width: 165, height: 19)
        sidebar.addSubview(label)

        options.drawsBackground = false
        options.hasVerticalScroller = true
        options.autohidesScrollers = true
        options.automaticallyAdjustsContentInsets = false
        options.documentView = choices
        sidebar.addSubview(options)
        sidebar.addSubview(countLabel)

        details.isBordered = false
        details.imagePosition = .imageLeading
        details.title = "Dados da fonte"
        details.font = .systemFont(ofSize: 12, weight: .medium)
        details.target = self
        details.action = #selector(toggleDetails)
        sidebar.addSubview(details)
        sidebar.addSubview(form)
        for (i, field) in [nameField, upmField].enumerated() {
            let caption = i == 0 ? "Família" : "Unidades por em"
            let text = UI.label(caption, size: 11)
            text.frame = NSRect(x: 0, y: CGFloat(i * 30 + 3), width: 102, height: 18)
            form.addSubview(text)
            field.font = .systemFont(ofSize: 12)
            field.frame = NSRect(x: 104, y: CGFloat(i * 30), width: 126, height: 22)
            field.setAccessibilityLabel(caption)
            form.addSubview(field)
        }
        form.isHidden = true
        layoutOptions()
        let cancel = NSButton(title: "Cancelar", target: self, action: #selector(dismiss))
        cancel.keyEquivalent = "\u{1b}"
        cancel.frame = NSRect(x: 60, y: 476, width: 80, height: 30)
        sidebar.addSubview(cancel)
        let create = NSButton(title: "Criar projeto", target: self, action: #selector(create))
        create.keyEquivalent = "\r"
        create.frame = NSRect(x: 150, y: 476, width: 102, height: 30)
        sidebar.addSubview(create)
    }

    @objc private func toggleDetails() {
        form.isHidden.toggle()
        layoutOptions()
        if !form.isHidden { window?.makeFirstResponder(nameField) }
    }

    private func layoutOptions() {
        let y: CGFloat = form.isHidden ? 440 : 375
        details.image = UI.symbol(form.isHidden ? "chevron.right" : "chevron.down", size: 10, weight: .semibold)
        details.setAccessibilityExpanded(!form.isHidden)
        details.frame = NSRect(x: 14, y: y, width: 118, height: 24)
        form.frame = NSRect(x: 20, y: y + 31, width: 230, height: 56)
        countLabel.frame = NSRect(x: 132, y: y + 4, width: 118, height: 18)
        countLabel.alignment = .right
        options.frame = NSRect(x: 18, y: 88, width: 247, height: y - 94)
    }

    func controlTextDidChange(_ notification: Notification) { filterGallery() }

    private func filterGallery() {
        let matches = tiles.filter { scripts[$0.tag].matches(query) }
        arrange(matches, columns: 4, pitch: NSSize(width: 156, height: 110), inset: NSPoint(x: 10, y: 22))
        if matches.isEmpty {
            let empty = UI.label("Nenhuma escrita encontrada.", size: 14, color: .secondaryLabelColor)
            empty.alignment = .center
            empty.frame = NSRect(x: 0, y: 245, width: grid.bounds.width, height: 24)
            grid.addSubview(empty)
        }
    }

    @objc private func togglePrepare() { refreshOptions() }

    @objc private func toggleScript(_ sender: LaunchTile) {
        let script = scripts[sender.tag]
        editingGroup = nil
        if sender.selected {
            selection.subtract(script.sets.map(\.id))
        } else if selection.isDisjoint(with: script.sets.map(\.id)) {
            selection.insert(script.initialSet(for: query).id)
        }
        prepare.state = selection.isEmpty ? .off : .on
        refreshOptions(reveal: sender.selected ? nil : script.id)
    }

    @objc private func toggleSet(_ sender: NSButton) {
        let set = GlyphSets.all[sender.tag]
        editingGroup = String(set.id.prefix { $0 != "-" })
        if sender.state == .on { selection.insert(set.id) } else { selection.remove(set.id) }
        refreshOptions()
    }

    /// Filtering affects only the gallery. Keep all active repertoires visible
    /// in the sidebar, including those outside the current search.
    private func refreshOptions(reveal: String? = nil) {
        let enabled = prepare.state == .on
        let previous = options.contentView.bounds.origin
        var destination: CGFloat?
        choices.subviews.forEach { $0.removeFromSuperview() }
        var y: CGFloat = 0
        for tile in tiles {
            let script = scripts[tile.tag]
            tile.selected = enabled && !selection.isDisjoint(with: script.sets.map(\.id))
            guard tile.selected || (enabled && editingGroup == script.id && script.sets.count > 1) else { continue }
            if script.id == reveal { destination = y }
            if script.sets.count > 1 {
                let heading = UI.label(script.title, size: 12, weight: .semibold)
                heading.frame = NSRect(x: 1, y: y, width: 224, height: 19)
                choices.addSubview(heading)
                y += 22
            }
            for set in script.sets {
                let text = script.sets.count > 1 ? (set.title.components(separatedBy: " · ").last ?? set.title) : set.title
                let box = NSButton(checkboxWithTitle: text, target: self, action: #selector(toggleSet(_:)))
                box.state = selection.contains(set.id) ? .on : .off
                box.font = .systemFont(ofSize: 12)
                box.cell?.lineBreakMode = .byTruncatingTail
                box.tag = GlyphSets.all.firstIndex { $0.id == set.id }!
                box.toolTip = "\(set.title) · \(set.glyphCount) glifos"
                box.setAccessibilityLabel(set.title)
                box.frame = NSRect(x: 1, y: y, width: 186, height: 20)
                choices.addSubview(box)
                let number = UI.label(String(set.glyphCount), size: 11, color: .secondaryLabelColor)
                number.alignment = .right
                number.frame = NSRect(x: 188, y: y + 2, width: 40, height: 17)
                choices.addSubview(number)
                y += 23
            }
            y += 6
        }
        if enabled && y == 0 {
            let hint = UI.label("Selecione uma escrita na grade.", size: 12, color: .secondaryLabelColor)
            hint.frame = NSRect(x: 0, y: 2, width: 229, height: 22)
            choices.addSubview(hint)
            y = 26
        }
        choices.frame = NSRect(x: 0, y: 0, width: 230, height: y)
        let top = min(destination ?? previous.y, max(0, y - options.contentSize.height))
        options.contentView.scroll(to: NSPoint(x: 0, y: top))
        options.reflectScrolledClipView(options.contentView)
        let count = GlyphSets.glyphCount(for: chosen)
        countLabel.stringValue = count == 1 ? "1 glifo" : "\(count) glifos"
        countLabel.isHidden = !enabled
    }

    @objc func create() {
        let upm = min(max(Int(upmField.stringValue) ?? 1000, 16), 16384)
        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let sets = chosen
        let font = FontDocument.newProject(familyName: name.isEmpty ? "Nova Fonte" : name, unitsPerEm: upm, sets: sets)
        if onCreate?(font) == true {
            preferences.set(sets.map(\.id), forKey: Self.selectionKey)
        }
    }
}

final class NewProjectSheet: NSWindowController {
    var onCreate: ((FontDocument) -> Bool)?

    init(chooseSets: Bool = false) {
        let project = ProjectChooser()
        let window = LaunchWindow(page: project)
        window.title = "Novo projeto"
        super.init(window: window)
        if chooseSets { window.initialFirstResponder = project.search }
        project.onDismiss = { [weak window] in
            guard let window else { return }
            window.sheetParent?.endSheet(window, returnCode: .cancel)
        }
        project.onCreate = { [weak self] font in
            guard let self, let window = self.window, self.onCreate?(font) == true else { return false }
            window.sheetParent?.endSheet(window, returnCode: .OK)
            return true
        }
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// Recently opened or saved fonts, newest first.
enum RecentFiles {
    private static let key = "RecentFiles"

    static var urls: [URL] {
        (UserDefaults.standard.stringArray(forKey: key) ?? [])
            .filter { FileManager.default.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: key) }

    static func add(_ url: URL) {
        var paths = UserDefaults.standard.stringArray(forKey: key) ?? []
        paths.removeAll { $0 == url.path }
        paths.insert(url.path, at: 0)
        UserDefaults.standard.set(Array(paths.prefix(12)), forKey: key)
    }
}
