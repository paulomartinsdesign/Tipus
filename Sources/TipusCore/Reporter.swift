import Foundation

/// Foreground graphics in font coordinates, produced by a Tipus reporter.
public enum ReporterMark: Decodable, Equatable, Sendable {
    case line(x1: Double, y1: Double, x2: Double, y2: Double, rgb: Int)
    case circle(x: Double, y: Double, radius: Double, rgb: Int)
    case text(x: Double, y: Double, label: String, rgb: Int)
}

public enum ReporterRunner {
    public static func marks(script: URL, glyph: String, layer: Layer, python: URL) throws -> [ReporterMark] {
        try LayerPluginRunner.run(script: script, glyph: glyph, layer: layer, python: python, bridge: bridge)
    }

    private static let bridge = #"""
import json, math, os, runpy, sys
script, source, target = sys.argv[1:]
sys.path.insert(0, os.path.dirname(script))

class Canvas:
    def __init__(self):
        self.marks = []

    def _add(self, kind, color, **fields):
        if not isinstance(color, int) or not 0 <= color <= 0xffffff:
            raise ValueError("color must be an RGB integer")
        for key, value in fields.items():
            if key != "label" and not math.isfinite(value):
                raise ValueError("expected finite coordinates")
        self.marks.append({kind: dict(rgb=color, **fields)})

    def line(self, x1, y1, x2, y2, color=0x007acc):
        self._add("line", color, x1=x1, y1=y1, x2=x2, y2=y2)

    def circle(self, x, y, radius, color=0x007acc):
        if radius < 0:
            raise ValueError("radius must be non-negative")
        self._add("circle", color, x=x, y=y, radius=radius)

    def text(self, x, y, label, color=0x007acc):
        self._add("text", color, x=x, y=y, label=str(label))

with open(source, encoding="utf-8") as f:
    snapshot = json.load(f)
canvas = Canvas()
runpy.run_path(script)["draw"](snapshot["glyph"], snapshot["layer"], canvas)
with open(target, "w", encoding="utf-8") as f:
    json.dump(canvas.marks, f, allow_nan=False)
"""#
}
