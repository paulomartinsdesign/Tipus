import AppKit
import TipusCore

/// Keep the document sheet open until the worker has cleaned up its files.
final class ExportProgressPanel: NSPanel {
    let control = ExportControl()
    private let status = NSTextField(labelWithString: "Exportando fontes…")
    private let button = NSButton(title: "Cancelar", target: nil, action: nil)

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 360, height: 108),
                   styleMask: [.titled], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        status.font = .boldSystemFont(ofSize: 13)
        status.frame = NSRect(x: 20, y: 72, width: 320, height: 18)
        let indicator = NSProgressIndicator(frame: NSRect(x: 20, y: 50, width: 320, height: 16))
        indicator.style = .bar
        indicator.isIndeterminate = true
        indicator.startAnimation(nil)
        button.frame = NSRect(x: 234, y: 10, width: 112, height: 32)
        button.target = self
        button.action = #selector(cancelOperation(_:))
        button.keyEquivalent = "\u{1b}"
        contentView?.addSubview(status)
        contentView?.addSubview(indicator)
        contentView?.addSubview(button)
    }

    override func cancelOperation(_ sender: Any?) {
        guard button.isEnabled else { return }
        button.isEnabled = false
        status.stringValue = control.cancel() ? "Cancelando exportação…" : "Finalizando exportação…"
    }
}

extension ExportSettings {
    static let preferencesKey = "ExportSettings"

    /// Share the selected font compiler with preview and feature validation.
    /// Earlier versions kept the format and Python under their own keys.
    static func saved(in defaults: UserDefaults = .standard) -> ExportSettings {
        if let stored = defaults.dictionary(forKey: preferencesKey) as? [String: String] {
            return ExportSettings(stored: stored)
        }
        return ExportSettings(stored: ["format": defaults.string(forKey: "ExportFormat") ?? "ttf",
                                       "python": defaults.string(forKey: "FontmakePythonPath") ?? ""])
    }
}

extension MainWindowController {
    /// Export, in two steps as in Glyphs: a sheet with the settings (format,
    /// backend, Python, optional fixed destination), then the folder when no
    /// fixed destination is set. The export runs in the background.
    @objc func exportFont(_ sender: Any?) {
        guard let window else { return }
        let saved = ExportSettings.saved()

        let formatPopup = NSPopUpButton()
        for format in ExportFormat.allCases { formatPopup.addItem(withTitle: format.title) }
        formatPopup.selectItem(at: ExportFormat.allCases.firstIndex(of: saved.format) ?? 0)
        let backends: [ExportBackend?] = [nil, .fontmake, .native]
        let backendPopup = NSPopUpButton()
        backendPopup.addItems(withTitles: ["Automático (nativo para TTF com instruções manuais)", "fontmake", "Nativo (TTF e OTF estáticos)"])
        backendPopup.selectItem(at: backends.firstIndex(of: saved.backend) ?? 0)
        let pythonField = NSTextField(string: saved.python ?? "")
        pythonField.placeholderString = "Detecção automática"
        pythonField.cell?.lineBreakMode = .byTruncatingMiddle
        pythonField.toolTip = "Use o Python com fontTools para recursos OpenType e com fontmake para fontes variáveis."
        let choosePython = ClosureTarget { [weak pythonField] in
            let panel = NSOpenPanel()
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            panel.showsHiddenFiles = true
            // Keep the virtual environment path even when its Python is a symlink.
            panel.resolvesAliases = false
            panel.message = "Escolha o executável do Python 3. Em um ambiente virtual, procure na pasta bin."
            panel.prompt = "Usar Python"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            guard FileManager.default.isExecutableFile(atPath: url.path) else {
                let error = NSAlert()
                error.messageText = "O arquivo escolhido não é executável."
                error.informativeText = "Selecione o executável do Python 3."
                error.runModal()
                return
            }
            pythonField?.stringValue = url.path
        }
        let pythonButton = NSButton(title: "Escolher…", target: choosePython, action: #selector(ClosureTarget.run(_:)))
        pythonButton.setAccessibilityLabel("Escolher Python")
        let pythonRow = NSStackView(views: [pythonField, pythonButton])
        pythonRow.spacing = Tokens.space2
        pythonRow.widthAnchor.constraint(equalToConstant: 320).isActive = true
        let fixed = NSButton(checkboxWithTitle: "Destino fixo:", target: nil, action: nil)
        fixed.state = saved.destination == nil ? .off : .on
        let pathLabel = NSTextField(labelWithString: saved.destination?.path ?? "nenhuma pasta escolhida")
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.widthAnchor.constraint(equalToConstant: 220).isActive = true
        var destination = saved.destination
        let choose = ClosureTarget { [weak pathLabel, weak fixed] in
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.prompt = "Escolher"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            destination = url
            pathLabel?.stringValue = url.path
            fixed?.state = .on
        }
        let chooseButton = NSButton(title: "Escolher…", target: choose, action: #selector(ClosureTarget.run(_:)))
        let destinationRow = NSStackView(views: [pathLabel, chooseButton])
        destinationRow.spacing = Tokens.space2
        let flavorChecks = WebFlavor.allCases.map { flavor -> NSButton in
            let check = NSButton(checkboxWithTitle: flavor.title, target: nil, action: nil)
            check.state = saved.flavors.contains(flavor) ? .on : .off
            if flavor == .woff2 { check.toolTip = "WOFF2 usa fontTools com o módulo brotli no Python escolhido." }
            if flavor == .eot { check.toolTip = "Embedded OpenType, para versões antigas do Internet Explorer." }
            return check
        }
        let flavorRow = NSStackView(views: flavorChecks)
        flavorRow.spacing = Tokens.space3
        let overlapCheck = NSButton(checkboxWithTitle: "Remover sobreposição", target: nil, action: nil)
        overlapCheck.state = saved.options.removeOverlap ? .on : .off
        let autohintCheck = NSButton(checkboxWithTitle: "Autohint (ttfautohint)", target: nil, action: nil)
        autohintCheck.state = saved.options.autohint ? .on : .off
        autohintCheck.toolTip = "TrueType: roda o ttfautohint (módulo ttfautohint-py no Python escolhido)."
        let optionsRow = NSStackView(views: [overlapCheck, autohintCheck])
        optionsRow.spacing = Tokens.space3

        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Formato:"), formatPopup],
            [NSTextField(labelWithString: "Backend:"), backendPopup],
            [NSTextField(labelWithString: "Arquivos:"), flavorRow],
            [NSTextField(labelWithString: "Opções:"), optionsRow],
            [NSTextField(labelWithString: "Python 3:"), pythonRow],
            [fixed, destinationRow],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowSpacing = 8
        grid.frame = NSRect(origin: .zero, size: grid.fittingSize)

        let alert = NSAlert()
        alert.messageText = "Exportar fontes"
        alert.informativeText = "Sem destino fixo, a pasta é pedida a seguir. Instâncias ativas viram uma fonte cada; "
            + "sem instâncias, um arquivo por master."
        alert.accessoryView = grid
        alert.addButton(withTitle: "Próximo")
        alert.addButton(withTitle: "Cancelar")
        alert.beginSheetModal(for: window) { [weak self] response in
            withExtendedLifetime((choose, choosePython)) {}
            guard response == .alertFirstButtonReturn, let self else { return }
            let python = pythonField.stringValue.trimmingCharacters(in: .whitespaces)
            let settings = ExportSettings(format: ExportFormat.allCases[max(0, formatPopup.indexOfSelectedItem)],
                                          backend: backends[max(0, backendPopup.indexOfSelectedItem)],
                                          python: python.isEmpty ? nil : python,
                                          destination: fixed.state == .on ? destination : nil,
                                          flavors: Set(zip(WebFlavor.allCases, flavorChecks)
                                                        .filter { $0.1.state == .on }.map(\.0)),
                                          options: ExportOptions(removeOverlap: overlapCheck.state == .on,
                                                                 autohint: autohintCheck.state == .on))
            UserDefaults.standard.set(settings.stored, forKey: ExportSettings.preferencesKey)
            if let problem = settings.problem { return self.showError(problem) }
            if let folder = settings.destination {
                self.runExport(settings, to: folder)
            } else {
                self.askExportFolder(settings)
            }
        }
    }

    private func askExportFolder(_ settings: ExportSettings) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Exportar"
        panel.message = "Escolha a pasta para as fontes exportadas (\(settings.format.title))."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let folder = panel.url else { return }
            self?.runExport(settings, to: folder)
        }
    }

    private func runExport(_ settings: ExportSettings, to folder: URL, allowIncomplete: Bool = false) {
        guard let window else { return }
        let font = session.font
        let savedFile = fileURL, original = legacySourceURL
        let modified = session.hasUnsavedChanges
        let progress = ExportProgressPanel()
        let control = progress.control
        window.beginSheet(progress)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let outcome = Result {
                try FontExport.export(font: font, savedFile: savedFile, isModified: modified,
                                      format: settings.format, to: folder, python: settings.python,
                                      backend: settings.backend, flavors: settings.flavors,
                                      options: settings.options, allowIncomplete: allowIncomplete, protecting: original,
                                      control: control)
            }
            DispatchQueue.main.async {
                window.endSheet(progress)
                guard let self else { return }
                self.updateChrome()
                switch outcome {
                case .success(let result): self.showExportResult(result)
                case .failure(ExportInterruption.cancelled): return
                case .failure(let error as FontExportError) where !allowIncomplete:
                    guard case .incompleteFeatures = error else {
                        return self.showError("Falha ao exportar a fonte:\n\(error.localizedDescription)")
                    }
                    let alert = NSAlert()
                    alert.alertStyle = .warning
                    alert.messageText = "Exportar sem todos os recursos OpenType?"
                    alert.informativeText = error.localizedDescription
                    alert.addButton(withTitle: "Cancelar")
                    alert.addButton(withTitle: "Exportar mesmo assim")
                    guard alert.runModal() == .alertSecondButtonReturn else { return }
                    guard self.session.font == font, self.fileURL == savedFile else {
                        return self.showError("O documento mudou durante a exportação. Exporte novamente para usar as alterações atuais.")
                    }
                    self.runExport(settings, to: folder, allowIncomplete: true)
                case .failure(let error): self.showError("Falha ao exportar a fonte:\n\(error.localizedDescription)")
                }
            }
        }
    }

    private func showExportResult(_ result: ExportResult) {
        let alert = NSAlert()
        alert.messageText = result.files.count == 1 ? "1 arquivo de fonte exportado" : "\(result.files.count) arquivos de fonte exportados"
        let backend = result.backend == .fontmake ? "fontmake" : "exportador nativo"
        let names = result.files.map(\.lastPathComponent).joined(separator: "\n")
        alert.informativeText = ([names, "Backend: \(backend)."] + result.notes).joined(separator: "\n\n")
        alert.addButton(withTitle: "Mostrar no Finder")
        alert.addButton(withTitle: "OK")
        let reveal = { (response: NSApplication.ModalResponse) in
            if response == .alertFirstButtonReturn {
                NSWorkspace.shared.activateFileViewerSelecting(result.files)
            }
        }
        if let window {
            alert.beginSheetModal(for: window, completionHandler: reveal)
        } else {
            reveal(alert.runModal())
        }
    }
}
