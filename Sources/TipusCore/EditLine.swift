import Foundation

/// Preview switches only. They do not change saved features or export settings.
public struct EditLineFeatures: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let mark = Self(rawValue: 1)
    public static let mkmk = Self(rawValue: 2)
    public static let curs = Self(rawValue: 4)
    public static let all: Self = [.mark, .mkmk, .curs]
}

public enum EditLineDirection: Equatable, Sendable {
    case leftToRight, rightToLeft, topToBottom
}

/// A glyph placed in the Edit View text: its pen position and advance in the
/// master being shown. `x` is the left edge of its advance in either direction.
/// A line break is an item too (`glyphIndex` -1, no width), so items and
/// names stay index for index; `y` is the baseline of the item's line.
public struct EditLineItem: Equatable, Sendable {
    public let name: String
    public let glyphIndex: Int
    public internal(set) var x: Double
    public let y: Double
    public internal(set) var width: Double
    public internal(set) var kerning: Double

    // Keep caret cells on the baseline, independently of the drawing origin.
    // An attached mark still has its own logical slot in the source text.
    public internal(set) var attachmentBase: Int?
    public internal(set) var isCursiveJoin = false
    var placement = CGPoint.zero
    var localInk: CGRect?
    public var drawX: Double { x + placement.x }
    public var drawY: Double { y + placement.y }
    public var positionedInk: CGRect? { localInk?.offsetBy(dx: drawX, dy: drawY) }

    public internal(set) var direction: EditLineDirection = .leftToRight
    public internal(set) var visualIndex: Int = 0
    /// Ordinal from the leading edge of a mixed paragraph, for selecting
    /// across several lines whose base directions can differ.
    public internal(set) var readingIndex: Int = 0
    public internal(set) var paragraphRTL = false
    public internal(set) var verticalOrigin: Double = 0
    public internal(set) var verticalAdvance: Double = 0
    public var centerX: Double { x + width / 2 }
    public var topY: Double { y + verticalOrigin }
    public var bottomY: Double { topY - verticalAdvance }

    public var maxX: Double { x + width }

    public func leadingX(in direction: EditLineDirection) -> Double {
        direction == .leftToRight ? x : maxX
    }

    public func trailingX(in direction: EditLineDirection) -> Double {
        direction == .leftToRight ? maxX : x
    }

    public var isLineBreak: Bool { glyphIndex < 0 }
}

extension FontDocument {
    /// Name standing for a line break in Edit View glyph lists.
    public static let lineBreakName = "\n"
    /// Edit View placeholder ("/Placeholder" in the text): always shows the
    /// glyph being edited.
    public static let placeholderName = "Placeholder"

    /// Distance between baselines of Edit View lines.
    public var editLineHeight: Double {
        let parameter = customParameters.first { $0.name == "EditView Line Height" && !$0.disabled }
        if let value = parameter?.value.text.flatMap(Double.init), value.isFinite && value > 0 {
            return value
        }
        return Double(unitsPerEm) * 1.2
    }

    /// Lays out an Edit View text in a master: advances of each glyph's master
    /// layer plus (unless `kerning` is false) the kerning between neighbours;
    /// a break moves down one line, or left one column in vertical text.
    /// Placeholders show `placeholder` (the glyph being edited); without it they are left out.
    public func editLine(names: [String], masterID: String, kerning applyKerning: Bool = true,
                         placeholder: String? = nil, direction: EditLineDirection = .leftToRight,
                         automaticDirection: Bool = false, features: EditLineFeatures = .all) -> [EditLineItem] {
        if direction != .topToBottom {
            return horizontalEditLine(names: names, masterID: masterID, kerning: applyKerning,
                                      placeholder: placeholder, forced: automaticDirection ? nil : direction, features: features)
        }
        let lineHeight = editLineHeight
        let defaults = (masters.first { $0.id == masterID } ?? primaryMaster).map {
            VerticalMetrics(font: self, master: $0)
        }
        var items: [EditLineItem] = []
        var x = 0.0, y = 0.0
        var previous: String?
        for var name in names {
            if name == Self.placeholderName, let placeholder { name = placeholder }
            if name == Self.lineBreakName {
                items.append(EditLineItem(name: name, glyphIndex: -1, x: x, y: y, width: 0, kerning: 0,
                                          direction: direction, visualIndex: items.count))
                x -= lineHeight
                y = 0
                previous = nil
                continue
            }
            guard let index = glyphIndex(named: name) else { continue }
            let kern = applyKerning ? previous.flatMap {
                editLineKerning(master: masterID, previous: $0, current: name, direction: direction)?.value
            } ?? 0 : 0
            let layer = glyphs[index].layer(for: masterID)
            let width = layer?.width ?? 0
            let height = layer?.extra["vertWidth"]?.text.flatMap(Double.init) ?? defaults?.height ?? Double(unitsPerEm)
            let origin = (defaults?.origin ?? 0) - (layer?.extra["vertOrigin"]?.text.flatMap(Double.init) ?? 0)
            y -= kern
            items.append(EditLineItem(name: name, glyphIndex: index, x: x - width / 2, y: y - origin,
                                      width: width, kerning: kern, direction: direction,
                                      visualIndex: items.count, verticalOrigin: origin, verticalAdvance: height))
            y -= height
            previous = name
        }
        return items
    }

    /// Glyph names of an Edit View text with its line breaks (as `lineBreakName`).
    public func editNames(inText text: String) -> [String] {
        text.components(separatedBy: "\n").enumerated().flatMap { i, line in
            (i > 0 ? [Self.lineBreakName] : []) + glyphNames(inText: line, placeholders: true)
        }
    }

    /// Edit View text for a list of glyphs: the character when the glyph is the
    /// one the text would find for it, else "/name" (followed by a space when
    /// the next thing is a character that could continue the name).
    public func editText(forNames names: [String]) -> String {
        var text = ""
        var pendingSlashName = false
        for name in names {
            if name == Self.lineBreakName {
                text += "\n"
                pendingSlashName = false
                continue
            }
            if name != Self.placeholderName, let ch = character(forGlyph: name) {
                if pendingSlashName, ch != "/" { text += " " }
                text.append(ch)
                pendingSlashName = false
            } else {
                text += "/" + name
                pendingSlashName = true
            }
        }
        return text
    }

    /// Glyph names for typed characters (characters without a glyph are dropped).
    public func glyphNames(typing characters: String) -> [String] {
        characters.unicodeScalars.compactMap { scalar in
            glyphs.first(where: { $0.unicodes.contains(scalar.value) })?.name
        }
    }

    /// The character that stands for a glyph in an Edit View text, when typing
    /// it finds that same glyph.
    func character(forGlyph name: String) -> Character? {
        guard let glyph = glyph(named: name), let code = glyph.unicodes.first,
              let scalar = Unicode.Scalar(code), scalar.value >= 0x20, scalar != "/",
              glyphs.first(where: { $0.unicodes.contains(code) })?.name == name else { return nil }
        return Character(scalar)
    }
}

/// A stretch of an Edit View text selected with the text tool: the caret and
/// the other end of the selection (nil when nothing is selected).
public struct EditTextSelection: Equatable, Sendable {
    public var caret: Int
    public var anchor: Int?

    public init(caret: Int, anchor: Int? = nil) {
        self.caret = caret
        self.anchor = anchor
    }

    // A contiguous visual selection can span disjoint logical ranges.
    public private(set) var visualAnchor: Int?
    private var visualIndices: IndexSet?

    public var indices: IndexSet {
        if let visualIndices { return visualIndices }
        guard let anchor else { return [] }
        return IndexSet(integersIn: min(anchor, caret)..<max(anchor, caret))
    }

    public mutating func extendVisually(to position: Int, from start: Int, toSlot end: Int,
                                        items: [EditLineItem]) {
        let origin = visualAnchor ?? start
        guard origin != end else { return move(to: position, extend: false) }
        let slots = min(origin, end)..<max(origin, end)
        let selected = IndexSet(items.indices.filter { slots.contains(items[$0].readingIndex) })
        if anchor == nil { anchor = caret }
        visualAnchor = origin
        visualIndices = selected
        caret = position
    }

    /// A single contiguous logical range, nil for empty or split selections.
    public var range: Range<Int>? {
        if let visualIndices {
            guard visualIndices.rangeView.count == 1 else { return nil }
            return visualIndices.rangeView.first
        }
        guard let anchor, anchor != caret else { return nil }
        return min(anchor, caret)..<max(anchor, caret)
    }

    /// Moves the caret; with `extend` the other end stays where it was.
    public mutating func move(to position: Int, extend: Bool) {
        visualAnchor = nil
        visualIndices = nil
        if extend {
            if anchor == nil { anchor = caret }
        } else {
            anchor = nil
        }
        caret = position
        if anchor == caret { anchor = nil }
    }

    /// The selection kept inside a text of `count` names.
    public func clamped(to count: Int) -> EditTextSelection {
        var result = self
        result.caret = min(max(0, caret), count)
        result.anchor = anchor.map { min(max(0, $0), count) }
        if let visualIndices {
            result.visualIndices = visualIndices.intersection(IndexSet(integersIn: 0..<count))
        }
        return result
    }

    /// `names` with the selection (or nothing, at the caret) replaced by
    /// `replacement`, and the caret after it; nil when no glyph would be left.
    public func replacing(in names: [String], with replacement: [String]) -> (names: [String], caret: Int)? {
        let sel = clamped(to: names.count)
        let selected = sel.indices
        let insertion = selected.first ?? sel.caret
        var updated = names
        for range in selected.rangeView.reversed() { updated.removeSubrange(range) }
        updated.insert(contentsOf: replacement, at: insertion)
        guard updated.contains(where: { $0 != FontDocument.lineBreakName }) else { return nil }
        return (updated, insertion + replacement.count)
    }
}
