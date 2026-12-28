import AppKit
import CoreText
import TipusCore

/// Window → Text Preview: the text set by Core Text with the font as it would
/// be exported (native TrueType of the chosen master or instance, features
/// compiled with feaLib when Python with fontTools is found), so shaping,
/// kerning and substitutions show as in an app.
final class TextPreviewWindowController: NSWindowController {
    private let session: FontSession
    private let textView = NSTextView()
    private let sourcePopup = NSPopUpButton()
    private let sizeSlider = NSSlider(value: 48, minValue: 8, maxValue: 200, target: nil, action: nil)
    private let status = NSTextField(labelWithString: "")
    /// OpenType features to turn on ("smcp ss01"), or off with a minus ("-liga").
    private let featuresField = NSTextField(string: "")
    /// Paragraph direction: automatic (Unicode bidi), left to right, right to left.
    private let directionPopup = NSPopUpButton()
    /// Vertical lines (top to bottom, lines right to left), with the font's
    /// vertical metrics when it has them.
    private let verticalCheck = NSButton(checkboxWithTitle: "Vertical", target: nil, action: nil)
    private var font: CTFont?
    private var generation = 0

    init(session: FontSession) {
        self.session = session
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 380),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Prévia de texto"
        super.init(window: window)
        build()
        window.initialFirstResponder = textView
        reloadSources()
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func build() {
        guard let content = window?.contentView else { return }
        sourcePopup.target = self
        sourcePopup.action = #selector(refresh)
        sizeSlider.target = self
        sizeSlider.action = #selector(applyFont)
        let update = NSButton(title: "Atualizar", target: self, action: #selector(refresh))
        update.keyEquivalent = "r"
        update.keyEquivalentModifierMask = [.command]
        status.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: 11)
        featuresField.placeholderString = "Features: smcp ss01 -liga"
        featuresField.target = self
        featuresField.action = #selector(applyFont)
        featuresField.widthAnchor.constraint(equalToConstant: 170).isActive = true
        directionPopup.addItems(withTitles: ["Automática", "Esquerda → direita", "Direita → esquerda"])
        directionPopup.toolTip = "Direção do parágrafo; letras de escrita da esquerda para a direita continuam nessa ordem"
        directionPopup.target = self
        directionPopup.action = #selector(applyFont)
        verticalCheck.target = self
        verticalCheck.action = #selector(applyFont)
        let bar = NSStackView(views: [sourcePopup, NSTextField(labelWithString: "Tamanho:"), sizeSlider,
                                      featuresField, directionPopup, verticalCheck, update, status])
        bar.spacing = 8
        sizeSlider.widthAnchor.constraint(equalToConstant: 140).isActive = true
        textView.string = "Hamburgefonstiv\nThe quick brown fox jumps over the lazy dog 0123456789"
        textView.isRichText = false
        textView.textContainerInset = NSSize(width: 12, height: 12)
        textView.drawsBackground = true
        textView.backgroundColor = .textBackgroundColor
        let scroll = NSScrollView()
        scroll.documentView = textView
        scroll.hasVerticalScroller = true
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        let stack = NSStackView(views: [bar, scroll])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    /// Masters, then active instances.
    private func reloadSources() {
        let selected = sourcePopup.titleOfSelectedItem
        sourcePopup.removeAllItems()
        for master in session.font.masters {
            sourcePopup.addItem(withTitle: "Master \(master.name)")
            sourcePopup.lastItem?.representedObject = "m:" + master.id
        }
        for (i, instance) in session.font.instances.enumerated() where instance.active {
            sourcePopup.addItem(withTitle: "Instância \(instance.name)")
            sourcePopup.lastItem?.representedObject = "i:\(i)"
        }
        if let selected { sourcePopup.selectItem(withTitle: selected) }
        if sourcePopup.indexOfSelectedItem < 0 {
            sourcePopup.selectItem(at: session.font.masters.firstIndex { $0.id == session.currentMasterID } ?? 0)
        }
    }

    private var pendingRefresh: DispatchWorkItem?
    /// The document the shown font was built from (selection changes don't rebuild).
    private var builtFrom: FontDocument?

    /// After an edit: rebuilds once the document has been still for a moment
    /// (only while the window is showing).
    func documentChanged() {
        guard window?.isVisible == true, session.font != builtFrom else { return }
        pendingRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        pendingRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    /// Builds the font again from the document (in the background).
    @objc func refresh() {
        reloadSources()
        generation += 1
        let current = generation
        let document = session.font
        builtFrom = document
        let source = sourcePopup.selectedItem?.representedObject as? String ?? ""
        status.stringValue = "Gerando…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var notes: [String] = []
            let data = Self.fontData(document, source: source, notes: &notes)
            DispatchQueue.main.async {
                guard let self, current == self.generation else { return }
                guard let data, let descriptor = CTFontManagerCreateFontDescriptorFromData(data as CFData) else {
                    self.font = nil
                    self.textView.textColor = .disabledControlTextColor
                    self.status.stringValue = notes.first ?? "Não foi possível gerar a fonte."
                    return
                }
                self.font = CTFontCreateWithFontDescriptor(descriptor, 48, nil)
                self.status.stringValue = notes.first ?? ""
                self.applyFont()
            }
        }
    }

    static func fontData(_ document: FontDocument, source: String, notes: inout [String]) -> Data? {
        var font = document
        var masterID = font.masters.first?.id
        if source.hasPrefix("i:") {
            guard let i = Int(source.dropFirst(2)), font.instances.indices.contains(i) else { return nil }
            do {
                let built = try font.instanceFont(font.instances[i])
                font = built.font
                masterID = font.masters.first?.id
                if let problem = built.problems.first { notes.append(problem) }
            } catch {
                notes.append(error.localizedDescription)
                return nil
            }
        } else if source.hasPrefix("m:") {
            masterID = String(source.dropFirst(2))
        }
        guard let masterID, let master = font.masters.first(where: { $0.id == masterID }),
              var data = try? TTFExporter.data(for: font, masterID: masterID) else { return nil }
        if let python = FeatureCompiler.findPython(preferred: ExportSettings.saved().python) {
            let file = font.refreshingAutomaticFeatures().featureFile(extra: font.positioningFeatureCode(layerID: masterID))
            if !file.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                do {
                    data = try FeatureCompiler.addFeatures(to: data, file: file, font: font, master: master, python: python)
                } catch {
                    notes.append("Features não compiladas: \(error.localizedDescription)")
                }
            }
        } else {
            notes.append("Sem Python com fontTools: prévia sem features nem kerning.")
        }
        return data
    }

    /// Snapshot hook: text, features and direction ("rtl", "ltr", "vertical",
    /// "vertical-rtl") to show.
    func show(text: String?, features: String?, direction: String? = nil) {
        if let text { textView.string = text }
        if let features { featuresField.stringValue = features }
        if let direction {
            directionPopup.selectItem(at: direction.contains("rtl") ? 2 : direction.contains("ltr") ? 1 : 0)
            verticalCheck.state = direction.contains("vertical") ? .on : .off
        }
        applyFont()
    }

    /// The writing direction the popup asks for.
    private var direction: NSWritingDirection {
        [.natural, .leftToRight, .rightToLeft][max(0, directionPopup.indexOfSelectedItem)]
    }

    /// Feature settings for Core Text from the features field.
    static func featureSettings(_ text: String) -> [[CFString: Any]] {
        text.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { word in
            let off = word.hasPrefix("-")
            let tag = String(off ? word.dropFirst() : word)
            guard tag.count == 4 else { return nil }
            return [kCTFontOpenTypeFeatureTag: tag, kCTFontOpenTypeFeatureValue: off ? 0 : 1]
        }
    }

    @objc private func applyFont() {
        guard let font else { return }
        let settings = Self.featureSettings(featuresField.stringValue)
        let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontFeatureSettingsAttribute: settings] as CFDictionary)
        let sized = CTFontCreateCopyWithAttributes(font, CGFloat(sizeSlider.doubleValue), nil, descriptor) as NSFont
        textView.font = sized
        textView.textColor = .textColor
        let paragraph = NSMutableParagraphStyle()
        paragraph.baseWritingDirection = direction
        paragraph.alignment = direction == .rightToLeft ? .right : .natural
        if let storage = textView.textStorage {
            storage.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: storage.length))
        }
        textView.defaultParagraphStyle = paragraph
        textView.typingAttributes[.paragraphStyle] = paragraph
        let orientation: NSLayoutManager.TextLayoutOrientation = verticalCheck.state == .on ? .vertical : .horizontal
        if textView.layoutOrientation != orientation {
            textView.setLayoutOrientation(orientation)
            (textView.enclosingScrollView)?.hasHorizontalScroller = orientation == .vertical
        }
    }
}
