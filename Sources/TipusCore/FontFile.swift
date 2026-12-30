import Foundation

public enum FontFileError: Error, LocalizedError, Equatable {
    case compiledDestination
    case ufoNeedsOneMaster
    case legacySourceWouldBeOverwritten
    case unsupportedTransform(glyph: String, layer: String, item: String)
    /// The document came from a Glyphs format 4 file, which Tipus reads
    /// but cannot write back without losing data.
    case formatVersionReadOnly(Int)

    public var errorDescription: String? {
        switch self {
        case .compiledDestination:
            return "Escolha outro destino. Salve o projeto como .glyphs e use Exportar para gerar uma nova fonte TTF ou OTF."
        case .ufoNeedsOneMaster: return "Um UFO guarda um master só; salve como DesignSpace ou Glyphs."
        case .unsupportedTransform(let glyph, let layer, let item):
            return "O formato Glyphs 3 não preserva a transformação de \(item) no glifo “\(glyph)” (camada \(layer)). "
                + "Revise a transformação antes de salvar. O destino não foi alterado."
        case .legacySourceWouldBeOverwritten:
            return "Salvar converteria o arquivo original para o formato Glyphs 3. Escolha um nome diferente para manter o original."
        case .formatVersionReadOnly(let version):
            return "Este arquivo está no formato Glyphs \(version), que o \(ProductIdentity.name) só abre para leitura. "
                + "Salvar gravaria no formato 3 e perderia dados que esse formato não tem (grupos de formas, "
                + "nós de outros tipos, cores, kerning por contexto…). O original não foi alterado. "
                + "Exportar fontes continua possível, só com o que foi lido; para editar aqui, use uma cópia "
                + "em formato 3 (.formatVersion = 3) gravada pelo editor que criou o arquivo."
        }
    }
}

extension FontDocument {
    /// The newest Glyphs file format Tipus writes.
    public static let newestWritableFormat = 3

    /// True when the document came from a file format Tipus cannot write back.
    public var isReadOnlyFormat: Bool { sourceFormatVersion > Self.newestWritableFormat }

    /// Throws when saving would silently convert a newer file format.
    public func checkWritable() throws {
        if isReadOnlyFormat { throw FontFileError.formatVersionReadOnly(sourceFormatVersion) }
    }
}

/// Opens and saves font sources by file extension.
public enum FontFile {
    /// A compiled font opens as an independent source document.
    public static let compiled = ["ttf", "otf"]
    public static let readable = writable + compiled

    public static func isCompiled(_ url: URL) -> Bool {
        compiled.contains(url.pathExtension.lowercased())
    }

    public static func protectCompiledSource(_ source: URL?, from output: URL) throws {
        if let source, isCompiled(source), !isSeparate(output, from: [source]) {
            throw FontFileError.compiledDestination
        }
    }

    /// Extensions that keep everything the document holds when saved.
    public static let native = ["glyphs", "glyphspackage"]
    /// Extensions that can be saved to: the native ones, then UFO (one master)
    /// and DesignSpace, which keep less (see `UFOFormat`).
    public static let writable = native + ["ufo", "designspace"]

    public static func read(url: URL) throws -> FontDocument {
        if isCompiled(url) { return try CompiledFont.read(url: url) }
        switch url.pathExtension.lowercased() {
        case "glyphspackage": return try GlyphsPackage.read(url: url)
        case "ufo": return try UFOFormat.read(url: url)
        case "designspace": return try DesignspaceFile.read(url: url)
        default: return try GlyphsFile.parse(url: url)
        }
    }

    /// Saving an older Glyphs document converts it to the current format.
    /// Frontends that know its origin pass that URL to protect the original.
    public static func write(_ font: FontDocument, to url: URL, preserving sourceURL: URL? = nil,
                             imageSource: URL? = nil) throws {
        if isCompiled(url) { throw FontFileError.compiledDestination }
        try protectCompiledSource(sourceURL, from: url)
        if font.sourceFormatVersion < FontDocument.newestWritableFormat, let sourceURL,
           sameFile(sourceURL, url) {
            throw FontFileError.legacySourceWouldBeOverwritten
        }
        var document = font
        let imageOrigin = imageSource ?? sourceURL
        if let imageOrigin, native.contains(url.pathExtension.lowercased()) {
            document.relocateImagePaths(from: imageOrigin, to: url)
        }
        switch url.pathExtension.lowercased() {
        case "glyphspackage": try GlyphsPackage.write(document, to: url, imageSource: imageOrigin)
        case "ufo":
            guard font.masters.count == 1 else { throw FontFileError.ufoNeedsOneMaster }
            try UFOFormat.write(font, masterID: font.masters[0].id, to: url)
        case "designspace": try DesignspaceFile.write(font, to: url)
        default: try GlyphsFile.write(document, to: url)
        }
    }

    /// Protect both the file itself and the contents/parents of a source package.
    static func isSeparate(_ url: URL, from sources: [URL?]) -> Bool {
        func contains(_ ancestor: URL, _ item: URL) -> Bool {
            var current = item.resolvingSymlinksInPath().standardizedFileURL
            while current.path != "/" {
                if sameFile(ancestor, current) { return true }
                current.deleteLastPathComponent()
            }
            return false
        }
        for original in sources.compactMap({ $0 }) {
            if contains(original, url) || contains(url, original) {
                return false
            }
        }
        return true
    }

    static func sameFile(_ a: URL, _ b: URL) -> Bool {
        if a.resolvingSymlinksInPath().standardizedFileURL.path == b.resolvingSymlinksInPath().standardizedFileURL.path {
            return true
        }
        let keys: Set<URLResourceKey> = [.fileResourceIdentifierKey]
        guard let id = (try? a.resourceValues(forKeys: keys))?.fileResourceIdentifier as? NSObject,
              let other = (try? b.resourceValues(forKeys: keys))?.fileResourceIdentifier else { return false }
        return id.isEqual(other)
    }

    /// UFO for a single-master font without axes, else a DesignSpace with one
    /// UFO per master, written into `folder`. Returns the main file.
    @discardableResult
    public static func exportSources(_ font: FontDocument, to folder: URL) throws -> URL {
        try font.checkWritable()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if font.masters.count == 1, let master = font.masters.first {
            let url = folder.appendingPathComponent(DesignspaceFile.ufoName(font, master))
            guard !FileManager.default.fileExists(atPath: url.path) else {
                throw OutputError("Já existe um UFO com esse nome. Escolha outra pasta para exportar.")
            }
            try UFOFormat.write(font, masterID: master.id, to: url)
            return url
        }
        let name = font.familyName.filter { !$0.isWhitespace } + ".designspace"
        guard StagedOutput.isLeaf(name) else { throw OutputError("Nome de família inválido para exportar.") }
        let url = folder.appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: url.path) else {
            throw OutputError("Já existe um DesignSpace com esse nome. Escolha outra pasta para exportar.")
        }
        try DesignspaceFile.write(font, to: url)
        return url
    }
}
