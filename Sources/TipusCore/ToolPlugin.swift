import Foundation

public struct ToolGesture: Encodable, Sendable {
    public var start: CGPoint
    public var end: CGPoint
    public var modifiers: [String]

    public init(start: CGPoint, end: CGPoint, modifiers: [String] = []) {
        self.start = start
        self.end = end
        self.modifiers = modifiers
    }
}

public enum ToolPluginRunner {
    private enum Edit: Decodable {
        case path(points: [CGPoint], closed: Bool)
        case anchor(name: String, point: CGPoint)
        case moveNode(path: Int, node: Int, point: CGPoint)
    }

    /// Apply all the edits on a copy. A failed gesture never commits a partial change.
    public static func editedLayer(script: URL, glyph: String, layer: Layer, gesture: ToolGesture, python: URL) throws -> Layer {
        let event = String(decoding: try JSONEncoder().encode(gesture), as: UTF8.self)
        let edits: [Edit] = try LayerPluginRunner.run(script: script, glyph: glyph, layer: layer, python: python,
                                                     bridge: bridge, arguments: [event])
        var result = layer
        for edit in edits {
            switch edit {
            case let .path(points, closed):
                let nodes = points.map { Node(x: $0.x, y: $0.y, type: .line) }
                result.paste(LayerClip(paths: [OutlinePath(closed: closed, nodes: nodes)]))
            case let .anchor(name, point):
                if let index = result.anchors.firstIndex(where: { $0.name == name }) {
                    result.anchors[index].x = point.x
                    result.anchors[index].y = point.y
                } else { result.anchors.append(Anchor(name: name, x: point.x, y: point.y)) }
            case let .moveNode(path, node, point):
                guard result.paths.indices.contains(path), result.paths[path].nodes.indices.contains(node) else {
                    throw NSError(domain: "Tipus.Tool", code: 1, userInfo: [NSLocalizedDescriptionKey: "Nó inexistente no contorno indicado."])
                }
                result.paths[path].nodes[node].x = point.x
                result.paths[path].nodes[node].y = point.y
            }
        }
        return result
    }

    private static let bridge = #"""
import json, math, os, runpy, sys
script, source, target, gesture = sys.argv[1:]
sys.path.insert(0, os.path.dirname(script))

def point(x, y):
    if not all(isinstance(v, (int, float)) and math.isfinite(v) and abs(v) < 2**31 for v in (x, y)):
        raise ValueError("invalid font coordinates")
    return [x, y]

class Edit:
    def __init__(self):
        self.commands = []

    def path(self, points, closed=True):
        points = [point(x, y) for x, y in points]
        if len(points) < (3 if closed else 2):
            raise ValueError("too few points for path")
        self.commands.append({"path": {"points": points, "closed": bool(closed)}})

    def anchor(self, name, x, y):
        if not isinstance(name, str) or not name.strip():
            raise ValueError("expected an anchor name")
        self.commands.append({"anchor": {"name": name, "point": point(x, y)}})

    def move_node(self, path, node, x, y):
        self.commands.append({"moveNode": {"path": path, "node": node, "point": point(x, y)}})

with open(source, encoding="utf-8") as f:
    snapshot = json.load(f)
edit = Edit()
runpy.run_path(script)["apply"](snapshot["glyph"], snapshot["layer"], json.loads(gesture), edit)
with open(target, "w", encoding="utf-8") as f:
    json.dump(edit.commands, f, allow_nan=False)
"""#
}
