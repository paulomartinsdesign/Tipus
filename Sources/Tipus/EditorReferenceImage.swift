import AppKit
import TipusCore

/// Retain only the active bitmap. A replaced file is picked up on the next draw.
final class EditorReferenceImage {
    private var lastURL: URL?
    private var lastModification: Date?
    private var bitmap: NSImage?

    func draw(_ reference: GlyphsReferenceImage, document: URL?, origin: CGPoint, scale: CGFloat) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let url = reference.url(relativeTo: document)
        let info = try? url?.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
        if lastURL != url || lastModification != info?.contentModificationDate {
            lastURL = url
            lastModification = info?.contentModificationDate
            bitmap = info?.isRegularFile == true ? url.flatMap(NSImage.init(contentsOf:)) : nil
        }
        let t = reference.matrix
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: origin.x, y: origin.y)
        context.scaleBy(x: scale, y: scale)
        context.concatenate(CGAffineTransform(a: t[0], b: t[1], c: t[2], d: t[3], tx: t[4], ty: t[5]))
        guard let bitmap else {
            NSImage(systemSymbolName: "photo", accessibilityDescription: "Imagem ausente")?
                .draw(in: CGRect(x: 0, y: 0, width: 20 / scale, height: 20 / scale))
            return
        }
        if let crop = reference.crop { context.clip(to: crop) }
        bitmap.draw(in: CGRect(origin: .zero, size: bitmap.size), from: .zero, operation: .sourceOver,
                    fraction: reference.opacity, respectFlipped: false, hints: nil)
    }
}
