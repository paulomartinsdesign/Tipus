import AppKit
import TipusCore

/// Scripts → Gerenciar plugins…: the installed plugin bundles, each with an
/// on/off switch, plus installing from a file and moving one to the Trash.
final class PluginManagerPanel: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    static let pluginsChanged = Notification.Name("TipusPluginsChanged")
    static let disabledKey = "DisabledPlugins"
    private static var shared: PluginManagerPanel?

    static var disabled: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: disabledKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: disabledKey) }
    }

    private let folder: URL
    private let panel: NSPanel
    private let table = NSTableView()
    private let removeButton = NSButton()
    private var plugins: [PluginInfo] = []

    static func show(folder: URL) {
        let manager = shared ?? PluginManagerPanel(folder: folder)
        shared = manager
        manager.reload()
        manager.panel.makeKeyAndOrderFront(nil)
    }

    private init(folder: URL) {
        self.folder = folder
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 360),
                        styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        super.init()
        panel.title = "Plugins"
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false

        for (id, title, width) in [("on", "Ativo", 48.0), ("name", "Nome", 160.0), ("kind", "Tipo", 72.0),
                                   ("version", "Versão", 60.0), ("summary", "Descrição", 240.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.allowsEmptySelection = true
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        let install = NSButton(title: "Instalar…", target: self, action: #selector(install(_:)))
        removeButton.title = "Mover para o Lixo"
        removeButton.bezelStyle = .rounded
        removeButton.target = self
        removeButton.action = #selector(remove(_:))
        let reveal = NSButton(title: "Mostrar pasta", target: self, action: #selector(reveal(_:)))
        let note = NSTextField(labelWithString: "Plugins desativados somem do menu Scripts.")
        note.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let buttons = NSStackView(views: [install, removeButton, reveal, NSView(), note])
        buttons.spacing = Tokens.space2
        let stack = NSStackView(views: [scroll, buttons])
        stack.orientation = .vertical
        stack.spacing = Tokens.space2
        stack.edgeInsets = NSEdgeInsets(top: Tokens.space3, left: Tokens.space3, bottom: Tokens.space3, right: Tokens.space3)
        panel.contentView = stack
        panel.center()
    }

    private func reload() {
        plugins = PluginLoader.installed(in: folder)
        table.reloadData()
        removeButton.isEnabled = table.selectedRow >= 0
    }

    func numberOfRows(in tableView: NSTableView) -> Int { plugins.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let plugin = plugins[row]
        switch tableColumn?.identifier.rawValue {
        case "on":
            let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggle(_:)))
            box.state = Self.disabled.contains(plugin.bundle.lastPathComponent) ? .off : .on
            box.tag = row
            return box
        case "name":
            return label(plugin.item.title, tooltip: [plugin.name, plugin.author].compactMap { $0 }.joined(separator: " — "))
        case "kind":
            switch plugin.item.kind {
            case .tool: return label("Ferramenta")
            case .reporter: return label("Desenho")
            case .filter: return label("Filtro")
            default: return label("Geral")
            }
        case "version":
            return label(plugin.version ?? "—")
        default:
            return label(plugin.summary ?? "", tooltip: plugin.summary)
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        removeButton.isEnabled = table.selectedRow >= 0
    }

    private func label(_ text: String, tooltip: String? = nil) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.lineBreakMode = .byTruncatingTail
        field.toolTip = tooltip
        return field
    }

    @objc private func toggle(_ sender: NSButton) {
        guard plugins.indices.contains(sender.tag) else { return }
        let name = plugins[sender.tag].bundle.lastPathComponent
        if sender.state == .on { Self.disabled.remove(name) } else { Self.disabled.insert(name) }
        NotificationCenter.default.post(name: Self.pluginsChanged, object: nil)
    }

    @objc private func install(_ sender: Any?) {
        let open = NSOpenPanel()
        open.message = "Escolha um ou mais plugins (.gsplugin)."
        open.canChooseDirectories = true
        open.canChooseFiles = false
        open.allowsMultipleSelection = true
        open.treatsFilePackagesAsDirectories = false
        guard open.runModal() == .OK else { return }
        var problems: [String] = []
        for url in open.urls {
            guard let plugin = PluginInfo(bundle: url) else {
                problems.append("Plugin inválido ou script fora do pacote: \(url.lastPathComponent)")
                continue
            }
            let alert = Self.installAlert(plugin, url: url)
            guard alert.runModal() == .alertSecondButtonReturn else { continue }
            do { try PluginLoader.install(url, into: folder) } catch { problems.append(error.localizedDescription) }
        }
        reload()
        NotificationCenter.default.post(name: Self.pluginsChanged, object: nil)
        if !problems.isEmpty {
            let alert = NSAlert()
            alert.messageText = "Alguns itens não foram instalados"
            alert.informativeText = problems.joined(separator: "\n")
            alert.beginSheetModal(for: panel)
        }
    }

    static func installAlert(_ plugin: PluginInfo, url: URL) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Confiar em “\(plugin.name)” e instalar?"
        alert.informativeText = "Autor declarado: \(plugin.author ?? "desconhecido")\nOrigem: \(url.path)\n\n"
            + "O plugin executa código Python com acesso aos seus arquivos e à rede. "
            + "Ele substituirá qualquer versão com o mesmo nome. Instale apenas se confiar na origem."
        alert.addButton(withTitle: "Cancelar")
        alert.addButton(withTitle: "Instalar")
        return alert
    }

    @objc private func remove(_ sender: Any?) {
        let row = table.selectedRow
        guard plugins.indices.contains(row) else { return }
        let plugin = plugins[row]
        NSWorkspace.shared.recycle([plugin.bundle]) { [weak self] _, error in
            DispatchQueue.main.async {
                if error == nil { Self.disabled.remove(plugin.bundle.lastPathComponent) }
                self?.reload()
                NotificationCenter.default.post(name: Self.pluginsChanged, object: nil)
            }
        }
    }

    @objc private func reveal(_ sender: Any?) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
}
