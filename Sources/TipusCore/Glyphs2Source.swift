import Foundation

/// The exact bytes and the model read from them share a lifetime. A later
/// change to the source on disk cannot silently get mixed with the user's edits.
public struct Glyphs2Source: Sendable {
    public let url: URL
    private let bytes: Data
    private let original: FontDocument
    public var hasRecovery: Bool { original.extra["userData"]?.dict?[FontDocument.recoveryKey] != nil }

    fileprivate init(url: URL, bytes: Data, original: FontDocument) {
        self.url = url
        self.bytes = bytes
        self.original = original
    }

    public func writeCopy(_ font: FontDocument, to destination: URL, currentURL: URL? = nil,
                          imageSource: URL? = nil, protectForGlyphs3: Bool = false) throws {
        try font.checkWritable()
        guard font.sourceFormatVersion == 2, destination.pathExtension.lowercased() == "glyphs"
        else { throw Glyphs2CopyError.notLegacy }
        guard FontFile.isSeparate(destination, from: [url, currentURL]) else {
            throw Glyphs2CopyError.sameSource
        }
        var target = font
        let origin = imageSource ?? currentURL ?? url
        if origin.deletingLastPathComponent().standardizedFileURL != destination.deletingLastPathComponent().standardizedFileURL
            || origin.pathExtension.lowercased() == "glyphspackage" {
            target.relocateImagePaths(from: origin, to: destination)
        }
        if protectForGlyphs3 {
            let desired = target
            try target.prepareGlyphs2Recovery()
            var restored = target
            restored.recoverGlyphs2Data()
            guard restored == desired else {
                throw Glyphs2CopyError.unsupported("a recuperação dos fatores ou das âncoras")
            }
        }
        if target == original {
            try bytes.write(to: destination, options: .atomic)
            return
        }

        // Check the *actual bytes* before creating or replacing any output.
        // Unhandled conversions fail closed, with the original and target intact.
        let changes = try Glyphs2Edits.document(original, &target)
        let result: Data
        do {
            result = try OpenStepParser.patch(bytes, fields: changes)
            let reopened = try GlyphsFile.parseStored(data: result)
            guard reopened == target else {
                throw Glyphs2CopyError.unsupported(Glyphs2Edits.mismatch(target, reopened))
            }
        } catch let error as Glyphs2CopyError { throw error }
        catch { throw Glyphs2CopyError.unsupported("a estrutura do arquivo original") }
        try result.write(to: destination, options: .atomic)
    }
}

public enum Glyphs2CopyError: LocalizedError {
    case notLegacy, sameSource
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .sameSource: return "Escolha outro destino para proteger o arquivo de origem e o projeto aberto."
        case .notLegacy:
            return "Para salvar uma cópia no formato original, abra um arquivo .glyphs do Glyphs 2."
        case .unsupported(let detail):
            return "A cópia em Glyphs 2 não conseguiria preservar \(detail). O destino não foi alterado. Use Salvar como… para criar uma cópia em versão 3."
        }
    }
}

extension FontFile {
    /// Retain a snapshot only for single-file v2 documents opened for editing.
    public static func readForEditing(url: URL) throws -> (font: FontDocument, legacy: Glyphs2Source?) {
        guard url.pathExtension.lowercased() == "glyphs" else { return (try read(url: url), nil) }
        let data = try Data(contentsOf: url)
        var font = try GlyphsFile.parseStored(data: data)
        let legacy = font.sourceFormatVersion == 2 ? Glyphs2Source(url: url, bytes: data, original: font) : nil
        font.recoverGlyphs2Data()
        return (font, legacy)
    }
}
