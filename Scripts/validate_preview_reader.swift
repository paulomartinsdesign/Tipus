// Compile the two provider files unchanged. Substitute the OS request/reply
// envelope so corrupt fixtures never go to any other installed editor.
import Foundation
import TipusCore
import UniformTypeIdentifiers
import CoreGraphics

struct QLFilePreviewRequest { let fileURL: URL }
struct QLFileThumbnailRequest {
    let fileURL: URL
    let maximumSize = CGSize(width: 128, height: 128)
}
class QLPreviewProvider: NSObject {}
protocol QLPreviewingController {}
final class QLPreviewReply {
    var title: String?
    let generate: (QLPreviewReply) throws -> Data
    init(dataOfContentType: UTType, contentSize: CGSize, createDataUsing: @escaping (QLPreviewReply) throws -> Data) {
        generate = createDataUsing
    }
}
class QLThumbnailProvider: NSObject {
    func provideThumbnail(for request: QLFileThumbnailRequest, _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {}
}
class QLThumbnailReply {
    init(contextSize: CGSize, drawing: @escaping (CGContext) -> Bool) {}
}

@main
struct ReaderProbe {
    static func main() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let inputs = ["{ unitsPerEm = 99999999999999999999; }",
                      String(repeating: "(", count: 10000) + String(repeating: ")", count: 10000)]
        for ext in ["glyphs", "glyphspackage"] {
            let url = folder.appendingPathComponent("fixture." + ext)
            try FontFile.write(SampleFont.make(), to: url)
            let source = ext == "glyphs" ? url : url.appendingPathComponent("fontinfo.plist")
            let good = try Data(contentsOf: source)
            for text in inputs + [""] {
                let valid = text.isEmpty
                try (valid ? good : Data(text.utf8)).write(to: source)
                var callback = false
                ThumbnailProvider().provideThumbnail(for: .init(fileURL: url)) { reply, error in
                    callback = (reply != nil) == valid && (error == nil) == valid
                }
                precondition(callback, "incorrect thumbnail callback")
                do {
                    let reply = try await PreviewProvider().providePreview(for: .init(fileURL: url))
                    let data = try reply.generate(reply)
                    precondition(valid && data.starts(with: Data("%PDF".utf8)))
                } catch {
                    if valid { throw error }
                }
                print("pass D-07 thumbnail and preview", ext, valid ? "valid control" : "invalid input")
            }
        }
    }
}
