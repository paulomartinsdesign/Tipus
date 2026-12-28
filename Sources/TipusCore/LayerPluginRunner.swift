import Foundation

/// Run a layer plugin against a snapshot, with its result separate from its log.
enum LayerPluginRunner {
    private struct Input: Encodable {
        let glyph: String
        let layer: Layer
    }

    static func run<Output: Decodable>(script: URL, glyph: String, layer: Layer, python: URL,
                                       bridge: String, arguments: [String] = []) throws -> Output {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("tipus-plugin-" + UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let input = dir.appendingPathComponent("layer.json")
        let output = dir.appendingPathComponent("result.json")
        try JSONEncoder().encode(Input(glyph: glyph, layer: layer)).write(to: input)
        let result = try FontmakeExporter.run(python, ["-I", "-B", "-c", bridge, script.path, input.path, output.path] + arguments, in: dir, timeout: 10)
        guard result.status == 0 else {
            throw NSError(domain: "Tipus.Plugin", code: Int(result.status), userInfo: [
                NSLocalizedDescriptionKey: result.log.split(separator: "\n").last.map(String.init) ?? "Falha no plugin."
            ])
        }
        return try JSONDecoder().decode(Output.self, from: Data(contentsOf: output))
    }
}
