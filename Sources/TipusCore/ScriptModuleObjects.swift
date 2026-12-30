/// First half of the `TipusApp` Python module given to scripts: geometry and
/// outline objects. Names follow the public Glyphs Python API
/// (docu.glyphsapp.com); every object wraps the font's JSON (the Codable form
/// of `FontDocument`) and edits it in place.
enum ScriptModuleObjects {
    static let source = #"""
import math

LINE, CURVE, QCURVE, OFFCURVE = "line", "curve", "qcurve", "offcurve"
GSLINE, GSCURVE, GSQCURVE, GSOFFCURVE = LINE, CURVE, QCURVE, OFFCURVE
_TYPE_IN = {"LINE": LINE, "CURVE": CURVE, "QCURVE": QCURVE, "OFFCURVE": OFFCURVE}
_TYPE_OUT = {v: k for k, v in _TYPE_IN.items()}


def _n(v):
    v = float(v)
    return int(v) if v.is_integer() else v


class NSPoint:
    __slots__ = ("x", "y")

    def __init__(self, x=0, y=0):
        self.x, self.y = float(x), float(y)

    def __iter__(self):
        yield self.x
        yield self.y

    def __getitem__(self, i):
        return (self.x, self.y)[i]

    def __eq__(self, other):
        try:
            return tuple(self) == tuple(other)
        except TypeError:
            return False

    def __repr__(self):
        return "<NSPoint %g %g>" % (self.x, self.y)


class NSSize:
    __slots__ = ("width", "height")

    def __init__(self, width=0, height=0):
        self.width, self.height = float(width), float(height)

    def __repr__(self):
        return "<NSSize %g %g>" % (self.width, self.height)


class NSRect:
    def __init__(self, x=0, y=0, w=0, h=0):
        self.origin, self.size = NSPoint(x, y), NSSize(w, h)

    def __repr__(self):
        return "<NSRect origin=(%g, %g) size=(%g, %g)>" % (self.origin.x, self.origin.y, self.size.width, self.size.height)


def NSMakePoint(x, y):
    return NSPoint(x, y)


def NSMakeRect(x, y, w, h):
    return NSRect(x, y, w, h)


class _List:
    """A list view over JSON items, wrapping each one on access."""

    def __init__(self, items, wrap, unwrap, on_add=None, owner=None):
        self._items, self._wrap, self._unwrap, self._on_add, self._owner = items, wrap, unwrap, on_add, owner

    def __len__(self):
        return len(self._items)

    def __iter__(self):
        return iter([self._wrap(d) for d in list(self._items)])

    def __getitem__(self, i):
        if isinstance(i, slice):
            return [self._wrap(d) for d in self._items[i]]
        return self._wrap(self._items[i])

    def __setitem__(self, i, value):
        self._items[i] = self._add(value)

    def __delitem__(self, i):
        del self._items[i]

    def __contains__(self, obj):
        return any(d is getattr(obj, "_d", None) for d in self._items)

    def _add(self, obj):
        d = self._unwrap(obj)
        if self._owner is not None and hasattr(obj, "parent"):
            obj.parent = self._owner
        if self._on_add:
            self._on_add(d)
        return d

    def append(self, obj):
        self._items.append(self._add(obj))

    def extend(self, objs):
        for o in list(objs):
            self.append(o)

    def insert(self, i, obj):
        self._items.insert(i, self._add(obj))

    def index(self, obj):
        for i, d in enumerate(self._items):
            if d is obj._d:
                return i
        raise ValueError("not in list")

    def remove(self, obj):
        del self._items[self.index(obj)]

    def __repr__(self):
        return "(%s)" % ", ".join(repr(x) for x in self)


def _extra_property(key):
    """A value kept in the object's file extras, as plain Python."""
    def get(self):
        v = self._d.get("extra", {}).get(key)
        return _plain(v) if v is not None else None

    def set(self, value):
        extra = self._d.setdefault("extra", {})
        if value is None:
            extra.pop(key, None)
        else:
            extra[key] = _file(value)
    return property(get, set)


class _Wrapper:
    def __eq__(self, other):
        return isinstance(other, _Wrapper) and self._d is other._d

    def __hash__(self):
        return id(self._d)


class GSNode(_Wrapper):
    def __init__(self, pt=(0, 0), type=LINE, _d=None, _path=None):
        if _d is None:
            _d = {"x": float(pt[0]), "y": float(pt[1]), "type": _TYPE_OUT.get(type, "LINE"), "smooth": False}
        self._d, self.parent = _d, _path

    x = property(lambda s: _n(s._d["x"]), lambda s, v: s._d.__setitem__("x", float(v)))
    y = property(lambda s: _n(s._d["y"]), lambda s, v: s._d.__setitem__("y", float(v)))
    smooth = property(lambda s: bool(s._d.get("smooth")), lambda s, v: s._d.__setitem__("smooth", bool(v)))

    @property
    def position(self):
        return NSPoint(self._d["x"], self._d["y"])

    @position.setter
    def position(self, pt):
        self._d["x"], self._d["y"] = float(pt[0]), float(pt[1])

    @property
    def type(self):
        return _TYPE_IN.get(self._d["type"], LINE)

    @type.setter
    def type(self, value):
        self._d["type"] = _TYPE_OUT[value]

    @property
    def index(self):
        return self.parent.nodes.index(self) if self.parent else None

    def _step(self, k):
        nodes = self.parent._d["nodes"]
        return GSNode(_d=nodes[(self.index + k) % len(nodes)], _path=self.parent)

    nextNode = property(lambda s: s._step(1))
    prevNode = property(lambda s: s._step(-1))

    def __repr__(self):
        return "<GSNode %g %g %s%s>" % (self.x, self.y, self.type, " smooth" if self.smooth else "")


def _cubic_extremes(a, b, c, d):
    """Parameters in (0, 1) where one coordinate of a cubic has an extreme."""
    qa, qb, qc = 3 * (-a + 3 * b - 3 * c + d), 6 * (a - 2 * b + c), 3 * (b - a)
    if abs(qa) < 1e-12:
        return [-qc / qb] if abs(qb) > 1e-12 and 0 < -qc / qb < 1 else []
    disc = qb * qb - 4 * qa * qc
    if disc < 0:
        return []
    r = math.sqrt(disc)
    return [t for t in ((-qb + r) / (2 * qa), (-qb - r) / (2 * qa)) if 0 < t < 1]


def _points_bounds(nodes, closed):
    """Exact bounds of a node list (cubic extremes; quadratic control points)."""
    pts = [(n["x"], n["y"]) for n in nodes if n["type"] != "OFFCURVE"]
    count = len(nodes)
    for i, n in enumerate(nodes):
        if n["type"] != "CURVE" or count < 4 or (not closed and i < 3):
            continue
        p = [nodes[(i - k) % count] for k in (3, 2, 1, 0)]
        if p[1]["type"] != "OFFCURVE" or p[2]["type"] != "OFFCURVE":
            continue
        for axis in ("x", "y"):
            for t in _cubic_extremes(*[q[axis] for q in p]):
                u = 1 - t
                pts.append(tuple(u ** 3 * p[0][a] + 3 * u * u * t * p[1][a] + 3 * u * t * t * p[2][a] + t ** 3 * p[3][a]
                                 for a in ("x", "y")))
    for i, n in enumerate(nodes):
        if n["type"] == "OFFCURVE" and any(m["type"] == "QCURVE" for m in nodes):
            pts.append((n["x"], n["y"]))
    return pts


_HELPER = None


def _native(op, layer):
    """Runs a native outline operation on a layer's JSON (in its own process,
    see ScriptHelper.swift) and takes its paths back."""
    import json, subprocess
    if not _HELPER:
        raise RuntimeError("%s needs \#(ProductIdentity.name)" % op)
    r = subprocess.run([_HELPER, "--script-helper", op], input=json.dumps(layer).encode("utf-8"), capture_output=True)
    if r.returncode != 0:
        raise RuntimeError(r.stderr.decode("utf-8", "replace") or "%s failed" % op)
    layer["paths"] = json.loads(r.stdout.decode("utf-8"))["paths"]


def _round(v):
    return float(math.floor(v + 0.5))


def _rect(pts):
    if not pts:
        return None
    xs, ys = [p[0] for p in pts], [p[1] for p in pts]
    return NSRect(min(xs), min(ys), max(xs) - min(xs), max(ys) - min(ys))


class GSPath(_Wrapper):
    def __init__(self, _d=None, _layer=None):
        self._d = _d if _d is not None else {"extra": {}, "closed": True, "nodes": []}
        self.parent = _layer

    closed = property(lambda s: s._d["closed"], lambda s, v: s._d.__setitem__("closed", bool(v)))

    @property
    def nodes(self):
        return _List(self._d["nodes"], lambda d: GSNode(_d=d, _path=self), lambda n: n._d, owner=self)

    @nodes.setter
    def nodes(self, nodes):
        self._d["nodes"] = [n._d for n in nodes]

    @property
    def bounds(self):
        return _rect(_points_bounds(self._d["nodes"], self.closed))

    @property
    def area(self):
        n = self._d["nodes"]
        return sum(n[i]["x"] * n[(i + 1) % len(n)]["y"] - n[(i + 1) % len(n)]["x"] * n[i]["y"] for i in range(len(n))) / 2

    @property
    def direction(self):
        """1 for counter-clockwise, -1 for clockwise."""
        return 1 if self.area > 0 else -1

    def reverse(self):
        n = self._d["nodes"]
        if self.closed:
            ons = [i for i, x in enumerate(n) if x["type"] != "OFFCURVE"]
            types = {}
            for i in ons:
                j = (i + 1) % len(n)
                while n[j]["type"] == "OFFCURVE":
                    j = (j + 1) % len(n)
                types[i] = n[j]["type"]
            out = []
            for k in range(len(n)):
                i = (len(n) - k) % len(n)
                node = dict(n[i])
                if i in types:
                    node["type"] = types[i]
                out.append(node)
        else:
            seg = [x["type"] for x in n if x["type"] != "OFFCURVE"][1:][::-1]
            out = [dict(x) for x in reversed(n)]
            it = iter(seg)
            for k, node in enumerate(out):
                if node["type"] != "OFFCURVE":
                    node["type"] = "LINE" if k == 0 else next(it, "LINE")
        self._d["nodes"] = out

    def addNodesAtExtremes(self, force=False):
        layer = _empty_layer("")
        layer["paths"] = [self._d]
        _native("addNodesAtExtremes", layer)
        self._d["nodes"] = layer["paths"][0]["nodes"]

    def applyTransform(self, t):
        for node in self._d["nodes"]:
            x, y = node["x"], node["y"]
            node["x"], node["y"] = t[0] * x + t[2] * y + t[4], t[1] * x + t[3] * y + t[5]

    def __repr__(self):
        return "<GSPath %d nodes %s>" % (len(self._d["nodes"]), "closed" if self.closed else "open")


class GSComponent(_Wrapper):
    def __init__(self, glyph="", offset=(0, 0), scale=None, transform=None, _d=None, _layer=None):
        if _d is None:
            name = glyph.name if hasattr(glyph, "name") else glyph
            t = list(transform) if transform else [1, 0, 0, 1, float(offset[0]), float(offset[1])]
            if scale is not None and not transform:
                sx, sy = (scale, scale) if isinstance(scale, (int, float)) else scale
                t[0], t[3] = float(sx), float(sy)
            _d = {"extra": {}, "ref": name, "transform": [float(v) for v in t]}
        self._d, self.parent = _d, _layer

    componentName = property(lambda s: s._d["ref"], lambda s, v: s._d.__setitem__("ref", v))
    name = componentName
    transform = property(lambda s: tuple(_n(v) for v in s._d["transform"]),
                         lambda s, t: s._d.__setitem__("transform", [float(v) for v in t]))

    @property
    def position(self):
        return NSPoint(self._d["transform"][4], self._d["transform"][5])

    @position.setter
    def position(self, pt):
        self._d["transform"][4:6] = [float(pt[0]), float(pt[1])]

    @property
    def scale(self):
        a, b, c, d = self._d["transform"][:4]
        return (_n(math.hypot(a, b)), _n(math.hypot(c, d)))

    @property
    def rotation(self):
        return _n(math.degrees(math.atan2(self._d["transform"][1], self._d["transform"][0])))

    alignment = _extra_property("alignment")
    anchor = _extra_property("anchor")

    @property
    def locked(self):
        return bool(self._d.get("extra", {}).get("locked"))

    @locked.setter
    def locked(self, value):
        GSComponent._locked.fset(self, 1 if value else None)

    _locked = _extra_property("locked")

    @property
    def smartComponentValues(self):
        return _SmartValues(self._d)

    @property
    def component(self):
        font = self.parent and self.parent.parent and self.parent.parent.parent
        return font.glyphs[self.componentName] if font else None

    def __repr__(self):
        return "<GSComponent %s x=%g y=%g>" % (self.componentName, self.position.x, self.position.y)


class _SmartValues:
    """A component's values on its smart glyph's axes (dict-like)."""

    def __init__(self, d):
        self._d = d

    def _piece(self):
        return self._d.setdefault("extra", {}).setdefault("piece", {})

    def __getitem__(self, axis):
        v = self._d.get("extra", {}).get("piece", {}).get(axis)
        return _plain(v) if v is not None else None

    def __setitem__(self, axis, value):
        self._piece()[axis] = _file(value)

    def __delitem__(self, axis):
        self._piece().pop(axis, None)
        if not self._d["extra"]["piece"]:
            del self._d["extra"]["piece"]

    def keys(self):
        return list(self._d.get("extra", {}).get("piece", {}).keys())

    def __iter__(self):
        return iter(self.keys())

    def __len__(self):
        return len(self.keys())

    def __repr__(self):
        return repr({k: self[k] for k in self.keys()})


class GSAnchor(_Wrapper):
    def __init__(self, name="", pt=(0, 0), _d=None, _layer=None):
        self._d = _d if _d is not None else {"extra": {}, "name": name, "x": float(pt[0]), "y": float(pt[1])}
        self.parent = _layer

    name = property(lambda s: s._d["name"], lambda s, v: s._d.__setitem__("name", v))
    x = property(lambda s: _n(s._d["x"]), lambda s, v: s._d.__setitem__("x", float(v)))
    y = property(lambda s: _n(s._d["y"]), lambda s, v: s._d.__setitem__("y", float(v)))

    @property
    def position(self):
        return NSPoint(self._d["x"], self._d["y"])

    @position.setter
    def position(self, pt):
        self._d["x"], self._d["y"] = float(pt[0]), float(pt[1])

    def __repr__(self):
        return "<GSAnchor %s x=%g y=%g>" % (self.name, self.x, self.y)


class _ExtraList(_List):
    """A list kept in an object's extra keys ("hints", "annotations"): the key
    appears with the first item and goes with the last."""

    def __init__(self, extra, key, wrap, unwrap, owner=None):
        self._extra, self._key = extra, key
        items = extra.get(key)
        if not isinstance(items, list):
            items = []
        def store(_d):
            if self._extra.get(self._key) is not self._items:
                self._extra[self._key] = self._items
        _List.__init__(self, items, wrap, unwrap, store, owner)

    def __delitem__(self, i):
        del self._items[i]
        if not self._items:
            self._extra.pop(self._key, None)

    def remove(self, obj):
        self.__delitem__(self.index(obj))


def _fnum(v):
    if isinstance(v, int):
        return _file(v)
    n = float(v)
    if not math.isfinite(n):
        raise ValueError("O valor precisa ser um número finito.")
    if n.is_integer():
        return _file(int(n))
    # Keep tiny coordinates numeric for readers that do not accept exponents.
    from decimal import Decimal
    return {"$number": format(Decimal(str(n)), "f")}


class GSHint(_Wrapper):
    """A layer hint; corner and cap components are hints too (type "Corner", "Cap")."""

    def __init__(self, _d=None, _layer=None):
        self._d = _d if _d is not None else {"type": "Stem"}
        self.parent = _layer

    type = property(lambda s: s._d.get("type"), lambda s, v: s._d.__setitem__("type", str(v)))
    name = property(lambda s: s._d.get("name"),
                    lambda s, v: s._d.pop("name", None) if v is None else s._d.__setitem__("name", str(v)))
    options = property(lambda s: int(_plain(s._d.get("options", 0)) or 0),
                       lambda s, v: s._d.pop("options", None) if not v else s._d.__setitem__("options", _fnum(int(v))))
    horizontal = property(lambda s: bool(_plain(s._d.get("horizontal", 0))),
                          lambda s, v: s._d.__setitem__("horizontal", _fnum(1)) if v else s._d.pop("horizontal", None))

    @property
    def origin(self):
        """(shape index, node index) of the node the hint sits on."""
        o = _plain(self._d.get("origin"))
        return tuple(o) if isinstance(o, list) else None

    @origin.setter
    def origin(self, value):
        self._d["origin"] = [_fnum(int(v)) for v in value]

    def __repr__(self):
        return "<GSHint %s %s %s>" % (self.type, self.name or "", self.origin)


class GSAnnotation(_Wrapper):
    def __init__(self, _d=None, _layer=None):
        self._d = _d if _d is not None else {"type": "Text"}
        self.parent = _layer

    type = property(lambda s: s._d.get("type"), lambda s, v: s._d.__setitem__("type", str(v)))
    text = property(lambda s: s._d.get("text"), lambda s, v: s._d.__setitem__("text", str(v)))
    angle = property(lambda s: _plain(s._d.get("angle", 0)), lambda s, v: s._d.__setitem__("angle", _fnum(v)))
    width = property(lambda s: _plain(s._d.get("width", 100)), lambda s, v: s._d.__setitem__("width", _fnum(v)))

    @property
    def position(self):
        p = _plain(self._d.get("pos") or [0, 0])
        return NSPoint(p[0], p[1])

    @position.setter
    def position(self, pt):
        self._d["pos"] = [_fnum(pt[0]), _fnum(pt[1])]

    def __repr__(self):
        return "<GSAnnotation %s %s>" % (self.type, self.text or "")
"""#
}
