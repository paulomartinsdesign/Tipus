import AppKit

/// A document sheet for space- or newline-separated glyph names and recipes.
final class GenerateGlyphsSheet: NSWindowController, NSTextViewDelegate {
    let input: NSTextView
    private let generate = NSButton(title: "Gerar", target: nil, action: nil)

    init() {
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 458, height: 184),
                             styleMask: [.titled], backing: .buffered, defer: false)
        let scroll = NSTextView.scrollableTextView()
        input = scroll.documentView as! NSTextView
        super.init(window: panel)
        panel.title = "Gerar glifos"
        let title = UI.label("Gerar glifos", size: 14, weight: .semibold)
        let hint = UI.label("Separe nomes, caracteres ou faixas com espaços ou quebras de linha.",
                            size: 11, color: .secondaryLabelColor)
        input.isRichText = false
        input.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        input.textContainerInset = NSSize(width: 5, height: 7)
        input.allowsUndo = true
        input.isAutomaticSpellingCorrectionEnabled = false
        input.isAutomaticTextReplacementEnabled = false
        input.isAutomaticDashSubstitutionEnabled = false
        input.isAutomaticQuoteSubstitutionEnabled = false
        input.isContinuousSpellCheckingEnabled = false
        input.delegate = self
        input.setAccessibilityLabel("Nomes dos glifos")
        input.toolTip = "a A a.sc ß uni0410:uni044F A+acutecomb=Aacute"
        scroll.borderType = .bezelBorder
        scroll.autohidesScrollers = true
        let cancel = NSButton(title: "Cancelar", target: self, action: #selector(cancelInput))
        cancel.keyEquivalent = "\u{1b}"
        generate.target = self
        generate.action = #selector(submit)
        generate.keyEquivalent = "\r"
        generate.keyEquivalentModifierMask = [.command]
        generate.isEnabled = false
        generate.bezelStyle = .rounded
        panel.defaultButtonCell = generate.cell as? NSButtonCell
        let actions = NSStackView(views: [UI.label("⌘↩ para gerar", size: 11, color: .secondaryLabelColor),
                                         NSView(), cancel, generate])
        actions.spacing = 8
        let content = panel.contentView!
        for view in [title, hint, scroll, actions] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
            view.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20).isActive = true
            view.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20).isActive = true
        }
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: content.topAnchor, constant: 15),
            hint.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),
            scroll.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 10),
            actions.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 12),
            actions.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
            generate.widthAnchor.constraint(greaterThanOrEqualToConstant: 80),
        ])
        panel.initialFirstResponder = input
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func textDidChange(_ notification: Notification) {
        generate.isEnabled = !input.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @objc private func submit() {
        guard generate.isEnabled, let window else { return }
        window.sheetParent?.endSheet(window, returnCode: .OK)
    }

    @objc private func cancelInput() {
        guard let window else { return }
        window.sheetParent?.endSheet(window, returnCode: .cancel)
    }
}
