import Foundation

/// A collapsed bitmap or empty component has no filled area. Glyphs 3 drops
/// scale (0, 0) on save, which would expose the full image at unit scale.
/// Keep one zero axis on disk and retain the original matrix alongside it.
private enum CollapsedLink {
    static let key = "com.myglyphs.collapsedLink.v1"

    static func projection(_ matrix: [Double]) -> Glyphs3Transform? {
        guard matrix.count == 6, matrix.allSatisfy(\.isFinite) else { return nil }
        let horizontal = matrix[1] == 0 && matrix[3] == 0
        let vertical = matrix[0] == 0 && matrix[2] == 0
        guard horizontal || vertical else { return nil }
        return Glyphs3Transform(x: matrix[4], y: matrix[5], scaleX: horizontal ? 1 : 0, scaleY: horizontal ? 0 : 1)
    }

    static func save(_ matrix: [Double], name: String, in extra: inout PlistExtras) -> Glyphs3Transform? {
        guard !name.isEmpty, extra["userData"] == nil || extra["userData"]?.dict != nil,
              let proxy = projection(matrix) else { return nil }
        GlyphsFile.storeLegacy(.dict(["name": .string(name), "matrix": .array(matrix.map { .string(String($0)) })]),
                               as: key, in: &extra)
        return proxy
    }

    static func recover(name: String, current: [Double], in extra: inout PlistExtras) -> [Double]? {
        guard var data = extra["userData"]?.dict else { return nil }
        for id in data.keys.sorted() where id == key || id.hasPrefix(key + ".") {
            guard let record = data[id]?.dict, record["name"]?.string == name,
                  let values = record["matrix"]?.array, values.count == 6 else { continue }
            let raw = values.compactMap { $0.text.flatMap(Double.init) }
            guard let proxy = projection(raw),
                  UFOFormat.backgroundImageMatrix(proxy.imageProperties) == current else { continue }
            data.removeValue(forKey: id)
            extra["userData"] = data.isEmpty ? nil : .dict(data)
            return raw
        }
        return nil
    }
}

extension Layer {
    /// A malformed or unlinked image is still protected by the native writer.
    mutating func prepareImageForGlyphs3() -> Bool {
        guard var image = extra["backgroundImage"]?.dict else { return true }
        let matrix = UFOFormat.backgroundImageMatrix(image)
        let fields: Glyphs3Transform
        if let raw = image["transform"], FontDocument.numbers(raw).count != 6 { return false }
        if let regular = Glyphs3Transform(matrix: matrix), regular.scaleX != 0 || regular.scaleY != 0 {
            guard image["transform"] != nil else { return true }
            fields = regular
        } else {
            guard let name = image["imagePath"]?.string ?? image["imageURL"]?.string,
                  let proxy = CollapsedLink.save(matrix, name: name, in: &extra) else { return false }
            fields = proxy
        }
        for key in ["transform", "pos", "scale", "slant", "angle"] { image[key] = nil }
        image.merge(fields.imageProperties) { _, new in new }
        extra["backgroundImage"] = .dict(image)
        return true
    }

    mutating func restoreCollapsedImage() {
        guard var image = extra["backgroundImage"]?.dict,
              let name = image["imagePath"]?.string ?? image["imageURL"]?.string,
              let raw = CollapsedLink.recover(name: name, current: UFOFormat.backgroundImageMatrix(image), in: &extra)
        else { return }
        for key in ["pos", "scale", "slant", "angle"] { image[key] = nil }
        image["transform"] = .array(raw.map { .number(String($0)) })
        extra["backgroundImage"] = .dict(image)
    }
}

extension Component {
    mutating func preserveCollapsedLink() -> Bool {
        guard let proxy = CollapsedLink.save(transform, name: ref, in: &extra) else { return false }
        transform = proxy.matrix
        return true
    }

    mutating func restoreCollapsedLink() {
        if let raw = CollapsedLink.recover(name: ref, current: transform, in: &extra) { transform = raw }
    }
}
