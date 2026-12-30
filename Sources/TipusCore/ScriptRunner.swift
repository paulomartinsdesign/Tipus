import Foundation

/// Where a script runs: the glyph and layer being edited and the file.
public struct ScriptContext: Codable, Sendable {
    public var currentGlyph: String?
    public var currentMasterID: String?
    public var currentLayerID: String?
    public var filePath: String?
    /// The executable that answers `ScriptHelper` calls (set by `ScriptRunner.run`).
    public var helperPath: String?

    public init(currentGlyph: String? = nil, currentMasterID: String? = nil, currentLayerID: String? = nil,
                filePath: String? = nil) {
        self.currentGlyph = currentGlyph
        self.currentMasterID = currentMasterID
        self.currentLayerID = currentLayerID
        self.filePath = filePath
    }
}

public struct ScriptResult: Sendable {
    /// What the script printed, then its traceback when it failed.
    public var output: String
    /// The edited font, or nil when the script failed or changed nothing.
    public var font: FontDocument?
    public var failed: Bool
}

/// Runs Python scripts against a font. Python (any python3, standard library
/// only) gets the font as JSON plus the `TipusApp` module, whose objects use
/// the public Glyphs API names; the font comes back as JSON.
public final class ScriptCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var requested = false
    public init() {}
    public func cancel() { lock.withLock { requested = true } }
    var cancelled: Bool { lock.withLock { requested } }
}

public enum ScriptRunner {

    /// The first Python 3 that runs.
    public static func findPython(preferred: String? = nil) -> URL? {
        FontmakeExporter.candidatePythons(preferred: preferred).first { url in
            FileManager.default.isExecutableFile(atPath: url.path)
                && (try? FontmakeExporter.run(url, ["-c", "import json"], in: nil, timeout: 10))?.status == 0
        }
    }

    /// The `TipusApp` module source.
    public static var moduleSource: String { ScriptModuleObjects.source + ScriptModuleFont.source + fontSource }

    public static func run(code: String, font: FontDocument, context: ScriptContext = ScriptContext(),
                           python: URL, arguments: [String] = [],
                           helper: URL? = Bundle.main.executableURL, cancellation: ScriptCancellation? = nil) throws -> ScriptResult {
        var context = context
        context.helperPath = helper?.path
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("tipus-script-\(UUID().uuidString)")
        try fm.createDirectory(at: dir.appendingPathComponent("TipusApp"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let encoder = JSONEncoder()
        try encoder.encode(font).write(to: dir.appendingPathComponent("font.json"))
        try encoder.encode(context).write(to: dir.appendingPathComponent("context.json"))
        try moduleSource.write(to: dir.appendingPathComponent("TipusApp/__init__.py"), atomically: true, encoding: .utf8)
        try runner.write(to: dir.appendingPathComponent("run.py"), atomically: true, encoding: .utf8)
        let script = dir.appendingPathComponent("script.py")
        try code.write(to: script, atomically: true, encoding: .utf8)
        let out = dir.appendingPathComponent("out.json")

        let result = try FontmakeExporter.run(python, ["-I", "-u", dir.appendingPathComponent("run.py").path, dir.path,
                                                       script.path, out.path] + arguments, in: dir, cancellation: cancellation)
        guard result.status == 0, let data = try? Data(contentsOf: out) else {
            return ScriptResult(output: result.log, font: nil, failed: true)
        }
        do {
            let edited = try JSONDecoder().decode(FontDocument.self, from: data)
            return ScriptResult(output: result.log, font: edited == font ? nil : edited, failed: false)
        } catch {
            return ScriptResult(output: result.log + "\nO script deixou a fonte num estado inválido: \(error)",
                                font: nil, failed: true)
        }
    }

    /// Glyphs scripts name their menu entry in a first-line comment: `#MenuTitle: Name`.
    public static func menuTitle(of code: String, fallback: String) -> String {
        for line in code.split(separator: "\n", omittingEmptySubsequences: false).prefix(5) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("#"), let range = text.range(of: "MenuTitle:") {
                let title = text[range.upperBound...].trimmingCharacters(in: .whitespaces)
                if !title.isEmpty { return title }
            }
        }
        return fallback
    }

    static let runner = #"""
import json, os, sys, traceback
work, script, out = sys.argv[1], sys.argv[2], sys.argv[3]
sys.argv = [script] + sys.argv[4:]
sys.path.insert(0, work)
sys.path.insert(1, os.path.dirname(script))
import TipusApp
# Both import paths refer to this single local bridge and the same document.
sys.modules["GlyphsApp"] = TipusApp
with open(os.path.join(work, "font.json"), encoding="utf-8") as f:
    data = json.load(f)
with open(os.path.join(work, "context.json"), encoding="utf-8") as f:
    context = json.load(f)
TipusApp._load(data, context)
namespace = {"__name__": "__main__", "__file__": script}
try:
    with open(script, encoding="utf-8") as f:
        exec(compile(f.read(), "<script>", "exec"), namespace)
except SystemExit:
    pass
except Exception:
    traceback.print_exc(file=sys.stdout)
    sys.exit(1)
with open(out, "w", encoding="utf-8") as f:
    json.dump(data, f)
"""#

    static let fontSource = #"""


class GSFont(_Wrapper):
    def __init__(self, _d=None):
        self._d = _d if _d is not None else {
            "extra": {}, "sourceFormatVersion": 3, "familyName": "Untitled", "unitsPerEm": 1000,
            "versionMajor": 1, "versionMinor": 0, "axes": [], "featurePrefixes": [], "masters": [], "glyphs": [],
            "instances": [], "features": [], "classes": [], "kerning": {}}
        self._context = {}

    familyName = property(lambda s: s._d["familyName"], lambda s, v: s._d.__setitem__("familyName", v))
    upm = property(lambda s: s._d["unitsPerEm"], lambda s, v: s._d.__setitem__("unitsPerEm", int(v)))
    unitsPerEm = upm
    versionMajor = property(lambda s: s._d["versionMajor"], lambda s, v: s._d.__setitem__("versionMajor", int(v)))
    versionMinor = property(lambda s: s._d["versionMinor"], lambda s, v: s._d.__setitem__("versionMinor", int(v)))
    filepath = property(lambda s: s._context.get("filePath"))
    kerning = property(lambda s: s._d["kerning"])

    def _add_glyph(self, d):
        ids = {l["layerId"] for l in d["layers"]}
        for m in self._d["masters"]:
            if m["id"] not in ids:
                d["layers"].append(_empty_layer(m["id"]))

    @property
    def glyphs(self):
        return _Named(self._d["glyphs"], lambda d: GSGlyph(_d=d, _font=self), lambda g: g._d, "name", self._add_glyph, owner=self)

    @property
    def masters(self):
        return _Named(self._d["masters"], lambda d: GSFontMaster(d, self), lambda m: m._d, "id")

    @property
    def instances(self):
        return _Named(self._d["instances"], lambda d: GSInstance(d, self), lambda i: i._d, "name")

    @property
    def axes(self):
        return _Named(self._d["axes"], lambda d: GSAxis(d, self), lambda a: a._d, "name")

    @property
    def features(self):
        return _Named(self._d["features"], lambda d: GSFeature(_d=d, _font=self), lambda f: f._d, "tag")

    @property
    def classes(self):
        return _Named(self._d["classes"], lambda d: GSFeature(_d=d, _font=self, key="name"), lambda c: c._d, "name")

    @property
    def featurePrefixes(self):
        return _Named(self._d["featurePrefixes"], lambda d: GSFeature(_d=d, _font=self, key="name"), lambda c: c._d, "name")

    @property
    def selectedFontMaster(self):
        return self.masters[self._context.get("currentMasterID") or ""] or (self.masters[0] if self._d["masters"] else None)

    @property
    def masterIndex(self):
        master = self.selectedFontMaster
        return self.masters.index(master) if master else 0

    @property
    def selectedLayers(self):
        glyph = self.glyphs[self._context.get("currentGlyph") or ""]
        if glyph is None:
            return []
        layer = glyph.layers[self._context.get("currentLayerID") or ""]
        if layer is None and self.selectedFontMaster:
            layer = glyph.layers[self.selectedFontMaster.id]
        return [layer] if layer is not None else []

    @property
    def customParameters(self):
        return _CustomParameters(self._d["extra"])

    def _localized(self, key, single=None):
        """Language tag → text for a font property (or its Glyphs 2 key)."""
        for p in self._d["extra"].get("properties", []):
            if p.get("key") == key:
                if "value" in p:
                    return {"dflt": _plain(p["value"])}
                return {v.get("language"): _plain(v.get("value")) for v in p.get("values", [])}
        old = self._d["extra"].get(single or key)
        return {"dflt": _plain(old)} if old is not None else {}

    def _set_localized(self, key, values, single=None):
        props = self._d["extra"].setdefault("properties", [])
        props[:] = [p for p in props if p.get("key") != key]
        self._d["extra"].pop(single or key, None)
        if isinstance(values, dict):
            items = [{"language": k, "value": str(v)} for k, v in values.items() if v is not None]
            if items:
                props.append({"key": key, "values": items})
        elif values is not None:
            props.append({"key": key, "value": str(values)})

    @property
    def properties(self):
        """One GSFontInfoValue per property and language (read only)."""
        out = []
        for p in self._d["extra"].get("properties", []):
            if "value" in p:
                out.append(GSFontInfoValue(p.get("key"), _plain(p["value"])))
            for v in p.get("values", []):
                out.append(GSFontInfoValue(p.get("key"), _plain(v.get("value")), v.get("language")))
        return out

    def kerningForPair(self, masterId, left, right):
        return self._d["kerning"].get(masterId, {}).get(left, {}).get(right)

    def setKerningForPair(self, masterId, left, right, value):
        self._d["kerning"].setdefault(masterId, {}).setdefault(left, {})[right] = float(value)

    def removeKerningForPair(self, masterId, left, right):
        pairs = self._d["kerning"].get(masterId, {}).get(left, {})
        pairs.pop(right, None)

    def __repr__(self):
        return '<GSFont "%s" v%d.%d with %d masters and %d instances>' % (
            self.familyName, self.versionMajor, self.versionMinor, len(self._d["masters"]), len(self._d["instances"]))


class GSFontInfoValue:
    def __init__(self, key, value, languageTag=None):
        self.key, self.value, self.languageTag = key, value, languageTag

    def __repr__(self):
        return '<GSFontInfoValue %s%s: "%s">' % (self.key, " " + self.languageTag if self.languageTag else "", self.value)


def _default_text(values):
    for key in ("dflt", "default", "ENG"):
        if key in values:
            return values[key]
    return next(iter(values.values()), None)


def _localized_property(plural, single):
    def get(self):
        return dict(self._localized(plural, single))

    def set(self, values):
        self._set_localized(plural, values, single)
    return property(get, set)


def _default_property(plural, single):
    def get(self):
        return _default_text(self._localized(plural, single))

    def set(self, value):
        values = self._localized(plural, single)
        for key in ("dflt", "default", "ENG"):
            values.pop(key, None)
        values["dflt"] = value
        self._set_localized(plural, values, single)
    return property(get, set)


def _single_property(key):
    def get(self):
        return _default_text(self._localized(key))

    def set(self, value):
        self._set_localized(key, value)
    return property(get, set)


for _plural, _single in (("copyrights", "copyright"), ("designers", "designer"), ("manufacturers", "manufacturer"),
                         ("licenses", "license"), ("trademarks", "trademark"), ("descriptions", "description"),
                         ("sampleTexts", "sampleText"), ("familyNames", "familyNames")):
    setattr(GSFont, _plural, _localized_property(_plural, _single))
    if _single != _plural:
        setattr(GSFont, _single, _default_property(_plural, _single))
for _key in ("designerURL", "manufacturerURL", "licenseURL"):
    setattr(GSFont, _key, _single_property(_key))


def _plain(v):
    """A file value as Python: numbers from {"$number": "1"}."""
    if isinstance(v, dict) and "$number" in v:
        n = float(v["$number"])
        return int(n) if n.is_integer() else n
    if isinstance(v, list):
        return [_plain(x) for x in v]
    if isinstance(v, dict):
        return {k: _plain(x) for k, x in v.items()}
    return v


def _file(v):
    if isinstance(v, bool):
        return {"$number": "1" if v else "0"}
    if isinstance(v, (int, float)):
        return {"$number": str(v)}
    if isinstance(v, (list, tuple)):
        return [_file(x) for x in v]
    if isinstance(v, dict):
        return {k: _file(x) for k, x in v.items()}
    return str(v)


class _CustomParameters:
    def __init__(self, extra):
        self._list = extra.setdefault("customParameters", [])

    def __getitem__(self, name):
        for p in self._list:
            if p.get("name") == name:
                return _plain(p.get("value"))
        return None

    def __setitem__(self, name, value):
        for p in self._list:
            if p.get("name") == name:
                p["value"] = _file(value)
                return
        self._list.append({"name": name, "value": _file(value)})

    def __delitem__(self, name):
        self._list[:] = [p for p in self._list if p.get("name") != name]

    def __iter__(self):
        return iter([(p.get("name"), _plain(p.get("value"))) for p in self._list])

    def __len__(self):
        return len(self._list)


class _Application:
    versionString = "\#(ProductIdentity.name)"
    buildNumber = 1

    def __init__(self):
        self.font, self.fonts, self.defaults = None, [], {}

    def showMacroWindow(self):
        pass

    def clearLog(self):
        pass

    def redraw(self):
        pass

    def showNotification(self, title, message):
        print("%s: %s" % (title, message))


Tipus = _Application()
Glyphs = Tipus  # Compatibility with existing macros.


def Message(message, title="\#(ProductIdentity.name)", OKButton=None):
    print("%s: %s" % (title, message))


def _load(data, context):
    global _HELPER
    _HELPER = context.get("helperPath")
    font = GSFont(data)
    font._context = context
    Tipus.font, Tipus.fonts = font, [font]
"""#
}
