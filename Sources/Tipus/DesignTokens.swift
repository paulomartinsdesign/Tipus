import AppKit

/// Tipus's own design tokens: a 4 pt spacing grid, a neutral "graphite"
/// palette, an indigo accent and node colors chosen for contrast on both
/// appearances. Chrome uses AppKit's semantic colors so the app follows the
/// system; everything else comes from here.
enum Tokens {
    // MARK: Spacing and sizes (4 pt grid)
    static let space1: CGFloat = 4
    static let space2: CGFloat = 8
    static let space3: CGFloat = 12
    static let space4: CGFloat = 16
    static let radiusSmall: CGFloat = 4
    static let radiusMedium: CGFloat = 8
    static let barHeight: CGFloat = 64
    static let tabHeight: CGFloat = 32
    static let statusHeight: CGFloat = 24
    static let sidebarWidth: CGFloat = 240
    static let inspectorWidth: CGFloat = 264

    static func color(_ light: UInt32, _ dark: UInt32, alpha: CGFloat = 1) -> NSColor {
        func make(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
        }
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? make(dark) : make(light)
        }
    }

    // MARK: Palette
    /// Graphite neutrals, light → dark.
    static let graphite0 = color(0xFFFFFF, 0x17181B)
    static let graphite1 = color(0xF4F5F7, 0x1E2024)
    static let graphite2 = color(0xE6E8EC, 0x2A2D33)
    static let graphite3 = color(0xC9CDD4, 0x3B3F47)
    static let graphite6 = color(0x5F6672, 0xA3A9B4)
    static let ink = color(0x1B1D22, 0xE9EBEF)
    /// Indigo accent.
    static let accent = color(0x4B55D6, 0x8A93FF)
    static let accentSoft = color(0x4B55D6, 0x8A93FF, alpha: 0.14)
    /// Outline and point colors.
    static let teal = color(0x0E8C8C, 0x3CC7C2)
    static let amber = color(0xC77700, 0xF0A94A)
    static let rose = color(0xC23A5E, 0xF07592)
    static let positive = color(0x1F8A4C, 0x4CC27E)
}
