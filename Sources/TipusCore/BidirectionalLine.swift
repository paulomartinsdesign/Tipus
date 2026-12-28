import CoreText
import Foundation

extension FontDocument {
    /// Resolve each paragraph independently. Core Text supplies visual order
    /// and direction only. The source glyphs, advances and kerning are ours.
    func horizontalEditLine(names: [String], masterID: String, kerning: Bool,
                            placeholder: String?, forced: EditLineDirection?, features: EditLineFeatures) -> [EditLineItem] {
        // A name can occur hundreds of times. Match the requested names once,
        // retaining the first match just like glyphIndex(named:).
        var pending = Set(names)
        pending.remove(Self.lineBreakName)
        if pending.remove(Self.placeholderName) != nil, let placeholder { pending.insert(placeholder) }
        var lookup: [String: Int] = [:]
        for i in glyphs.indices {
            if pending.isEmpty { break }
            if let name = pending.remove(glyphs[i].name) { lookup[name] = i }
        }
        var result: [EditLineItem] = []
        result.reserveCapacity(names.count)
        var paragraph: [Int] = []
        var y = 0.0
        let step = editLineHeight
        var positioning = EditLinePositioning(font: self, masterID: masterID)
        func appendParagraph(breakAfter: Bool) {
            let start = result.count
            let order = visualOrder(of: paragraph, forced: forced)
            var visual = Array(repeating: 0, count: paragraph.count)
            var directions = Array(repeating: EditLineDirection.leftToRight, count: paragraph.count)
            for (rank, entry) in order.entries.enumerated() {
                visual[entry.index] = rank
                directions[entry.index] = entry.direction
            }
            for (i, index) in paragraph.enumerated() {
                let glyph = glyphs[index]
                let advance = glyph.layer(for: masterID)?.width ?? 0
                let reading = order.rtl ? paragraph.count - 1 - visual[i] : visual[i]
                result.append(EditLineItem(name: glyph.name, glyphIndex: index, x: 0, y: y,
                                           width: advance, kerning: 0, direction: directions[i],
                                           visualIndex: start + visual[i], readingIndex: start + reading,
                                           paragraphRTL: order.rtl))
            }
            let width = positioning.place(&result, start: start, order: order.entries.map { start + $0.index },
                                          rtl: order.rtl, kerning: kerning, features: features)
            if breakAfter {
                result.append(EditLineItem(name: Self.lineBreakName, glyphIndex: -1,
                                           x: order.rtl ? -width : width, y: y, width: 0, kerning: 0,
                                           visualIndex: result.count, readingIndex: result.count, paragraphRTL: order.rtl))
                paragraph.removeAll(keepingCapacity: true)
                y -= step
            }
        }
        for name in names {
            if name == Self.lineBreakName {
                appendParagraph(breakAfter: true)
            } else if let resolved = name == Self.placeholderName ? placeholder : name,
                      let index = lookup[resolved] {
                paragraph.append(index)
            }
        }
        appendParagraph(breakAfter: false)
        return result
    }

    private typealias RunEntry = (index: Int, direction: EditLineDirection)

    private func visualOrder(of indices: [Int], forced: EditLineDirection?) -> (entries: [RunEntry], rtl: Bool) {
        guard !indices.isEmpty else { return ([], false) }
        if let forced {
            var entries = indices.indices.map { ($0, forced) }
            if forced == .rightToLeft { entries.reverse() }
            return (entries, forced == .rightToLeft)
        }
        var text = ""
        var offsets: [Int: Int] = [:]
        var length = 0
        for (i, index) in indices.enumerated() {
            let glyph = glyphs[index]
            let scalar = directionScalar(for: glyph)
            offsets[length] = i
            text.unicodeScalars.append(scalar)
            length += scalar.utf16.count
        }
        // Trailing whitespace resolves to the paragraph level, including
        // paragraphs that start with digits. It has no item in the editor.
        text.append(" ")
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text))
        var entries: [RunEntry] = []
        var rtl = false
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let range = CTRunGetStringRange(run)
            let backward = CTRunGetStatus(run).contains(.rightToLeft)
            let units = range.location..<(range.location + range.length)
            if units.contains(length) { rtl = backward }
            // A shaped glyph may span several source characters. Work with
            // UTF-16 ranges rather than the count of glyphs in the system font.
            let start = entries.count
            for unit in units {
                if let i = offsets.removeValue(forKey: unit) {
                    entries.append((i, backward ? .rightToLeft : .leftToRight))
                }
            }
            if backward { entries[start...].reverse() }
        }
        guard entries.count == indices.count else {
            return (indices.indices.map { ($0, .leftToRight) }, false)
        }
        return (entries, rtl)
    }

    private func directionScalar(for glyph: Glyph) -> Unicode.Scalar {
        if let code = glyph.unicode, let scalar = Unicode.Scalar(code) { return scalar }
        // An unencoded alternate inherits the script of its base glyph.
        let base = String(glyph.name.prefix { $0 != "." && $0 != "_" })
        let code = (base != glyph.name ? self.glyph(named: base)?.unicode : nil) ?? GlyphData.unicode(forName: base)
        return code.flatMap(Unicode.Scalar.init) ?? "\u{fffc}"
    }
}

extension Array where Element == EditLineItem {
    public func sameRun(before index: Int) -> Bool {
        guard index > 0, indices.contains(index), !self[index].isLineBreak, !self[index - 1].isLineBreak,
              self[index - 1].direction == self[index].direction else { return false }
        let step = self[index].direction == .rightToLeft ? -1 : 1
        return self[index].visualIndex - self[index - 1].visualIndex == step
    }

    /// A mark belongs to the preceding base. Kerning connects the two bases,
    /// even when several attached marks intervene in the source text.
    public func kerningPredecessor(at index: Int) -> Int? {
        guard sameRun(before: index), self[index].attachmentBase == nil, !self[index].isCursiveJoin else { return nil }
        return self[index - 1].attachmentBase ?? index - 1
    }

    public func kerningSuccessor(after index: Int) -> Int? {
        guard indices.contains(index), self[index].attachmentBase == nil else { return nil }
        var next = index + 1
        while indices.contains(next), self[next].attachmentBase == index { next += 1 }
        return kerningPredecessor(at: next) == index ? next : nil
    }

    public func pairDirection(at index: Int) -> EditLineDirection? {
        kerningPredecessor(at: index) != nil ? self[index].direction : nil
    }
}
