import AppKit
import UniformTypeIdentifiers
import TipusCore

extension MainWindowController {
    // A font owns the edit tabs. A single save writes all of them.
    @objc func saveAllDocuments(_ sender: Any?) { saveDocument(sender) }

    @objc func revertDocument(_ sender: Any?) {
        guard session.hasUnsavedChanges else { return }
        let alert = NSAlert()
        alert.messageText = "Reverter as alterações desta fonte?"
        alert.informativeText = "A fonte voltará ao estado da última abertura ou gravação. Você poderá desfazer esta operação."
        alert.addButton(withTitle: "Cancelar")
        alert.addButton(withTitle: "Reverter")
        if alert.runModal() == .alertSecondButtonReturn { session.revertChanges() }
    }

    @objc func pageSetup(_ sender: Any?) {
        let settings = NSPrintInfo.shared.copy() as! NSPrintInfo
        if NSPageLayout().runModal(with: settings) == NSApplication.ModalResponse.OK.rawValue { NSPrintInfo.shared = settings }
    }

    @objc func importFontCopy(_ sender: Any?) {
        guard let window else { return }
        let panel = Self.fontOpenPanel()
        panel.prompt = "Importar"
        panel.message = "Importar uma cópia sem título. " + Self.importNote
        panel.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, let self, let url = panel.url else { return }
            do {
                let font = try FontFile.read(url: url)
                try font.checkWritable()
                guard self.mayReplaceDocument() else { return }
                self.show(font: font, url: nil)
                self.editor.imageDocumentURL = url
                self.legacySourceURL = url
                self.updateChrome()
            } catch { self.showError(error.localizedDescription) }
        }
    }

    @objc func importGlyphNames(_ sender: Any?) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.message = "Lista de nomes em UTF-8, separados por espaços ou quebras de linha."
        panel.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, let self, let url = panel.url else { return }
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return self.showError("Selecione uma lista de glifos em UTF-8.")
            }
            let sheet = GenerateGlyphsSheet()
            guard let editor = sheet.window else { return }
            sheet.input.string = text
            sheet.input.didChangeText()
            window.beginSheet(editor) { [weak self, sheet] response in
                if response == .OK { self?.generateGlyphs(sheet.input.string) }
            }
        }
    }

    @objc func addImage(_ sender: Any?) {
        guard let window, !session.editingBackground, session.currentLayer != nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .pdf, .heic]
        panel.message = "A imagem será vinculada à camada atual. Mantenha o arquivo junto da fonte."
        panel.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, let self, let url = panel.url else { return }
            guard NSImage(contentsOf: url)?.isValid == true else { return self.showError("Imagem inválida.") }
            self.linkImage(url)
        }
    }

    func linkImage(_ url: URL) {
        guard !session.editingBackground, session.currentLayer != nil else { return }
        // Prefer a link relative to the saved document, without resolving
        // embedded package images against the directory outside the package.
        var path = url.path
        if let document = editor.imageDocumentURL, document.pathExtension.lowercased() != "ufo",
           document.deletingLastPathComponent().standardizedFileURL == url.deletingLastPathComponent().standardizedFileURL {
            path = url.lastPathComponent
        }
        session.mutateCurrentLayer { $0.extra["backgroundImage"] = .dict(["imagePath": .string(path)]) }
        ensureEditorVisible()
        editor.showReferenceImage = true
    }

    @objc func validateFont(_ sender: Any?) {
        let issues = Self.fontIssues(session.font)
        report("Validar fonte", lines: issues.isEmpty
               ? ["Nenhum problema encontrado nos nomes, códigos Unicode, componentes, métricas e compatibilidade das mestras."]
               : ["\(issues.count) ocorrência(s)"] + issues)
    }

    static func fontIssues(_ font: FontDocument) -> [String] {
        var issues = [String]()
        var codes = [UInt32: String]()
        let names = Set(font.glyphs.map(\.name))
        if font.masters.isEmpty { issues.append("Não há mestras.") }
        if font.glyphs.isEmpty { issues.append("Não há glifos.") }
        if names.count != font.glyphs.count { issues.append("Há nomes de glifo repetidos.") }
        for glyph in font.glyphs {
            if glyph.name.isEmpty { issues.append("Glifo sem nome.") }
            for code in glyph.unicodes {
                if Unicode.Scalar(code) == nil { issues.append("\(glyph.name) tem Unicode inválido.") }
                if let other = codes.updateValue(glyph.name, forKey: code) {
                    issues.append("\(glyph.name) e \(other) compartilham U+\(String(format: "%04X", code)).")
                }
            }
            let missing = Set(glyph.layers.flatMap(\.components).map(\.ref)).subtracting(names)
            for name in missing.sorted() { issues.append("\(glyph.name) usa o componente ausente \(name).") }
        }
        if names.count == font.glyphs.count && !font.masters.isEmpty {
            issues += font.compatibilityIssues().map(\.description)
            issues += font.outdatedMetricsKeys().map { "Métricas desatualizadas em \($0)." }
        }
        return issues
    }

    @objc func compareFonts(_ sender: Any?) { compareDocuments(family: false) }
    @objc func compareFamily(_ sender: Any?) { compareDocuments(family: true) }

    private func compareDocuments(family: Bool) {
        guard let window else { return }
        let panel = Self.fontOpenPanel()
        panel.allowsMultipleSelection = family
        panel.prompt = "Comparar"
        panel.message = family ? "Escolha as fontes da família para comparar com a fonte aberta." : "Escolha a segunda fonte."
        panel.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, let self else { return }
            var report = [String]()
            for url in panel.urls {
                report.append(url.lastPathComponent)
                do {
                    let other = try FontFile.read(url: url)
                    report += Self.compare(self.session.font, other)
                } catch { report.append(error.localizedDescription) }
                report.append("")
            }
            self.report(family ? "Comparar família" : "Comparar fontes", lines: report)
        }
    }

    static func compare(_ a: FontDocument, _ b: FontDocument) -> [String] {
        let left = Dictionary(a.glyphs.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let right = Dictionary(b.glyphs.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let common = Set(left.keys).intersection(right.keys)
        let changed = common.filter { left[$0]?.unicodes != right[$0]?.unicodes }
        let widths = common.filter { left[$0]?.layers.first?.width != right[$0]?.layers.first?.width }
        let drawings = common.filter {
            let x = left[$0]?.layers.first, y = right[$0]?.layers.first
            return x?.paths != y?.paths || x?.components != y?.components || x?.anchors != y?.anchors
        }
        func list(_ label: String, _ names: Set<String>) -> String {
            "\(label) (\(names.count))  " + names.sorted().joined(separator: ", ")
        }
        return ["\(a.familyName) → \(b.familyName)", "UPM  \(a.unitsPerEm) → \(b.unitsPerEm)",
                "Mestras  \(a.masters.count) → \(b.masters.count)",
                list("Somente na aberta", Set(left.keys).subtracting(common)),
                list("Somente na comparada", Set(right.keys).subtracting(common)),
                list("Unicode diferente", changed), list("Largura diferente na primeira camada", widths),
                list("Desenho diferente na primeira camada", drawings)]
    }

    func report(_ title: String, lines: [String]) {
        let alert = NSAlert()
        alert.messageText = title
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 440, height: 232))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let text = NSTextView(frame: scroll.contentView.bounds)
        text.isEditable = false
        text.isSelectable = true
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textContainerInset = NSSize(width: 8, height: 6)
        text.font = .systemFont(ofSize: 13)
        text.string = lines.joined(separator: "\n")
        scroll.documentView = text
        alert.accessoryView = scroll
        alert.addButton(withTitle: "OK")
        if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
    }

    @objc func centerWindow(_ sender: Any?) { (NSApp.keyWindow ?? window)?.center() }

    @objc func showSelectionInfo(_ sender: Any?) {
        var lines = [String]()
        if mode == .font {
            let selected = overview.selectedGlyphs
            lines.append("Glifos selecionados  \(selected.count)")
            for i in selected where session.font.glyphs.indices.contains(i) {
                let glyph = session.font.glyphs[i]
                let width = glyph.layer(for: session.currentMasterID).map { formatNumber($0.width) } ?? "—"
                lines.append("\(glyph.name)   \(glyph.displayUnicode)   largura \(width)")
            }
        } else if let layer = session.currentLayer {
            let points = session.selection.compactMap { ref -> Node? in
                guard layer.paths.indices.contains(ref.path), layer.paths[ref.path].nodes.indices.contains(ref.node) else { return nil }
                return layer.paths[ref.path].nodes[ref.node]
            }
            lines = ["Glifo  \(session.currentGlyph?.name ?? "")", "Nós  \(points.count)",
                     "Componentes  \(session.selectedComponents.count)", "Âncoras  \(session.selectedAnchors.count)",
                     "Guias  \(session.selectedGuides.count)"]
            if let x1 = points.map(\.x).min(), let x2 = points.map(\.x).max(),
               let y1 = points.map(\.y).min(), let y2 = points.map(\.y).max() {
                lines += ["", "X  \(formatNumber(x1)) a \(formatNumber(x2))", "Y  \(formatNumber(y1)) a \(formatNumber(y2))",
                          "Dimensões  \(formatNumber(x2 - x1)) × \(formatNumber(y2 - y1))"]
            }
        }
        report("Info para seleção", lines: lines)
    }

    @objc func showGlyphsPanel(_ sender: Any?) {
        switchToFontView()
        if !sidebarVisible { toggleSidebarAction(sender) }
        window?.makeKeyAndOrderFront(nil)
    }

    @objc func showMenuHelp(_ sender: Any?) {
        report("Ajuda do \(ProductIdentity.name)", lines: [
            "Arquivo → Novo a partir de conjuntos de glifos…",
            "Escolha os caracteres iniciais. Para acrescentar glifos depois, use Glifo → Adicionar glifos…", "",
            "Dê um clique duplo em uma célula para desenhar. Com Selecionar, use ⌥ e clique numa reta para criar uma curva. Segure Espaço para ver o preenchimento e arrastar a tela.", "",
            "Em Visualizar, use Navegação para trocar de aba ou mestra e Ferramentas para mudar de ferramenta.", "",
            "Glifo → Fonte reúne os recursos de OpenType, métricas e eixos. Vetores → Outro reúne nós e hints.", "",
            "No menu do aplicativo, abra Atalhos de teclado para pesquisar comandos e alterar as teclas."
        ])
    }

    static var diagnostics: String {
        let version = ProductIdentity.version
        return "\(ProductIdentity.name) \(version)\nmacOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
    }

    @objc func copyDiagnostics(_ sender: Any?) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.diagnostics, forType: .string)
    }

    @objc func showChanges(_ sender: Any?) {
        report("Registro de alterações", lines: [
            "Barra de menus", "Comandos reorganizados e pesquisa de ajuda do macOS.", "",
            "Arquivo e Editar", "Arquivos recentes, reversão com desfazer e comparação de fontes.", "",
            "Desenho", "Conversão de curvas, interpolação com o plano de fundo e controles de visualização.", "",
            "Atalhos", "Os dois perfis e as personalizações continuam disponíveis no menu do aplicativo."
        ])
    }
}
