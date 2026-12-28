import Foundation
import CoreGraphics
import TipusCore

/// `Fixtures/` at the package root, located from this source file.
let fixturesURL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures")

/// The editable .glyphs fixtures (format 4 ones are read-only and have their own checks).
func fixtureFiles() -> [URL] {
    let enumerator = FileManager.default.enumerator(at: fixturesURL, includingPropertiesForKeys: nil)
    let urls = (enumerator?.allObjects as? [URL]) ?? []
    return urls.filter { $0.pathExtension == "glyphs" && !$0.path.contains("/Format4/") }
        .sorted { $0.path < $1.path }
}

/// Cubic segments (start, handle, handle, end) of a path, including the closing one.
func cubicSegments(_ path: OutlinePath) -> [[CGPointLike]] {
    let nodes = path.nodes
    guard nodes.count >= 4 else { return [] }
    var result: [[CGPointLike]] = []
    for (i, node) in nodes.enumerated() where node.type == .curve {
        guard i >= 3 || path.closed else { continue }
        let at = { (k: Int) in nodes[(i - k + nodes.count) % nodes.count] }
        if at(1).type == .offcurve, at(2).type == .offcurve, at(3).type.isOnCurve {
            result.append([at(3).point, at(2).point, at(1).point, node.point])
        }
    }
    return result
}

/// Parses each fixture, round-trips it through the writer and exports a TTF.
func runFixtureChecks() {
    let files = fixtureFiles()
    check(files.count >= 6, "fixtures encontrados (\(files.count))")

    for url in files {
        let name = url.deletingLastPathComponent().lastPathComponent + "/" + url.lastPathComponent
        do {
            let font = try GlyphsFile.parse(url: url)
            check(!font.masters.isEmpty && !font.glyphs.isEmpty,
                  "\(name): \(font.masters.count) masters, \(font.glyphs.count) glifos")

            let saved = GlyphsFile.serialize(font)
            try saved.write(to: URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("tipus-fixture-\(url.lastPathComponent)"),
                atomically: true, encoding: .utf8)
            // Glyphs 3 sources keep everything, unknown keys included; Glyphs 2
            // sources keep what the model holds.
            let reparsedRaw = try GlyphsFile.parse(data: Data(saved.utf8))
            if font.sourceFormatVersion >= 3 {
                check(reparsedRaw == font, "\(name): round-trip completo, chaves desconhecidas incluídas")
            }
            let reparsed = withoutExtras(reparsedRaw)
            let modeled = withoutExtras(font)
            check(reparsed.masters == modeled.masters, "\(name): round-trip masters")
            check(reparsed.glyphs == modeled.glyphs, "\(name): round-trip glifos")
            check(reparsed.features == modeled.features && reparsed.classes == modeled.classes,
                  "\(name): round-trip features/classes")
            check(reparsed.kerning == modeled.kerning, "\(name): round-trip kerning")

            let cubics = font.glyphs.flatMap { $0.layers.flatMap { $0.paths.flatMap(cubicSegments) } }
            if !cubics.isEmpty {
                let maxError = Double(font.unitsPerEm) / 1000
                let worst = try cubics.map {
                    maxDeviation(cubic: $0, spline: try Cu2Qu.curveToQuadratic($0, maxError: maxError))
                }.max()!
                check(worst <= maxError * 1.05,
                      "\(name): \(cubics.count) cúbicas, desvio máximo \(String(format: "%.3f", worst)) ≤ \(maxError)")
            }

            let ttf = try TTFExporter.data(for: font)
            let ttfURL = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("tipus-fixture-\(url.deletingPathExtension().lastPathComponent).ttf")
            try ttf.write(to: ttfURL)
            let cgFont = CGDataProvider(data: ttf as CFData).flatMap { CGFont($0) }
            check(cgFont != nil, "\(name): TTF carrega no CoreGraphics")
        } catch {
            check(false, "\(name): erro \(error)")
        }
    }
}
