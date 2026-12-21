# Shrnk's icon, drawn as a sibling of Ricochet 34's "Night" icon: the same near-black tile,
# hairline edge, top light and white bar, and the same two-tone blue ribbon strokes.
# Ricochet's glyph bounces off a bar; this one presses down onto it from both sides.
import os, sys, cairocffi as cairo
from PIL import Image

def hexrgb(h): h = h.lstrip('#'); return tuple(int(h[i:i+2], 16)/255 for i in (0, 2, 4))

def lin(x1, y1, x2, y2, stops):
    g = cairo.LinearGradient(x1, y1, x2, y2)
    for off, col, *a in stops:
        r, gg, b = hexrgb(col); g.add_color_stop_rgba(off, r, gg, b, a[0] if a else 1)
    return g

def rrect(ctx, x, y, w, h, r):
    ctx.new_sub_path()
    ctx.arc(x + w - r, y + r, r, -1.5708, 0); ctx.arc(x + w - r, y + h - r, r, 0, 1.5708)
    ctx.arc(x + r, y + h - r, r, 1.5708, 3.1416); ctx.arc(x + r, y + r, r, 3.1416, 4.7124); ctx.close_path()

def draw(S):
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, S, S)
    ctx = cairo.Context(surf); ctx.scale(S/100, S/100)   # Ricochet's icon is drawn on a 100 x 100 grid
    small = S <= 24
    # tile
    rrect(ctx, 0, 0, 100, 100, 22); ctx.set_source(lin(0, 0, 0, 100, [(0, '#1f1f26'), (1, '#0c0c0f')])); ctx.fill()
    rrect(ctx, 0, 0, 100, 100, 22); ctx.set_source(lin(0, 0, 0, 100, [(0, '#ffffff', .16), (.5, '#ffffff', 0)]))
    ctx.save(); ctx.clip(); ctx.paint_with_alpha(.35); ctx.restore()
    rrect(ctx, .5, .5, 99, 99, 21.5); ctx.set_source_rgba(1, 1, 1, .10); ctx.set_line_width(1); ctx.stroke()
    # the bar (Ricochet's is at the top; here it's what everything presses down to)
    bh = 6 if small else 4.5
    rrect(ctx, 34, 50 - bh/2, 32, bh, bh/2); ctx.set_source_rgb(*hexrgb('#f4f4f7')); ctx.fill()   # Ricochet's bar: 32 x 4.5
    # two chevrons, each a folded ribbon: deep blue on one side, bright on the other
    lw = 13 if small else 11.5
    ctx.set_line_cap(cairo.LINE_CAP_ROUND); ctx.set_line_width(lw)
    # Ricochet leaves 3.75 between the bottom of its bar and the top edge of the stroke; same here, on both sides
    gap = bh/2 + 3.75 + lw/2
    w, h = 16.5, 13
    for d in (-1, 1):
        tip = 50 + d * gap; end = tip + d * h
        ctx.move_to(50 - w, end); ctx.line_to(50, tip)
        ctx.set_source(lin(0, end, 0, tip, [(0, '#1f47c4'), (1, '#3b74f5')])); ctx.stroke()
        ctx.move_to(50, tip); ctx.line_to(50 + w, end)
        ctx.set_source(lin(0, tip, 0, end, [(0, '#5b97ff'), (1, '#a9cbff')])); ctx.stroke()
    return Image.frombuffer('RGBA', (S, S), bytes(surf.get_data()), 'raw', 'BGRa', 0, 1)

sizes = [16, 20, 24, 32, 40, 48, 64, 96, 128, 256]
frames = {s: draw(s) for s in sizes}
frames[256].save('icon.png')
frames[256].save('icon.ico', sizes=[(s, s) for s in sizes], append_images=[frames[s] for s in sizes if s != 256])

if __name__ == '__main__' and len(sys.argv) > 1 and os.path.exists(sys.argv[1]):
    # optional: python3 draw_icon.py ricochet_icon.png  -> sheet.png comparing the two on dark and light
    ric = Image.open(sys.argv[1]).convert('RGBA')
    sheet = Image.new('RGBA', (980, 400), (24, 24, 27, 255)); sheet.paste(Image.new('RGBA', (980, 120), (243, 243, 243, 255)), (0, 280))
    sheet.alpha_composite(ric.resize((256, 256), Image.LANCZOS), (10, 10)); sheet.alpha_composite(frames[256], (286, 10))
    x = 570
    for s in [64, 48, 32, 24, 16]:
        sheet.alpha_composite(frames[s], (x, 10)); sheet.alpha_composite(ric.resize((s, s), Image.LANCZOS), (x, 90))
        sheet.alpha_composite(frames[s], (x, 300)); x += s + 18
    sheet.save('sheet.png')
