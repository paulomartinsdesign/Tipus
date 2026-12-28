import Foundation
import TipusCore
import QuickLookThumbnailing

/// Finder icons: "Aa" in the font's own outlines.
@objc(TipusThumbnailProvider)
final class ThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(for request: QLFileThumbnailRequest,
                                   _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
        do {
            let font = try FontFile.read(url: request.fileURL)
            let size = request.maximumSize
            handler(QLThumbnailReply(contextSize: size) { context in
                FontPreview.drawThumbnail(font, in: context, size: size)
            }, nil)
        } catch {
            handler(nil, error)
        }
    }
}
