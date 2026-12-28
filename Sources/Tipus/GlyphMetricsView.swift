import AppKit
import TipusCore

/// Editable fields for a glyph's left/right sidebearings, width and kerning
/// groups. Sidebearing and width fields take a number or a metrics key ("=H+10").
final class GlyphMetricsView: NSView, NSTextFieldDelegate {
    enum Field { case left, right, width, leftGroup, rightGroup, kerning }

    /// A field was committed (Return or leaving it) with this text.
    var onCommit: ((Field, String) -> Void)?
    /// A kerning lock was clicked: the side and whether it should now be locked.
    var onToggleLock: ((_ leftSide: Bool, _ locked: Bool) -> Void)?

    private let leftField = GlyphMetricsView.field("LE")
    private let rightField = GlyphMetricsView.field("LD")
    private let widthField = GlyphMetricsView.field("Largura")
    private let leftGroupField = GlyphMetricsView.field("Grupo esq.")
    private let rightGroupField = GlyphMetricsView.field("Grupo dir.")
    private let kerningField = GlyphMetricsView.field("Kerning")
    private let leftLock = NSButton(title: "", target: nil, action: nil)
    private let rightLock = NSButton(title: "", target: nil, action: nil)
    private var locks = (left: true, right: true)
    private lazy var kerningRow = NSStackView(views: [leftLock, kerningField, rightLock])
    /// Text each field showed when configured, so unchanged fields are not committed.
    private var shown: [ObjectIdentifier: String] = [:]
    private var fields: [(NSTextField, Field)] {
        [(leftField, .left), (rightField, .right), (widthField, .width),
         (leftGroupField, .leftGroup), (rightGroupField, .rightGroup), (kerningField, .kerning)]
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let sides = NSStackView(views: [leftField, rightField])
        sides.distribution = .fillEqually
        sides.spacing = 4
        let groups = NSStackView(views: [leftGroupField, rightGroupField])
        groups.distribution = .fillEqually
        groups.spacing = 4
        for (lock, left) in [(leftLock, true), (rightLock, false)] {
            lock.bezelStyle = .inline
            lock.isBordered = false
            lock.imagePosition = .imageOnly
            lock.target = self
            lock.action = left ? #selector(leftLockClicked) : #selector(rightLockClicked)
            lock.widthAnchor.constraint(equalToConstant: 18).isActive = true
        }
        kerningRow.spacing = 4
        kerningRow.isHidden = true
        let stack = NSStackView(views: [sides, widthField, groups, kerningRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        for view in [sides, widthField, groups, kerningRow] {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        for (field, _) in fields { field.delegate = self }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func field(_ placeholder: String) -> NSTextField {
        let field = NSTextField(string: "")
        field.placeholderString = placeholder
        field.toolTip = placeholder
        field.controlSize = .small
        field.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        field.alignment = .center
        field.translatesAutoresizingMaskIntoConstraints = false
        return field
    }

    /// Shows a layer's values; a side with a metrics key shows the key.
    func configure(font: FontDocument, glyph: Glyph?, layer: Layer?) {
        let enabled = glyph != nil && layer != nil
        for (field, _) in fields where field.currentEditor() == nil {
            field.isEnabled = enabled
            field.stringValue = ""
        }
        guard let glyph, let layer else { return }
        let m = font.sidebearings(of: layer)
        func show(_ field: NSTextField, _ key: String?, _ value: Double) {
            guard field.currentEditor() == nil else { return }
            field.stringValue = key.map { $0.hasPrefix("=") ? $0 : "=" + $0 } ?? Self.number(value)
            field.toolTip = key.map { "\($0) → \(Self.number(value))" } ?? field.placeholderString
        }
        show(leftField, font.metricsKey(.left, glyph: glyph, layer: layer), m.left)
        show(rightField, font.metricsKey(.right, glyph: glyph, layer: layer), m.right)
        show(widthField, font.metricsKey(.width, glyph: glyph, layer: layer), m.width)
        if leftGroupField.currentEditor() == nil { leftGroupField.stringValue = glyph.leftKerningGroup ?? "" }
        if rightGroupField.currentEditor() == nil { rightGroupField.stringValue = glyph.rightKerningGroup ?? "" }
        for (field, _) in fields where field.currentEditor() == nil {
            shown[ObjectIdentifier(field)] = field.stringValue
        }
    }

    /// Shows the pair before the glyph being edited (text tool) with its
    /// kerning and the two locks; nil hides the row.
    func configureKerning(font: FontDocument, masterID: String, pair: (left: String, right: String, direction: EditLineDirection)?) {
        guard let pair else {
            kerningRow.isHidden = true
            return
        }
        let direction = pair.direction
        kerningRow.isHidden = false
        locks = font.kerningLocks(master: masterID, left: pair.left, right: pair.right, direction: direction)
        let value = font.kerning(master: masterID, left: pair.left, right: pair.right, direction: direction)?.value ?? 0
        if kerningField.currentEditor() == nil {
            kerningField.stringValue = Self.number(value)
            shown[ObjectIdentifier(kerningField)] = kerningField.stringValue
        }
        kerningField.toolTip = "Kerning \(pair.left) | \(pair.right)"
        func hasKey(_ name: String, first: Bool) -> Bool {
            font.glyph(named: name).flatMap { FontDocument.kerningGroupKey($0, first: first, direction: direction) } != nil
        }
        let hasGroup = (hasKey(pair.left, first: true), hasKey(pair.right, first: false))
        for (lock, locked, group, glyph) in [(leftLock, locks.left, hasGroup.0, pair.left),
                                              (rightLock, locks.right, hasGroup.1, pair.right)] {
            lock.image = UI.symbol(locked ? "lock.fill" : "lock.open", size: 10, weight: .medium)
            lock.isEnabled = group
            lock.toolTip = !group ? "\(glyph) não tem grupo de kerning deste lado"
                : locked ? "\(glyph) usa o grupo (clique: exceção)" : "\(glyph) é exceção (clique: voltar ao grupo)"
        }
    }

    @objc private func leftLockClicked() { onToggleLock?(true, !locks.left) }
    @objc private func rightLockClicked() { onToggleLock?(false, !locks.right) }

    static func number(_ v: Double) -> String {
        let r = (v * 100).rounded() / 100
        return r == r.rounded() ? String(Int(r)) : String(r)
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField,
              let kind = fields.first(where: { $0.0 === field })?.1,
              field.stringValue != shown[ObjectIdentifier(field)] else { return }
        onCommit?(kind, field.stringValue.trimmingCharacters(in: .whitespaces))
    }
}
