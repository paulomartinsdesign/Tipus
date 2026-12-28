"""Writes CornerTest.glyphs: corner components of several kinds, two masters.

Usage: python3 make_corner_test.py CornerTest.glyphs
"""
import sys
M = ["m01", "m02"]

def path(nodes, closed=True):
    s = ",\n".join("(%g,%g,%s)" % n for n in nodes)
    return "{\nclosed = %d;\nnodes = (\n%s\n);\n}" % (1 if closed else 0, s)

def comp(ref, x=0, y=0):
    return "{\nref = %s;\npos = (%g,%g);\n}" % (ref, x, y)

def hint(name, shape, node, options=None, scale=None):
    s = "{\nname = %s;\norigin = (%d,%d);\ntype = Corner;\n" % (name, shape, node)
    if options is not None: s += "options = %d;\n" % options
    if scale: s += "scale = (%g,%g);\n" % scale
    return s + "}"

def anchors(items):
    return ",\n".join("{\nname = %s;\npos = (%g,%g);\n}" % a for a in items)

def layer(mid, width, shapes, hints=(), anchs=()):
    s = "{\nlayerId = %s;\n" % mid
    if anchs: s += "anchors = (\n%s\n);\n" % anchors(anchs)
    if hints: s += "hints = (\n%s\n);\n" % ",\n".join(hints)
    s += "shapes = (\n%s\n);\nwidth = %g;\n}" % (",\n".join(shapes), width)
    return s

def glyph(name, layers, unicode=None, export=True):
    s = "{\nglyphname = %s;\n" % name
    if not export: s += "export = 0;\n"
    s += "layers = (\n%s\n);\n" % ",\n".join(layers)
    if unicode: s += "unicode = %d;\n" % unicode
    return s + "}"

glyphs = []
# Corner glyphs (one per master, the bold one bigger)
for name, make in [
    ("_corner.serif", lambda k: [path([(0, 50*k, "l"), (-20*k, 20*k, "l"), (-20*k, 0, "l"), (50*k, 0, "l")], False)]),
    ("_corner.curvy", lambda k: [path([(0, 60*k, "l"), (0, 30*k, "o"), (-15*k, 0, "o"), (-30*k, 0, "c"), (40*k, 0, "l")], False)]),
    ("_corner.trap", lambda k: [path([(-30*k, 0, "l"), (-10*k, -20*k, "l"), (10*k, -20*k, "l"), (30*k, 0, "l")], False)]),
]:
    glyphs.append(glyph(name, [layer(m, 0, make(1 + i)) for i, m in enumerate(M)], export=False))
glyphs.append(glyph("_corner.anch", [layer(m, 0,
    [path([(0, 40, "l"), (-25, 25, "l"), (-25, -5, "l"), (40, -5, "l")], False)],
    anchs=[("left", -3, 40), ("right", 40, -2), ("origin", 0, 0)]) for m in M], export=False))

def stem(k):
    w = 80 + 60 * k
    return [(0, 0, "l"), (w, 0, "l"), (w, 700, "l"), (0, 700, "l")]

def bowl(k):
    w = 300 + 100 * k
    return [(250, 0, "c"), (400, 0, "o"), (500, 150, "o"), (500, 350, "c"), (500, 550, "o"), (400, 700, "o"),
            (250, 700, "c"), (100, 700, "o"), (0, 550, "o"), (0, 350, "c"), (0, 150, "o"), (100, 0, "o")]

def dee(k):
    return [(0, 0, "l"), (200, 0, "l"), (350 + 40*k, 0, "o"), (450, 150, "o"), (450, 350, "c"),
            (450, 550, "o"), (350 + 40*k, 700, "o"), (200, 700, "c"), (0, 700, "l")]

host = [
    ("H", 72, lambda k: [path(stem(k))], [("_corner.serif", 0, 0, None, None), ("_corner.serif", 0, 1, 1, None)]),
    ("I", 73, lambda k: [path(stem(k))], [("_corner.serif", 0, 0, 2, None), ("_corner.serif", 0, 3, None, (-1, 1))]),
    ("D", 68, lambda k: [path(dee(k))], [("_corner.curvy", 0, 1, None, None), ("_corner.serif", 0, 7, 0, None), ("_corner.trap", 0, 4, 4, None)]),
    ("E", 69, lambda k: [comp("I", 600), path(stem(k))], [("_corner.anch", 1, 0, None, None), ("_corner.anch", 1, 1, 1, (1, -1))]),
    ("O", 79, lambda k: [path(bowl(k))], [("_corner.trap", 0, 3, 2, None)]),
]
for name, uni, shapes, hs in host:
    glyphs.append(glyph(name, [layer(m, 600, shapes(i), [hint(*h) for h in hs]) for i, m in enumerate(M)], uni))

font = """{
.appVersion = "3260";
.formatVersion = 3;
axes = (
{
name = Weight;
tag = wght;
}
);
familyName = "Corner Test";
fontMaster = (
{
axesValues = (100);
id = m01;
metricValues = (
{
pos = 800;
},
{
pos = 700;
},
{
pos = 500;
},
{
},
{
pos = -200;
}
);
name = Light;
},
{
axesValues = (200);
id = m02;
metricValues = (
{
pos = 800;
},
{
pos = 700;
},
{
pos = 500;
},
{
},
{
pos = -200;
}
);
name = Bold;
}
);
glyphs = (
%s
);
instances = (
{
axesValues = (100);
name = Light;
},
{
axesValues = (150);
name = Medium;
},
{
axesValues = (200);
name = Bold;
}
);
metrics = (
{
type = ascender;
},
{
type = "cap height";
},
{
type = "x-height";
},
{
type = baseline;
},
{
type = descender;
}
);
unitsPerEm = 1000;
versionMajor = 1;
versionMinor = 0;
}
""" % ",\n".join(glyphs)
open(sys.argv[1], "w").write(font)
