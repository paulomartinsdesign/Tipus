def draw(glyph, layer, canvas):
    width = layer["width"]
    y = -65
    color = 0xac167d
    canvas.line(0, y, width, y, color)
    for x in (0, width):
        canvas.circle(x, y, 8, color)
    canvas.text(0, y + 12, f"{glyph} · {width:g} u", color)
