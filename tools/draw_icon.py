# Recording Compressor's icon, drawn to sit beside Ricochet's: the same flat blue tile and corner,
# and a white glyph made the same way (one thin bar, thick strokes with round ends).
import cairocffi as cairo
from PIL import Image

BLUE = (0x14/255, 0x73/255, 0xE6/255)   # Ricochet's icon blue

def draw(S):
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, S, S)
    ctx = cairo.Context(surf); ctx.scale(S/1024, S/1024)
    small = S <= 32
    # tile: same inset and corner as Ricochet's
    x0, r = 32, 176
    x1 = 1024 - x0
    ctx.new_sub_path()
    ctx.arc(x1 - r, x0 + r, r, -1.5708, 0); ctx.arc(x1 - r, x1 - r, r, 0, 1.5708)
    ctx.arc(x0 + r, x1 - r, r, 1.5708, 3.1416); ctx.arc(x0 + r, x0 + r, r, 3.1416, 4.7124)
    ctx.close_path(); ctx.set_source_rgb(*BLUE); ctx.fill()

    ctx.set_source_rgb(1, 1, 1)
    ctx.set_line_cap(cairo.LINE_CAP_ROUND); ctx.set_line_join(cairo.LINE_JOIN_ROUND)
    thin, thick = (78, 132) if small else (40, 100)
    # the thin bar: the line everything is pressed down to
    # (like Ricochet's bar it's see-through white, set into the tile rather than painted on it)
    ctx.set_line_width(thin)
    ctx.save(); ctx.set_operator(cairo.OPERATOR_SOURCE); ctx.set_source_rgba(1, 1, 1, 150/255)
    ctx.move_to(238, 512); ctx.line_to(786, 512); ctx.stroke(); ctx.restore()
    ctx.set_source_rgb(1, 1, 1)
    # two thick chevrons pressing in from above and below
    ctx.set_line_width(thick)
    gap = 104 if small else 92      # distance from the bar to each chevron's tip
    w, h = (226, 168) if small else (232, 172)
    for d in (-1, 1):
        tip = 512 + d * gap
        ctx.move_to(512 - w, tip + d * h); ctx.line_to(512, tip); ctx.line_to(512 + w, tip + d * h); ctx.stroke()
    return Image.frombuffer('RGBA', (S, S), bytes(surf.get_data()), 'raw', 'BGRa', 0, 1)

sizes = [16, 20, 24, 32, 40, 48, 64, 96, 128, 256]
frames = {s: draw(s) for s in sizes}
frames[256].save('icon.png')
frames[256].save('icon.ico', sizes=[(s, s) for s in sizes], append_images=[frames[s] for s in sizes if s != 256])

import os, sys
if __name__ == '__main__' and len(sys.argv) > 1 and os.path.exists(sys.argv[1]):
    # optional: python3 draw_icon.py ricochet_icon.png  -> sheet.png comparing the two on dark and light
    ric = Image.open(sys.argv[1]).convert('RGBA')
    sheet = Image.new('RGBA', (980, 400), (32, 32, 32, 255)); sheet.paste(Image.new('RGBA', (980, 120), (243, 243, 243, 255)), (0, 280))
    sheet.alpha_composite(ric.resize((256, 256), Image.LANCZOS), (10, 10)); sheet.alpha_composite(frames[256], (286, 10))
    x = 570
    for s in [64, 48, 32, 24, 16]:
        sheet.alpha_composite(frames[s], (x, 10)); sheet.alpha_composite(ric.resize((s, s), Image.LANCZOS), (x, 90))
        sheet.alpha_composite(frames[s], (x, 300)); x += s + 18
    sheet.save('sheet.png')
