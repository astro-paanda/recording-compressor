import math, cairocffi as cairo
from PIL import Image

def squircle(ctx, x, y, w, h, n=5.0, steps=720):
    cx, cy, a, b = x + w/2, y + h/2, w/2, h/2
    for i in range(steps + 1):
        t = 2*math.pi*i/steps
        ct, st = math.cos(t), math.sin(t)
        px = cx + a*math.copysign(abs(ct)**(2/n), ct)
        py = cy + b*math.copysign(abs(st)**(2/n), st)
        (ctx.move_to if i == 0 else ctx.line_to)(px, py)
    ctx.close_path()

def rounded_triangle(ctx, pts, r):
    # polygon with rounded corners
    n = len(pts)
    for i in range(n):
        p0, p1, p2 = pts[i-1], pts[i], pts[(i+1) % n]
        v1 = (p0[0]-p1[0], p0[1]-p1[1]); v2 = (p2[0]-p1[0], p2[1]-p1[1])
        l1, l2 = math.hypot(*v1), math.hypot(*v2)
        a = (p1[0]+v1[0]/l1*r, p1[1]+v1[1]/l1*r); b = (p1[0]+v2[0]/l2*r, p1[1]+v2[1]/l2*r)
        (ctx.move_to if i == 0 else ctx.line_to)(*a)
        ctx.curve_to(p1[0], p1[1], p1[0], p1[1], *b)
    ctx.close_path()

def draw(size, simple=False):
    S = size
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, S, S)
    ctx = cairo.Context(surf); ctx.scale(S/1024, S/1024)
    pad = 56 if S >= 48 else 32
    # soft shadow under the tile
    if S >= 48:
        for i, al in enumerate([0.05, 0.05, 0.05, 0.04]):
            squircle(ctx, pad - 6 + i*2, pad + 10 + i*6, 1024 - 2*pad + 12 - i*4, 1024 - 2*pad - i*4)
            ctx.set_source_rgba(0, 0, 0, al); ctx.fill()
    # tile: Ricochet's blue, lit from the top
    squircle(ctx, pad, pad, 1024 - 2*pad, 1024 - 2*pad)
    g = cairo.LinearGradient(0, pad, 0, 1024 - pad)
    g.add_color_stop_rgb(0, 0x5c/255, 0x9e/255, 0xff/255)
    g.add_color_stop_rgb(0.55, 0x3e/255, 0x86/255, 0xf7/255)
    g.add_color_stop_rgb(1, 0x1e/255, 0x5e/255, 0xdb/255)
    ctx.set_source(g); ctx.fill_preserve()
    if S >= 48:
        # thin top highlight and edge, like Ricochet's glass edges
        ctx.save(); ctx.clip()
        hl = cairo.LinearGradient(0, pad, 0, pad + 380)
        hl.add_color_stop_rgba(0, 1, 1, 1, 0.20); hl.add_color_stop_rgba(1, 1, 1, 1, 0)
        ctx.set_source(hl); ctx.paint(); ctx.restore()
        squircle(ctx, pad + 3, pad + 3, 1024 - 2*pad - 6, 1024 - 2*pad - 6)
        ctx.set_source_rgba(1, 1, 1, 0.16); ctx.set_line_width(6); ctx.stroke()
    else:
        ctx.new_path()

    white = (1, 1, 1)
    cx = cy = 512
    # play symbol: the video
    tri_h = 290 if not simple else 420
    tri_w = tri_h * 0.88
    x0 = cx - tri_w*0.40
    pts = [(x0, cy - tri_h/2), (x0, cy + tri_h/2), (x0 + tri_w, cy)]
    if S >= 48:
        ctx.save(); ctx.translate(0, 10)
        rounded_triangle(ctx, pts, 52); ctx.set_source_rgba(0, 0, 0.25, 0.22); ctx.fill(); ctx.restore()
    rounded_triangle(ctx, pts, 52 if not simple else 64)
    ctx.set_source_rgb(*white); ctx.fill()
    if not simple:
        # chevrons squeezing in from both sides: the compression
        ctx.set_line_cap(cairo.LINE_CAP_ROUND); ctx.set_line_join(cairo.LINE_JOIN_ROUND)
        ctx.set_line_width(54)
        ctx.set_source_rgba(1, 1, 1, 0.92)
        for side in (-1, 1):
            tip_x = cx + side*262
            arm = 78
            ctx.move_to(tip_x + side*arm*0.85, cy - arm)
            ctx.line_to(tip_x, cy)
            ctx.line_to(tip_x + side*arm*0.85, cy + arm)
            ctx.stroke()
    return Image.frombuffer('RGBA', (S, S), bytes(surf.get_data()), 'raw', 'BGRA', 0, 1)

sizes = [16, 20, 24, 32, 40, 48, 64, 96, 128, 256]
frames = {s: draw(s, simple=(s <= 24)) for s in sizes}
big = draw(1024)
big.save('icon_1024.png'); frames[256].save('icon.png')
frames[256].save('icon.ico', sizes=[(s, s) for s in sizes], append_images=[frames[s] for s in sizes if s != 256])
# contact sheet on light and dark backgrounds
sheet = Image.new('RGBA', (900, 330), (32, 32, 32, 255))
light = Image.new('RGBA', (900, 110), (243, 243, 243, 255)); sheet.paste(light, (0, 220))
x = 10
for s in [256, 64, 48, 32, 24, 16]:
    im = frames[s]
    sheet.alpha_composite(im, (x, 10))
    if s <= 64: sheet.alpha_composite(im, (x, 230))
    x += s + 20
sheet.save('sheet.png')
print('ok')
