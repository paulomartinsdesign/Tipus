import AppKit
import TipusCore

extension MainWindowController {

    // MARK: - Metrics

    /// Applies a value typed in a metrics field to the current glyph:
    /// a number sets the current layer and drops that side's key; "=…" sets
    /// the glyph's key and applies it in every layer; empty text drops the key.
    func applyMetricEdit(_ field: GlyphMetricsView.Field, _ text: String) {
        if field == .kerning {
            guard let pair = editor.kerningPair,
                  let value = Double(text.replacingOccurrences(of: ",", with: ".")), value.isFinite else { return }
            let master = session.currentMasterID
            session.mutate {
                $0.setKerningValue(master: master, left: pair.left, right: pair.right, value: value, direction: pair.direction)
            }
            return
        }
        guard let g = session.currentGlyphIndexIfValid, let l = session.currentLayerIndex else { return }
        var failed: [String] = []
        session.mutate { font in
            switch field {
            case .leftGroup:
                font.glyphs[g].leftKerningGroup = text.isEmpty ? nil : text
                return
            case .rightGroup:
                font.glyphs[g].rightKerningGroup = text.isEmpty ? nil : text
                return
            default:
                break
            }
            let isKey = text.hasPrefix("=")
            let key: String? = isKey ? text : nil
            switch field {
            case .left:
                font.glyphs[g].metricsKeys.left = key
                font.glyphs[g].layers[l].metricsKeys.left = nil
            case .right:
                font.glyphs[g].metricsKeys.right = key
                font.glyphs[g].layers[l].metricsKeys.right = nil
            default:
                font.glyphs[g].metricsKeys.width = key
                font.glyphs[g].layers[l].metricsKeys.width = nil
            }
            if isKey {
                failed = font.applyMetricsKeys(glyph: g)
            } else if let value = Double(text.replacingOccurrences(of: ",", with: ".")) {
                switch field {
                case .left: font.setLeftSidebearing(value, glyph: g, layer: l)
                case .right: font.setRightSidebearing(value, glyph: g, layer: l)
                default: font.glyphs[g].layers[l].width = value
                }
            }
        }
        if !failed.isEmpty {
            showError("Metrics key sem efeito: \(failed.joined(separator: ", ")). "
                + "Use =nome, =|nome, =| ou um número, com +, −, * ou / opcional.")
        }
    }

    @objc func editVerticalMetrics(_ sender: Any?) {
        guard let glyph = session.currentGlyph, let layer = session.currentLayer, !session.editingBackground else {
            return showError("Selecione a camada de um glifo para editar as métricas verticais.")
        }
        let advance = NSTextField(string: layer.extra["vertWidth"]?.text ?? "")
        let offset = NSTextField(string: layer.extra["vertOrigin"]?.text ?? "")
        advance.placeholderString = GlyphsFile.number(session.font.defaultVerticalAdvance(for: layer))
        offset.placeholderString = "0"
        let detail = "O deslocamento da origem é medido para baixo a partir do ascendente tipográfico. Deixe um campo vazio para usar o padrão do master."
        var message = detail
        while runForm(title: "Métricas verticais de " + glyph.name, message: message,
                      rows: [("Avanço vertical", advance), ("Deslocamento da origem", offset)]) {
            let values = [advance, offset].map { $0.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: ",", with: ".") }
            let parsed = values.map(Double.init)
            guard zip(values, parsed).allSatisfy({ $0.0.isEmpty || $0.1?.isFinite == true }),
                  parsed[0].map({ (0...65535).contains($0) }) ?? true,
                  parsed[1].map({ (-65535...65535).contains($0) }) ?? true else {
                message = "Use um avanço entre 0 e 65535 e um deslocamento entre −65535 e 65535 unidades."
                continue
            }
            let keys = ["vertWidth", "vertOrigin"]
            guard zip(keys, parsed).contains(where: { layer.extra[$0.0]?.text.flatMap(Double.init) != $0.1 }) else { return }
            session.mutateCurrentLayer { edited in
                for (key, value) in zip(keys, parsed) {
                    edited.extra[key] = value.map { .number(GlyphsFile.number($0)) }
                }
            }
            return
        }
    }

    /// Re-applies every glyph's metrics keys (after editing glyphs they refer to).
    /// Lists glyphs whose metrics no longer match their metrics keys, offering to update them.
    @objc func checkMetricsKeys(_ sender: Any?) {
        let outdated = session.font.outdatedMetricsKeys()
        let alert = NSAlert()
        if outdated.isEmpty {
            alert.messageText = "Métricas em dia"
            alert.informativeText = "Todos os glifos batem com as suas metrics keys."
            alert.addButton(withTitle: "OK")
        } else {
            alert.messageText = "\(outdated.count) layer\(outdated.count == 1 ? "" : "s") com métricas desatualizadas"
            alert.informativeText = outdated.prefix(40).joined(separator: "\n")
                + (outdated.count > 40 ? "\n… e mais \(outdated.count - 40)" : "")
            alert.addButton(withTitle: "Atualizar todas")
            alert.addButton(withTitle: "Cancelar")
        }
        let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            if !outdated.isEmpty && response == .alertFirstButtonReturn { self?.updateMetrics(nil) }
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: handle) } else { handle(alert.runModal()) }
    }

    @objc func updateMetrics(_ sender: Any?) {
        var failed: [String] = []
        session.mutate { failed = $0.applyAllMetricsKeys() }
        if !failed.isEmpty {
            showError("Metrics keys sem efeito:\n" + failed.prefix(30).joined(separator: "\n"))
        }
    }

    /// Kerning pairs per master, edited in a sheet and applied as one undoable change.
    /// Window → Kerning: a window beside the font, editing it directly.
    @objc func showKerningSheet(_ sender: Any?) {
        let controller = kerningWindow ?? KerningWindowController(session: session, direction: editor.kerningPair?.direction ?? editor.writingDirection)
        controller.onOpenText = { [weak self] text, direction in
            guard let self else { return }
            self.openTextInNewTab(text)
            self.editContainer.setWritingDirection(direction)
        }
        kerningWindow = controller
        controller.showWindow(nil)
        controller.documentChanged()
    }

    /// Snapshot hook: text for the editor's preview strip.
    func setPreviewText(_ text: String) {
        editContainer.setPreviewText(text)
    }

    func focusKerning(cursor: Int) { editContainer.focusKerning(cursor: cursor) }

    /// Feature code (prefixes, classes, features) edited in a sheet, applied as one undoable change.
    @objc func showFeaturesSheet(_ sender: Any?) {
        guard let window else { return }
        let sheet = FeaturesSheet(font: session.font)
        sheet.onApply = { [weak self] edited in
            self?.session.mutate { font in
                font.featurePrefixes = edited.featurePrefixes
                font.classes = edited.classes
                font.features = edited.features
            }
        }
        featuresSheet = sheet
        if let sheetWindow = sheet.window { window.beginSheet(sheetWindow) }
    }
}
