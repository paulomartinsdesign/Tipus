import Foundation
import TipusCore
import QuickLookUI
import UniformTypeIdentifiers

/// Return a vector proof. Quick Look owns the page navigation and zoom.
@objc(TipusPreviewProvider)
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let source = request.fileURL
        return QLPreviewReply(dataOfContentType: .pdf, contentSize: FontProof.pageSize) { reply in
            let font = try FontFile.read(url: source)
            reply.title = font.familyName
            return try FontProof(font: font).pdf(forPreview: true)
        }
    }
}
