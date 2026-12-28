import Foundation

/// Image links in a Glyphs document are relative to its containing directory.
/// Packages can also contain pasted image files in their own Images directory.
enum GlyphsImagePaths {
    static func embedded(_ path: String, in document: URL) -> Bool {
        guard document.pathExtension.lowercased() == "glyphspackage",
              path.split(separator: "/").first?.lowercased() == "images",
              !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { return false }
        return FileManager.default.fileExists(atPath: document.appendingPathComponent(path).path)
    }

    static func resolve(_ path: String, in document: URL) -> URL {
        if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        if document.pathExtension.lowercased() == "ufo" {
            return document.appendingPathComponent("images", isDirectory: true).appendingPathComponent(path)
        }
        let base = embedded(path, in: document) ? document : document.deletingLastPathComponent()
        return base.appendingPathComponent(path)
    }

    static func relocated(_ path: String, from source: URL, to destination: URL) -> String {
        guard !path.isEmpty, !path.hasPrefix("/") else { return path }
        let inPackage = embedded(path, in: source)
        if inPackage && destination.pathExtension.lowercased() == "glyphspackage" { return path }
        let base = source.pathExtension.lowercased() == "ufo"
            ? source.appendingPathComponent("images")
            : (inPackage ? source : source.deletingLastPathComponent())
        var origin = physicalComponents(base)
        let destinationDirectory = physicalComponents(destination.deletingLastPathComponent())
        if origin == destinationDirectory { return path }
        // Consume only leading parent components. Later components may themselves be symlinks.
        var suffix = path.split(separator: "/")[...]
        while suffix.first == ".." || suffix.first == "." {
            if suffix.removeFirst() == "..", origin.count > 1 { origin.removeLast() }
        }
        let shared = zip(origin, destinationDirectory).prefix(while: { $0 == $1 }).count
        let route = Array(repeating: "..", count: destinationDirectory.count - shared) + origin.dropFirst(shared)
        return (route + suffix.map(String.init)).joined(separator: "/")
    }

    /// Foundation shortens /private/var to /var on macOS. Relative ".." counts
    /// must instead use the physical directories, including for a missing image.
    private static func physicalComponents(_ directory: URL) -> [String] {
        if let resolved = realpath(directory.path, nil) {
            defer { free(resolved) }
            return (String(cString: resolved) as NSString).pathComponents
        }
        let parent = directory.deletingLastPathComponent()
        guard parent.path != directory.path else { return directory.pathComponents }
        return physicalComponents(parent) + [directory.lastPathComponent]
    }
}

extension FontDocument {
    /// Rebase just the image records whose links change for a native Save As.
    public mutating func relocateImagePaths(from source: URL, to destination: URL) {
        guard source.standardizedFileURL != destination.standardizedFileURL else { return }
        func relocated(_ value: PlistValue?) -> PlistValue? {
            guard var d = value?.dict, let old = d["imagePath"]?.string else { return nil }
            let new = GlyphsImagePaths.relocated(old, from: source, to: destination)
            guard new != old else { return nil }
            d["imagePath"] = .string(new)
            return .dict(d)
        }
        for g in glyphs.indices {
            for l in glyphs[g].layers.indices {
                if let image = relocated(glyphs[g].layers[l].extra["backgroundImage"]) {
                    glyphs[g].layers[l].extra["backgroundImage"] = image
                }
                if let image = relocated(glyphs[g].layers[l].background?.extra["backgroundImage"]) {
                    glyphs[g].layers[l].background?.extra["backgroundImage"] = image
                }
            }
        }
    }
}

extension GlyphsFile {
    static func legacyBackgroundImage(_ image: PlistExtras) -> PlistExtras {
        var result = numericFlags(image, keys: ["locked"])
        let crop = FontDocument.numbers(image["crop"])
        if crop.count == 4 { result["crop"] = .array(crop.map { .number(number($0)) }) }
        if let matrix = image["transform"], let fields = Glyphs3Transform(matrix: FontDocument.numbers(matrix)) {
            result.removeValue(forKey: "transform")
            result.merge(fields.imageProperties) { _, new in new }
        }
        return result
    }
}

extension Glyphs3Transform {
    var imageProperties: PlistExtras {
        func pair(_ x: Double, _ y: Double) -> PlistValue {
            .array([.number(GlyphsFile.number(x)), .number(GlyphsFile.number(y))])
        }
        var d: PlistExtras = [:]
        if x != 0 || y != 0 { d["pos"] = pair(x, y) }
        if scaleX != 1 || scaleY != 1 { d["scale"] = pair(scaleX, scaleY) }
        if angle != 0 { d["angle"] = .number(GlyphsFile.number(angle)) }
        if slantX != 0 || slantY != 0 { d["slant"] = pair(slantX, slantY) }
        return d
    }
}

/// A linked reference image as positioned in the coordinate space of its layer.
public struct GlyphsReferenceImage {
    public let path: String
    public let matrix: [Double]
    public let crop: CGRect?
    public let opacity: Double

    public init?(layer: Layer) {
        guard let d = layer.extra["backgroundImage"]?.dict,
              let path = d["imagePath"]?.string, !path.isEmpty else { return nil }
        self.path = path
        matrix = UFOFormat.backgroundImageMatrix(d)
        let rect = FontDocument.numbers(d["crop"])
        if rect.count == 4, rect[2] > 0, rect[3] > 0 {
            crop = CGRect(x: rect[0], y: rect[1], width: rect[2], height: rect[3])
        } else {
            crop = nil
        }
        opacity = max(0, min(100, d["alpha"]?.text.flatMap(Double.init) ?? 50)) / 100
    }

    public func url(relativeTo document: URL?) -> URL? {
        if let document { return GlyphsImagePaths.resolve(path, in: document) }
        return path.hasPrefix("/") ? URL(fileURLWithPath: path) : nil
    }
}
