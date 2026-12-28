import AppKit

/// Capture only while this panel is recording. Command keys normally reach
/// the menu before keyDown. No global event monitor or accessibility access.
final class ShortcutWindow: NSPanel {
    var capture: ((NSEvent) -> Void)?
    var cancelCapture: (() -> Void)?

    // Holding the final key must not immediately repeat the command we just assigned.
    private var capturedCode: UInt16?
    private func handleRecording(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        if event.isARepeat { return capture != nil || capturedCode == event.keyCode }
        capturedCode = nil
        guard let capture else { return false }
        capturedCode = event.keyCode
        capture(event)
        return true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handleRecording(event) || super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyUp && capturedCode == event.keyCode { capturedCode = nil }
        if !handleRecording(event) { super.sendEvent(event) }
    }

    override func resignKey() {
        cancelCapture?()
        super.resignKey()
    }

    override func close() {
        cancelCapture?()
        super.close()
    }
}

final class ShortcutPanel: NSWindowController, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    typealias Row = KeyboardShortcuts.Row
    enum Scope: Int { case all, customized, menu, commands }

    private let bindings: ShortcutBindings
    private let search = NSSearchField()
    private let profiles = NSSegmentedControl(labels: ["Tipus", "Clássico"], trackingMode: .selectOne, target: nil, action: nil)
    private let scope = NSSegmentedControl(labels: ["Todos", "Personalizados", "Menu", "Comandos"], trackingMode: .selectOne, target: nil, action: nil)
    private let table = NSTableView()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let count = NSTextField(labelWithString: "")
    private let record = NSButton(title: "Gravar atalho", target: nil, action: nil)
    private let remove = NSButton(title: "Remover", target: nil, action: nil)
    private let restore = NSButton(title: "Restaurar", target: nil, action: nil)
    private let reset = NSButton(title: "Restaurar perfil…", target: nil, action: nil)
    private var all: [Row] = []
    private(set) var rows: [Row] = []
    private var displayed: [Row] = []
    private var sections: [String] = []
    private var collapsed: Set<String> = []
    private var recording: ShortcutBindings.Action?
    private var selected: ShortcutBindings.Action? {
        displayed.indices.contains(table.selectedRow) ? displayed[table.selectedRow].binding : nil
    }

    init(bindings: ShortcutBindings) {
        self.bindings = bindings
        let panel = ShortcutWindow(contentRect: NSRect(x: 0, y: 0, width: 724, height: 594),
                                   styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        super.init(window: panel)
        panel.title = "Atalhos de teclado"
        panel.minSize = NSSize(width: 640, height: 430)
        panel.isReleasedWhenClosed = false
        panel.center()
        panel.cancelCapture = { [weak self] in self?.stopRecording() }
        profiles.setToolTip("Padrão do Tipus. ⌘1–9 escolhe a mestra e ⌥⌘1–9 muda de aba.", forSegment: 0)
        profiles.setToolTip("Padrão histórico. ⌥⌘1–9 escolhe a mestra e ⌘1–9 muda de aba.", forSegment: 1)
        profiles.target = self
        profiles.action = #selector(changeProfile)
        scope.target = self
        scope.action = #selector(changeScope)
        scope.selectedSegment = Scope.all.rawValue
        search.placeholderString = "Buscar ação ou tecla, ex. Cmd+Shift+G"
        search.delegate = self
        search.sendsSearchStringImmediately = true
        search.widthAnchor.constraint(greaterThanOrEqualToConstant: 235).isActive = true
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        status.maximumNumberOfLines = 2
        count.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        count.textColor = .secondaryLabelColor
        func spacer() -> NSView {
            let view = NSView()
            view.setContentHuggingPriority(.defaultLow, for: .horizontal)
            return view
        }
        let top = NSStackView(views: [profiles, spacer(), search])
        let filterBar = NSStackView(views: [scope, spacer(), count])
        for button in [record, remove, restore, reset] { button.target = self }
        record.action = #selector(toggleRecording)
        remove.action = #selector(removeKey)
        restore.action = #selector(restoreKey)
        reset.action = #selector(confirmReset)
        let actions = NSStackView(views: [reset, spacer(), restore, remove, record])
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        for (id, title, width) in [("action", "Ação", 403), ("key", "Atalho", 236)] {
            let c = NSTableColumn(identifier: .init(id))
            c.title = title
            c.width = CGFloat(width)
            c.resizingMask = id == "action" ? [.autoresizingMask, .userResizingMask] : [.userResizingMask]
            table.addTableColumn(c)
        }
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 24
        table.style = .inset
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.doubleAction = #selector(toggleRecording)
        guard let view = panel.contentView else { return }
        for sub in [top, filterBar, scroll, status, actions] as [NSView] {
            view.addSubview(sub)
            sub.translatesAutoresizingMaskIntoConstraints = false
            sub.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16).isActive = true
            sub.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16).isActive = true
        }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: view.topAnchor, constant: 14),
            filterBar.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 10),
            scroll.topAnchor.constraint(equalTo: filterBar.bottomAnchor, constant: 10),
            status.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 6),
            status.heightAnchor.constraint(equalToConstant: 34),
            actions.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 4),
            actions.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12)
        ])
        panel.initialFirstResponder = search
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func changeProfile() {
        stopRecording()
        bindings.useProfile(classic: profiles.selectedSegment == 1)
        refresh()
    }

    @objc private func changeScope() { filter(search.stringValue) }
    func controlTextDidChange(_ obj: Notification) { filter(search.stringValue) }

    func refresh(keeping id: String? = nil) {
        profiles.selectedSegment = bindings.classic ? 1 : 0
        all = KeyboardShortcuts.rows(for: bindings)
        filter(search.stringValue)
        if let id { select(id: id) }
    }

    func select(id: String) {
        guard let i = displayed.firstIndex(where: { $0.binding?.id == id }) else { return }
        table.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
        table.scrollRowToVisible(i)
    }

    func filter(_ text: String, scope newScope: Scope? = nil) {
        stopRecording()
        if let newScope { scope.selectedSegment = newScope.rawValue }
        if search.stringValue != text { search.stringValue = text }
        let query = KeyboardShortcuts.query(text)
        rows = all.filter { row in
            switch Scope(rawValue: scope.selectedSegment) {
            case .customized: guard row.changed else { return false }
            case .menu: guard row.binding?.item != nil && row.section == row.binding?.section else { return false }
            case .commands: guard row.binding?.item == nil else { return false }
            default: break
            }
            return query.isEmpty || "\(row.section) \(row.action) \(row.key)".localizedStandardContains(query)
        }
        var seen = Set<String>()
        sections = rows.map(\.section).filter { seen.insert($0).inserted }
        count.stringValue = rows.count == 1 ? "1 item" : "\(rows.count) itens"
        rebuild()
        if !displayed.isEmpty { table.scrollRowToVisible(0) }
    }

    private func rebuild() {
        let grouped = Dictionary(grouping: rows, by: \.section)
        displayed.removeAll()
        for section in sections {
            displayed.append(Row(section, "", ""))
            if !collapsed.contains(section) || !search.stringValue.isEmpty {
                displayed += grouped[section] ?? []
            }
        }
        table.deselectAll(nil)
        table.reloadData()
        updateControls()
    }

    @objc private func toggleSection(_ sender: NSButton) {
        guard sections.indices.contains(sender.tag), search.stringValue.isEmpty else { return }
        collapsed.formSymmetricDifference([sections[sender.tag]])
        rebuild()
    }

    @objc func toggleRecording() {
        if recording != nil { return stopRecording() }
        guard let selected, let panel = window as? ShortcutWindow else { return }
        panel.makeFirstResponder(table)
        recording = selected
        panel.capture = { [weak self] event in self?.capture(event) }
        updateControls()
    }

    private func capture(_ event: NSEvent) {
        guard let action = recording else { return }
        let key = ShortcutKey(event)
        if key == ShortcutKey("\u{1b}") { return stopRecording() }
        guard key != .none else { return }
        commit(key, to: action)
    }

    private func stopRecording() {
        guard recording != nil else { return }
        recording = nil
        (window as? ShortcutWindow)?.capture = nil
        updateControls()
    }

    private func commit(_ key: ShortcutKey, to action: ShortcutBindings.Action) {
        if let error = bindings.set(key, for: action) {
            status.stringValue = error
            status.textColor = .systemRed
            return
        }
        stopRecording()
        refresh(keeping: action.id)
        status.stringValue = key == .none ? "Atalho removido de “\(action.title)”." : "\(key.label) salvo para “\(action.title)”."
    }

    @objc func removeKey() {
        if let selected { commit(.none, to: selected) }
    }

    @objc func restoreKey() {
        if let selected { commit(bindings.original(selected), to: selected) }
    }

    @objc private func confirmReset() {
        guard let window else { return }
        let alert = NSAlert()
        let profile = bindings.classic ? "Clássico" : "Tipus"
        alert.messageText = "Restaurar os atalhos de “\(profile)”?"
        alert.informativeText = "As alterações deste perfil serão apagadas. O outro perfil ficará intacto."
        alert.addButton(withTitle: "Restaurar")
        alert.addButton(withTitle: "Cancelar")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            self.bindings.reset()
            self.refresh()
        }
    }

    private func updateControls() {
        let active = recording != nil
        let action = selected
        record.title = active ? "Cancelar" : "Gravar atalho"
        record.isEnabled = active || action != nil
        reset.isEnabled = !active && !bindings.overrides.isEmpty
        restore.isEnabled = !active && action.map { bindings.overrides[$0.id] != nil } == true
        remove.isEnabled = !active && action.map { bindings.current($0) != .none } == true
        profiles.isEnabled = !active
        scope.isEnabled = !active
        search.isEnabled = !active
        status.textColor = .secondaryLabelColor
        if let recording {
            let hint = recording.item != nil || recording.adjustment != nil ? "Use ⌘ ou ⌃ com uma tecla, ou uma tecla de função." : "Pressione o novo atalho."
            status.stringValue = "“\(recording.title)” · \(hint) Esc cancela."
        } else if let action {
            let label = bindings.original(action).label
            status.stringValue = "“\(action.title)” · " + (label.isEmpty ? "Sem atalho padrão" : "Padrão do perfil \(label)")
        } else if rows.isEmpty {
            status.stringValue = "Nenhum resultado. Tente outro filtro ou termo de busca."
        } else if table.selectedRow >= 0 {
            status.stringValue = "Este gesto ou comando de texto é fixo."
        } else {
            status.stringValue = "Selecione uma ação e clique em Gravar atalho ou dê um duplo clique nela."
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { displayed.count }
    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { displayed[row].isHeader }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { !displayed[row].isHeader }

    func tableViewSelectionDidChange(_ notification: Notification) {
        stopRecording()
        updateControls()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard displayed.indices.contains(row) else { return nil }
        let entry = displayed[row]
        if entry.isHeader {
            let folded = collapsed.contains(entry.section) && search.stringValue.isEmpty
            let button = NSButton(title: (folded ? "▸  " : "▾  ") + entry.section, target: self, action: #selector(toggleSection(_:)))
            button.tag = sections.firstIndex(of: entry.section) ?? 0
            button.isBordered = false
            button.alignment = .left
            button.font = .systemFont(ofSize: 12, weight: .semibold)
            return button
        }
        guard let id = tableColumn?.identifier else { return nil }
        let field = tableView.makeView(withIdentifier: id, owner: self) as? NSTextField ?? NSTextField(labelWithString: "")
        field.identifier = id
        let isKey = id.rawValue == "key"
        field.stringValue = isKey ? (entry.key.isEmpty ? "—" : entry.key) : entry.action
        field.font = .systemFont(ofSize: 12, weight: isKey ? .medium : .regular)
        field.textColor = entry.changed ? .controlAccentColor : entry.binding == nil ? .secondaryLabelColor : .labelColor
        field.lineBreakMode = .byTruncatingTail
        field.toolTip = field.stringValue
        return field
    }
}
