import AppKit
import TipusCore

/// The same logical insertion index can have two screen positions at a
/// change of direction. Retain the edge picked by the pointer or arrow.
struct MixedCaret {
    let index: Int
    let trailing: Bool
    let slot: Int
    let readingSlot: Int
    let x: Double
    let y: Double

    init(item: EditLineItem, index: Int, right: Bool) {
        trailing = right != (item.direction == .rightToLeft)
        self.index = trailing ? index + 1 : index
        slot = item.visualIndex + (right ? 1 : 0)
        readingSlot = item.readingIndex + (right != item.paragraphRTL ? 1 : 0)
        x = right ? item.maxX : item.x
        y = item.y
    }

    init(empty index: Int, y: Double) {
        self.index = index
        trailing = false
        slot = index
        readingSlot = index
        x = 0
        self.y = y
    }
}

extension EditorView {
    func mixedCaret(_ index: Int, trailing: Bool, items: [EditLineItem]) -> MixedCaret {
        let i = min(max(index, 0), items.count)
        let previous = i > 0 && !items[i - 1].isLineBreak
        let next = i < items.count && !items[i].isLineBreak
        if previous && (trailing || !next) {
            let item = items[i - 1]
            return MixedCaret(item: item, index: i - 1, right: item.direction == .leftToRight)
        }
        if next {
            return MixedCaret(item: items[i], index: i, right: items[i].direction == .rightToLeft)
        }
        let y = i == 0 ? 0 : items[i - 1].y - session.font.editLineHeight
        return MixedCaret(empty: i, y: y)
    }

    /// At a shared edge, prefer the half of the glyph actually clicked.
    func nearestMixedCaret(x: Double, y: Double, items: [EditLineItem]) -> MixedCaret {
        var best = MixedCaret(empty: 0, y: 0)
        var score = (Double.infinity, Double.infinity, Double.infinity)
        for i in 0...items.count {
            if i == items.count || items[i].isLineBreak {
                if i > 0 && !items[i - 1].isLineBreak { continue }
                let stop = mixedCaret(i, trailing: false, items: items)
                let candidate = (abs(stop.y - y), abs(x), 0.0)
                if candidate < score { best = stop; score = candidate }
                continue
            }
            let item = items[i]
            let stop = MixedCaret(item: item, index: i, right: x >= item.centerX)
            let inside = item.x...max(item.x, item.maxX)
            let candidate = (abs(stop.y - y), inside.contains(x) ? 0.0 : 1.0, abs(stop.x - x))
            if candidate < score { best = stop; score = candidate }
        }
        return best
    }

    func moveMixedCaret(to stop: MixedCaret, extend: Bool) {
        if extend {
            let items = lineItems
            let start = mixedCaret(caret, trailing: trailingCaret, items: items)
            textSelection.extendVisually(to: stop.index, from: start.readingSlot, toSlot: stop.readingSlot, items: items)
        } else {
            textSelection.move(to: stop.index, extend: false)
        }
        trailingCaret = stop.trailing
        followCaret()
    }

    func stepMixedCaret(right: Bool, extend: Bool, items: [EditLineItem]) {
        let sel = textSelection.clamped(to: items.count)
        let here = mixedCaret(sel.caret, trailing: trailingCaret, items: items)
        if !extend, !sel.indices.isEmpty {
            let selected = sel.indices.filter { !items[$0].isLineBreak }
            if let edge = selected.min(by: {
                right ? items[$0].visualIndex > items[$1].visualIndex : items[$0].visualIndex < items[$1].visualIndex
            }) {
                moveMixedCaret(to: MixedCaret(item: items[edge], index: edge, right: right), extend: false)
            } else {
                moveMixedCaret(to: mixedCaret(right ? (sel.indices.last ?? 0) + 1 : (sel.indices.first ?? 0),
                                             trailing: false, items: items), extend: false)
            }
            return
        }
        let rank = here.slot - (right ? 0 : 1)
        if let i = items.firstIndex(where: { $0.visualIndex == rank && !$0.isLineBreak }) {
            let end = MixedCaret(item: items[i], index: i, right: right)
            moveMixedCaret(to: end, extend: extend)
            return
        }

        // Crossing a paragraph boundary follows the base direction of the
        // current line. The next line can have a different base direction.
        let owner = here.trailing ? here.index - 1 : here.index
        let rtl = items.indices.contains(owner) && items[owner].paragraphRTL
        let forward = right != rtl
        let target: Int
        if forward {
            guard let br = items[here.index...].firstIndex(where: \.isLineBreak) else { return }
            target = br + 1
        } else {
            guard let br = items[..<here.index].lastIndex(where: \.isLineBreak) else { return }
            target = br
        }
        moveMixedCaret(to: mixedCaret(target, trailing: !forward, items: items), extend: extend)
    }
}
