import AppKit
import TipusCore

/// The launch window is also available from the Window menu while editing.
final class WelcomeWindowController: NSWindowController, NSWindowDelegate {
    static let showAtLaunchKey = "ShowWelcomeAtLaunch"
    static var showsAtLaunch: Bool {
        UserDefaults.standard.object(forKey: showAtLaunchKey) as? Bool ?? true
    }

    var onNewFont: ((FontDocument) -> Void)?
    var onOpenURL: ((URL) -> Bool)?
    var canReplaceFont: (() -> Bool)?
    var onClose: (() -> Void)?
    private let home = LaunchPage()
    private var recents: [URL] = []
    private let previews = OperationQueue()

    init() {
        let window = LaunchWindow(page: home)
        window.title = "Janela de início"
        super.init(window: window)
        window.delegate = self
        home.onDismiss = { [weak self] in self?.close() }
        previews.maxConcurrentOperationCount = 1
        previews.qualityOfService = .utility
        reloadRecents()
        buildSidebar(in: home.sidebar)
    }

    required init?(coder: NSCoder) { fatalError() }

    func reloadRecents() {
        previews.cancelAllOperations()
        recents = RecentFiles.urls
        var tiles = [LaunchTile("Novo documento", artwork: .newDocument, target: self, action: #selector(newProject))]
        let dates = DateFormatter()
        dates.locale = Locale(identifier: "pt_BR")
        dates.dateStyle = .short
        dates.timeStyle = .medium
        dates.doesRelativeDateFormatting = true
        for (index, url) in recents.enumerated() {
            let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            let button = LaunchTile(url.lastPathComponent, subtitle: modified.map(dates.string(from:)), artwork: .recent,
                                    target: self, action: #selector(openRecent(_:)))
            button.tag = index
            button.toolTip = url.path
            let menu = NSMenu()
            let reveal = menu.addItem(withTitle: "Mostrar no Finder", action: #selector(revealDocument(_:)), keyEquivalent: "")
            reveal.target = self
            reveal.representedObject = url
            button.menu = menu
            tiles.append(button)
            loadPreview(for: url, into: button)
        }
        home.arrange(tiles, columns: 3, pitch: NSSize(width: 206, height: 158), inset: NSPoint(x: 9, y: 19))
    }

    func windowWillClose(_ notification: Notification) {
        previews.cancelAllOperations()
        onClose?()
    }

    private func loadPreview(for url: URL, into button: LaunchTile) {
        previews.addOperation { [weak button] in
            guard let font = try? FontFile.read(url: url),
                  let outline = FontPreview.recentDocumentPath(font) else { return }
            DispatchQueue.main.async { [weak button] in button?.outline = outline }
        }
    }

    private func buildSidebar(in sidebar: NSView) {
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        let name = UI.label("Bem-vindo ao \(ProductIdentity.name)", size: 16, weight: .light)
        let version = ProductIdentity.version
        let branding = NSStackView(views: [icon, name, UI.label("Versão " + version, size: 13, color: .secondaryLabelColor)])
        branding.orientation = .vertical
        branding.spacing = 7
        branding.setCustomSpacing(15, after: icon)
        let show = NSButton(checkboxWithTitle: "Mostrar janela ao iniciar", target: self, action: #selector(toggleShowAtLaunch(_:)))
        show.state = Self.showsAtLaunch ? .on : .off
        let actions = NSStackView()
        actions.orientation = .vertical
        actions.alignment = .leading
        actions.spacing = 12
        for (title, action) in [("Abrir arquivo…", #selector(open)), ("Fonte de exemplo", #selector(sample)),
                                ("Primeiros passos", #selector(help))] {
            let button = NSButton(title: title, target: self, action: action)
            button.isBordered = false
            button.font = .systemFont(ofSize: 13)
            button.contentTintColor = .secondaryLabelColor
            actions.addArrangedSubview(button)
        }
        actions.addArrangedSubview(show)
        actions.setCustomSpacing(16, after: actions.arrangedSubviews[2])
        for stack in [branding, actions] {
            stack.translatesAutoresizingMaskIntoConstraints = false
            sidebar.addSubview(stack)
        }
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 126), icon.heightAnchor.constraint(equalToConstant: 126),
            branding.centerXAnchor.constraint(equalTo: sidebar.centerXAnchor),
            branding.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 52),
            actions.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 22),
            actions.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -20),
        ])
    }

    @objc private func newProject() { showProject() }

    func showProject(chooseSets: Bool = false) {
        guard let window, window.attachedSheet == nil else { return }
        if let project = window.contentView as? ProjectChooser {
            window.makeFirstResponder(project.search)
            return
        }
        let project = ProjectChooser()
        project.onCreate = { [weak self] font in self?.useFont(font) ?? false }
        project.onDismiss = { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(nil)
            window.contentView = self.home
            window.title = "Janela de início"
        }
        window.contentView = project
        window.title = "Novo projeto"
        if chooseSets { window.makeFirstResponder(project.search) }
    }

    @discardableResult
    private func useFont(_ font: FontDocument) -> Bool {
        guard canReplaceFont?() == true, let onNewFont else { return false }
        onNewFont(font)
        close()
        return true
    }

    @objc private func sample() { useFont(SampleFont.make()) }

    @objc func open() {
        guard let window, window.attachedSheet == nil else { return }
        let panel = MainWindowController.fontOpenPanel()
        panel.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, let url = panel.url else { return }
            self?.openFile(url)
        }
    }

    @objc private func revealDocument(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func openRecent(_ sender: NSButton) {
        guard recents.indices.contains(sender.tag) else { return }
        openFile(recents[sender.tag])
    }

    private func openFile(_ url: URL) {
        guard canReplaceFont?() == true, onOpenURL?(url) == true else { return }
        close()
    }

    @objc private func help() {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "Primeiros passos no \(ProductIdentity.name)"
        alert.informativeText = "Em Novo documento, escolha as escritas que deseja preparar ou clique direto em Criar projeto para começar só com o espaço. Em Dados da fonte você ajusta a família e as unidades por em.\n\nAbra um glifo com dois cliques na grade. Use a caneta (P) para desenhar e a seleção (V) para mover os nós.\n\nSalve o projeto com ⌘S. Para gerar uma fonte, escolha Arquivo → Exportar fonte… (⌘E)."
        alert.addButton(withTitle: "Concluído")
        alert.beginSheetModal(for: window)
    }

    @objc private func toggleShowAtLaunch(_ sender: NSButton) {
        UserDefaults.standard.set(sender.state == .on, forKey: Self.showAtLaunchKey)
    }
}

extension MainWindowController {
    var activeWelcome: WelcomeWindowController? {
        guard let welcomeController, welcomeController.window?.isVisible == true,
              window?.isVisible != true || welcomeController.window?.isKeyWindow == true else { return nil }
        return welcomeController
    }

    func dismissWelcome() {
        welcomeController?.close()
    }

    func mayReplaceDocument() -> Bool {
        guard session.hasUnsavedChanges else { return true }
        let alert = NSAlert()
        alert.messageText = "Descartar as alterações na fonte aberta?"
        alert.informativeText = "A fonte atual será substituída na janela de edição."
        alert.addButton(withTitle: "Cancelar")
        alert.addButton(withTitle: "Descartar alterações")
        return alert.runModal() == .alertSecondButtonReturn
    }

    @objc func showWelcome(_ sender: Any?) {
        if let window = welcomeController?.window, window.isVisible {
            welcomeController?.reloadRecents()
            window.makeKeyAndOrderFront(nil)
            return
        }
        let controller = WelcomeWindowController()
        controller.canReplaceFont = { [weak self] in self?.mayReplaceDocument() ?? false }
        controller.onNewFont = { [weak self] font in
            self?.show(font: font, url: nil)
            self?.window?.makeKeyAndOrderFront(nil)
        }
        controller.onOpenURL = { [weak self, weak controller] url in
            guard let self, self.open(url: url, errorWindow: controller?.window) else { return false }
            self.window?.makeKeyAndOrderFront(nil)
            return true
        }
        controller.onClose = { [weak self] in self?.welcomeController = nil }
        welcomeController = controller
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }
}
