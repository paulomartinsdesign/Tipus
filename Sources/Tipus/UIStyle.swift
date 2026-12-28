import AppKit

enum UI {
    // Sizes and colors come from `Tokens` (DesignTokens.swift).
    static let toolbarHeight = Tokens.barHeight
    static let sidebarWidth = Tokens.sidebarWidth
    static let inspectorWidth = Tokens.inspectorWidth
    static let statusBarHeight = Tokens.statusHeight
    static let tabHeight = Tokens.tabHeight

    static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }

    // Chrome follows the system.
    static let toolbarBackground = NSColor.windowBackgroundColor
    static let sidebarBackground = NSColor.windowBackgroundColor
    static let inspectorBackground = Tokens.color(0xEDF1F4, 0x26292D)
    static let contentBackground = NSColor.controlBackgroundColor

    // Canvas: plain page, slightly darker outside the glyph box.
    static let canvasBackground = Tokens.graphite0
    static let canvasOutside = Tokens.graphite1
    static let bottomBarBackground = Tokens.graphite1
    static let previewPanelBackground = Tokens.graphite0
    static let previewPanelGray = Tokens.graphite2

    static let hairline = NSColor.separatorColor
    static let sectionHairline = Tokens.graphite2
    static let gridBackground = Tokens.color(0xFFFFFF, 0x0D0D0D)
    static let selectedTile = Tokens.color(0xC5DDF6, 0x3F6388)
    static let hoverTile = Tokens.color(0xF0F0F1, 0x1B1B1B)
    static let metricLine = Tokens.graphite3
    static let metricLineStrong = Tokens.graphite6
    static let glyphPreview = Tokens.ink
    static let glyphPreviewSelected = Tokens.color(0x15375C, 0xFFFFFF)
    static let canvasOutline = Tokens.ink

    /// Glyph fill in the editor, drawn at `glyphFillOpacity` over the canvas.
    static let glyphFill = Tokens.graphite6
    static let glyphFillOpacity: CGFloat = 0.35
    // Tipus blue, tuned against both graphite canvas backgrounds.
    static let nodeCorner = Tokens.color(0x2563CA, 0x78A9FF)
    static let nodeSmooth = Tokens.color(0x269B4B, 0x55D986)
    static let nodeOffCurve = Tokens.graphite6
    static let anchorColor = Tokens.rose
    static let accentGreen = Tokens.positive

    static func label(_ text: String = "", size: CGFloat = 12,
                      weight: NSFont.Weight = .regular,
                      color: NSColor = .labelColor) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.lineBreakMode = .byTruncatingTail
        return field
    }

    static func sectionLabel(_ text: String) -> NSTextField {
        let field = label(text, size: 10, weight: .semibold, color: .secondaryLabelColor)
        field.stringValue = text.uppercased()
        return field
    }

    static func symbol(_ name: String, size: CGFloat = 13,
                       weight: NSFont.Weight = .regular) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
    }

    static func hairlineView() -> NSView {
        let view = HairlineView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }

    static func roundedBackground(_ color: NSColor, radius: CGFloat = 6) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = color.cgColor
        view.layer?.cornerRadius = radius
        return view
    }
}
