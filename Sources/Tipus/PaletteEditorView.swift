import AppKit
import TipusCore

/// Font Info → Palettes: one row of color wells per CPAL palette ("Color
/// Palettes" parameter). Palette layers pick an entry by its index, so every
/// palette shows the same number of entries.
final class PaletteEditorView: NSView {
    private(set) var palettes: [[PaletteColor]]
    private let rows = NSStackView()

    init(palettes: [[PaletteColor]]) {
        self.palettes = palettes
        super.init(frame: .zero)
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 8
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.drawsBackground = false
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        rows.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(rows)
        scroll.documentView = document
        let buttons = NSStackView(views: [
            NSButton(title: "+ Paleta", target: self, action: #selector(addPalette)),
            NSButton(title: "− Paleta", target: self, action: #selector(removePalette)),
            NSButton(title: "+ Cor", target: self, action: #selector(addEntry)),
            NSButton(title: "− Cor", target: self, action: #selector(removeEntry)),
        ])
        let note = NSTextField(wrappingLabelWithString:
            "Camadas de cor usam a entrada pelo índice (0, 1, …); \"*\" pinta com a cor do texto. Exportadas em CPAL.")
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [scroll, buttons, note])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 220),
            rows.topAnchor.constraint(equalTo: document.topAnchor, constant: 8),
            rows.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 8),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            document.bottomAnchor.constraint(greaterThanOrEqualTo: rows.bottomAnchor, constant: 8),
        ])
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private final class FlippedView: NSView { override var isFlipped: Bool { true } }

    private var entryCount: Int { palettes.map(\.count).max() ?? 0 }

    private func rebuild() {
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let header = NSStackView(views: [NSTextField(labelWithString: "")] + (0..<entryCount).map {
            let label = NSTextField(labelWithString: "\($0)")
            label.alignment = .center
            label.widthAnchor.constraint(equalToConstant: 36).isActive = true
            return label
        })
        header.spacing = 6
        (header.arrangedSubviews.first as? NSTextField)?.widthAnchor.constraint(equalToConstant: 70).isActive = true
        rows.addArrangedSubview(header)
        for (p, palette) in palettes.enumerated() {
            let title = NSTextField(labelWithString: "Paleta \(p)")
            title.widthAnchor.constraint(equalToConstant: 70).isActive = true
            let wells = (0..<entryCount).map { i -> NSColorWell in
                let well = NSColorWell()
                let c = i < palette.count ? palette[i] : PaletteColor(red: 0, green: 0, blue: 0)
                well.color = NSColor(srgbRed: CGFloat(c.red) / 255, green: CGFloat(c.green) / 255,
                                     blue: CGFloat(c.blue) / 255, alpha: CGFloat(c.alpha) / 255)
                well.tag = p * 1000 + i
                well.target = self
                well.action = #selector(colorChanged(_:))
                well.widthAnchor.constraint(equalToConstant: 36).isActive = true
                well.heightAnchor.constraint(equalToConstant: 24).isActive = true
                return well
            }
            let row = NSStackView(views: [title] + wells)
            row.spacing = 6
            rows.addArrangedSubview(row)
        }
    }

    @objc private func colorChanged(_ sender: NSColorWell) {
        let (p, i) = (sender.tag / 1000, sender.tag % 1000)
        guard palettes.indices.contains(p), let c = sender.color.usingColorSpace(.sRGB) else { return }
        func byte(_ v: CGFloat) -> UInt8 { UInt8(max(0, min(255, (v * 255).rounded()))) }
        while palettes[p].count <= i { palettes[p].append(PaletteColor(red: 0, green: 0, blue: 0)) }
        palettes[p][i] = PaletteColor(red: byte(c.redComponent), green: byte(c.greenComponent),
                                      blue: byte(c.blueComponent), alpha: byte(c.alphaComponent))
    }

    @objc private func addPalette() {
        // A new palette starts as a copy of the last one (or one black entry).
        palettes.append(palettes.last ?? [PaletteColor(red: 0, green: 0, blue: 0)])
        rebuild()
    }

    @objc private func removePalette() {
        guard !palettes.isEmpty else { return NSSound.beep() }
        palettes.removeLast()
        rebuild()
    }

    @objc private func addEntry() {
        if palettes.isEmpty { palettes = [[]] }
        let count = entryCount
        for p in palettes.indices {
            while palettes[p].count < count { palettes[p].append(PaletteColor(red: 0, green: 0, blue: 0)) }
            palettes[p].append(PaletteColor(red: 0, green: 0, blue: 0))
        }
        rebuild()
    }

    @objc private func removeEntry() {
        guard entryCount > 0 else { return NSSound.beep() }
        let count = entryCount
        for p in palettes.indices where palettes[p].count == count { palettes[p].removeLast() }
        if palettes.allSatisfy(\.isEmpty) { palettes = [] }
        rebuild()
    }
}
