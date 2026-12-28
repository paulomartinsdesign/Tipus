/// Second half of the `TipusApp` Python module: layers, glyphs, masters,
/// font and the `Glyphs` application object.
enum ScriptModuleFont {
    static let source = #"""


def _empty_layer(layer_id, width=600):
    return {"extra": {}, "layerId": layer_id, "metricsKeys": {}, "width": float(width),
            "paths": [], "components": [], "anchors": []}


class _Anchors(_List):
    def __getitem__(self, key):
        if isinstance(key, str):
            for d in self._items:
                if d["name"] == key:
                    return self._wrap(d)
            return None
        return _List.__getitem__(self, key)

    def __setitem__(self, key, value):
        if isinstance(key, str):
            value.name = key
            for i, d in enumerate(self._items):
                if d["name"] == key:
                    self._items[i] = value._d
                    return
            self._items.append(value._d)
        else:
            _List.__setitem__(self, key, value)

    def __delitem__(self, key):
        if isinstance(key, str):
            self._items[:] = [d for d in self._items if d["name"] != key]
        else:
            _List.__delitem__(self, key)


def _metrics_key(attr):
    def get(self):
        return self._d.setdefault("metricsKeys", {}).get(attr)

    def set(self, value):
        keys = self._d.setdefault("metricsKeys", {})
        if value is None:
            keys.pop(attr, None)
        else:
            keys[attr] = value
    return property(get, set)


class GSLayer(_Wrapper):
    def __init__(self, _d=None, _glyph=None):
        self._d = _d if _d is not None else _empty_layer("")
        self.parent = _glyph

    layerId = property(lambda s: s._d["layerId"])
    width = property(lambda s: _n(s._d["width"]), lambda s, v: s._d.__setitem__("width", float(v)))
    leftMetricsKey = _metrics_key("left")
    rightMetricsKey = _metrics_key("right")
    widthMetricsKey = _metrics_key("width")

    @property
    def associatedMasterId(self):
        return self._d.get("associatedMasterId") or self._d["layerId"]

    @property
    def isMasterLayer(self):
        return not self._d.get("associatedMasterId")

    @property
    def master(self):
        font = self.parent and self.parent.parent
        return font.masters[self.associatedMasterId] if font else None

    @property
    def name(self):
        if self._d.get("name") is None and self.isMasterLayer and self.master:
            return self.master.name
        return self._d.get("name")

    @name.setter
    def name(self, value):
        self._d["name"] = value

    @property
    def paths(self):
        return _List(self._d["paths"], lambda d: GSPath(_d=d, _layer=self), lambda p: p._d, owner=self)

    @paths.setter
    def paths(self, paths):
        self._d["paths"] = [p._d for p in paths]

    @property
    def components(self):
        return _List(self._d["components"], lambda d: GSComponent(_d=d, _layer=self), lambda c: c._d, owner=self)

    @components.setter
    def components(self, components):
        self._d["components"] = [c._d for c in components]

    @property
    def anchors(self):
        return _Anchors(self._d["anchors"], lambda d: GSAnchor(_d=d, _layer=self), lambda a: a._d, owner=self)

    @anchors.setter
    def anchors(self, anchors):
        self._d["anchors"] = [a._d for a in anchors]

    @property
    def hints(self):
        return _ExtraList(self._d["extra"], "hints", lambda d: GSHint(_d=d, _layer=self), lambda h: h._d, owner=self)

    @property
    def annotations(self):
        return _ExtraList(self._d["extra"], "annotations", lambda d: GSAnnotation(_d=d, _layer=self), lambda a: a._d,
                          owner=self)

    @property
    def shapes(self):
        return list(self.paths) + list(self.components)

    def clear(self):
        self._d["paths"], self._d["components"], self._d["anchors"] = [], [], []

    def _decomposed(self, depth=0):
        """Node lists (and closed flags) with components moved into place."""
        out = [(p["nodes"], p["closed"]) for p in self._d["paths"]]
        font = self.parent and self.parent.parent
        if not font or depth > 8:
            return out
        for c in self._d["components"]:
            ref = font.glyphs[c["ref"]]
            if ref is None:
                continue
            layer = ref.layers[self.layerId] or ref.layers[self.associatedMasterId]
            if layer is None:
                continue
            t = c["transform"]
            for nodes, closed in layer._decomposed(depth + 1):
                moved = [dict(n, x=t[0] * n["x"] + t[2] * n["y"] + t[4], y=t[1] * n["x"] + t[3] * n["y"] + t[5])
                         for n in nodes]
                out.append((moved, closed))
        return out

    @property
    def bounds(self):
        pts = []
        for nodes, closed in self._decomposed():
            pts += _points_bounds(nodes, closed)
        return _rect(pts)

    @property
    def LSB(self):
        b = self.bounds
        return _n(b.origin.x) if b else 0

    @LSB.setter
    def LSB(self, value):
        b = self.bounds
        if b:
            self.applyTransform((1, 0, 0, 1, float(value) - b.origin.x, 0), anchors=True)
            self.width = self._d["width"] + float(value) - b.origin.x

    @property
    def RSB(self):
        b = self.bounds
        return _n(self._d["width"] - b.origin.x - b.size.width) if b else _n(self._d["width"])

    @RSB.setter
    def RSB(self, value):
        b = self.bounds
        if b:
            self.width = b.origin.x + b.size.width + float(value)

    def applyTransform(self, t, anchors=True):
        for p in self.paths:
            p.applyTransform(t)
        for c in self._d["components"]:
            a, b, cc, d, tx, ty = c["transform"]
            c["transform"] = [t[0] * a + t[2] * b, t[1] * a + t[3] * b, t[0] * cc + t[2] * d, t[1] * cc + t[3] * d,
                              t[0] * tx + t[2] * ty + t[4], t[1] * tx + t[3] * ty + t[5]]
        if anchors:
            for an in self._d["anchors"]:
                x, y = an["x"], an["y"]
                an["x"], an["y"] = t[0] * x + t[2] * y + t[4], t[1] * x + t[3] * y + t[5]

    def removeOverlap(self, checkSelection=False):
        _native("removeOverlap", self._d)

    def correctPathDirection(self):
        _native("correctPathDirection", self._d)

    def addNodesAtExtremes(self, force=False, checkSelection=False):
        _native("addNodesAtExtremes", self._d)

    def cleanUpPaths(self):
        _native("cleanUpPaths", self._d)

    def roundCoordinates(self):
        for p in self._d["paths"]:
            for node in p["nodes"]:
                node["x"], node["y"] = _round(node["x"]), _round(node["y"])
        for c in self._d["components"]:
            c["transform"][4], c["transform"][5] = _round(c["transform"][4]), _round(c["transform"][5])
        for a in self._d["anchors"]:
            a["x"], a["y"] = _round(a["x"]), _round(a["y"])

    def decomposeComponents(self):
        own = len(self._d["paths"])
        nodes = self._decomposed()[own:]
        self._d["paths"] += [{"extra": {}, "closed": closed, "nodes": n} for n, closed in nodes]
        self._d["components"] = []

    def __repr__(self):
        glyph = self.parent.name if self.parent else "?"
        return '<GSLayer "%s" (%s)>' % (self.name, glyph)


class _Layers(_List):
    def __getitem__(self, key):
        if isinstance(key, str):
            for d in self._items:
                if d["layerId"] == key:
                    return self._wrap(d)
            return None
        return _List.__getitem__(self, key)


class GSGlyph(_Wrapper):
    def __init__(self, name=None, _d=None, _font=None):
        self._d = _d if _d is not None else {"extra": {}, "name": name or "newGlyph", "export": True,
                                             "layers": [], "metricsKeys": {}}
        self.parent = _font

    name = property(lambda s: s._d["name"], lambda s, v: s._d.__setitem__("name", v))
    export = property(lambda s: s._d["export"], lambda s, v: s._d.__setitem__("export", bool(v)))
    leftKerningGroup = property(lambda s: s._d.get("leftKerningGroup"), lambda s, v: s._set("leftKerningGroup", v))
    rightKerningGroup = property(lambda s: s._d.get("rightKerningGroup"), lambda s, v: s._set("rightKerningGroup", v))
    leftMetricsKey = _metrics_key("left")
    rightMetricsKey = _metrics_key("right")
    widthMetricsKey = _metrics_key("width")
    category = _extra_property("category")
    subCategory = _extra_property("subCategory")
    script = _extra_property("script")
    productionName = _extra_property("production")
    color = _extra_property("color")
    note = _extra_property("note")

    @property
    def userData(self):
        return self._d.setdefault("extra", {}).setdefault("userData", {})

    def _set(self, key, value):
        if value is None:
            self._d.pop(key, None)
        else:
            self._d[key] = value

    @property
    def unicode(self):
        u = self._d.get("unicode")
        return "%04X" % u if u is not None else None

    @unicode.setter
    def unicode(self, value):
        self._set("unicode", int(value, 16) if isinstance(value, str) else value)
        self._d.get("extra", {}).pop("unicode", None)

    @property
    def unicodes(self):
        u, extra = self._d.get("unicode"), self._d.get("extra", {}).get("unicode")
        if u is None:
            return []
        codes = [int(_plain(x)) for x in extra] if isinstance(extra, list) else []
        return ["%04X" % c for c in (codes if len(codes) > 1 and codes[0] == u else [u])]

    @unicodes.setter
    def unicodes(self, values):
        codes = []
        for v in values or []:
            c = int(v, 16) if isinstance(v, str) else int(v)
            if c not in codes:
                codes.append(c)
        self._set("unicode", codes[0] if codes else None)
        extra = self._d.setdefault("extra", {})
        if len(codes) > 1:
            extra["unicode"] = [{"$number": str(c)} for c in codes]
        else:
            extra.pop("unicode", None)

    @property
    def string(self):
        u = self._d.get("unicode")
        return chr(u) if u is not None else None

    @property
    def layers(self):
        return _Layers(self._d["layers"], lambda d: GSLayer(_d=d, _glyph=self), lambda l: l._d, owner=self)

    def __repr__(self):
        return '<GSGlyph "%s" with %d layers>' % (self.name, len(self._d["layers"]))


class _Simple(_Wrapper):
    def __init__(self, _d, _font=None):
        self._d, self.parent = _d, _font

    name = property(lambda s: s._d["name"], lambda s, v: s._d.__setitem__("name", v))


class GSFontMaster(_Simple):
    id = property(lambda s: s._d["id"])
    ascender = property(lambda s: _n(s._d["ascender"]), lambda s, v: s._d.__setitem__("ascender", float(v)))
    descender = property(lambda s: _n(s._d["descender"]), lambda s, v: s._d.__setitem__("descender", float(v)))
    xHeight = property(lambda s: _n(s._d["xHeight"]), lambda s, v: s._d.__setitem__("xHeight", float(v)))
    capHeight = property(lambda s: _n(s._d["capHeight"]), lambda s, v: s._d.__setitem__("capHeight", float(v)))
    axes = property(lambda s: [_n(v) for v in s._d["axesValues"]],
                    lambda s, v: s._d.__setitem__("axesValues", [float(x) for x in v]))

    @property
    def customParameters(self):
        return _CustomParameters(self._d.setdefault("extra", {}))

    @property
    def userData(self):
        return self._d.setdefault("extra", {}).setdefault("userData", {})

    def __repr__(self):
        return '<GSFontMaster "%s">' % self.name


class GSInstance(_Simple):
    active = property(lambda s: s._d["active"], lambda s, v: s._d.__setitem__("active", bool(v)))
    axes = GSFontMaster.axes
    customParameters = GSFontMaster.customParameters
    weightClass = _extra_property("weightClass")
    widthClass = _extra_property("widthClass")
    isBold = property(lambda s: bool(_plain(s._d.get("extra", {}).get("isBold", {"$number": "0"}))),
                      lambda s, v: s._d.setdefault("extra", {}).__setitem__("isBold", _file(bool(v))))
    isItalic = property(lambda s: bool(_plain(s._d.get("extra", {}).get("isItalic", {"$number": "0"}))),
                        lambda s, v: s._d.setdefault("extra", {}).__setitem__("isItalic", _file(bool(v))))

    def __repr__(self):
        return '<GSInstance "%s">' % self.name


class GSAxis(_Simple):
    axisTag = property(lambda s: s._d["tag"], lambda s, v: s._d.__setitem__("tag", v))
    hidden = property(lambda s: s._d["hidden"], lambda s, v: s._d.__setitem__("hidden", bool(v)))


class GSFeature(_Simple):
    def __init__(self, name="", code="", _d=None, _font=None, key="tag"):
        self._key = key
        _Simple.__init__(self, _d if _d is not None else {"extra": {}, key: name, "code": code,
                                                          "automatic": False, "disabled": False}, _font)

    name = property(lambda s: s._d[s._key], lambda s, v: s._d.__setitem__(s._key, v))
    code = property(lambda s: s._d["code"], lambda s, v: s._d.__setitem__("code", v))
    automatic = property(lambda s: s._d["automatic"], lambda s, v: s._d.__setitem__("automatic", bool(v)))
    active = property(lambda s: not s._d["disabled"], lambda s, v: s._d.__setitem__("disabled", not v))


def GSClass(name="", code=""):
    return GSFeature(name, code, key="name")


GSFeaturePrefix = GSClass


class _Named(_List):
    def __init__(self, items, wrap, unwrap, key, on_add=None, owner=None):
        _List.__init__(self, items, wrap, unwrap, on_add, owner)
        self._key = key

    def __getitem__(self, key):
        if isinstance(key, str):
            for d in self._items:
                if d.get(self._key) == key:
                    return self._wrap(d)
            if self._key == "name" and len(key) == 1:   # a glyph by its character
                for d in self._items:
                    if d.get("unicode") == ord(key):
                        return self._wrap(d)
            return None
        return _List.__getitem__(self, key)

    def __delitem__(self, key):
        if isinstance(key, str):
            self._items[:] = [d for d in self._items if d.get(self._key) != key]
        else:
            _List.__delitem__(self, key)
"""#
}
