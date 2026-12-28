def apply(glyph, layer, gesture, edit):
    x0, y0 = gesture["start"]
    x1, y1 = gesture["end"]
    if (x0, y0) == (x1, y1):
        x0, x1 = x0 - 20, x0 + 20
        y0, y1 = y0 - 20, y0 + 20
    if x0 == x1 or y0 == y1:
        return
    left, right = sorted((x0, x1))
    bottom, top = sorted((y0, y1))
    mid_x, mid_y = (left + right) / 2, (bottom + top) / 2
    edit.path([(left, mid_y), (mid_x, bottom), (right, mid_y), (mid_x, top)])
