"""Draws Pladder's logo: a crayon fish, drawn like a kid would, talking ("bla bla").
Everything is generated with seeded jitter so it's reproducible:  python3 make_logo.py
Writes logo.svg (fish + speech bubble, transparent), icon.svg (app icon on paper), menubar.svg."""
import math, random
from pathlib import Path

OUT = Path(__file__).parent
rnd = random.Random(7)
INK = "#1E1E22"


def noise1d(n, amp, smooth=6):
    """Low-frequency wobble: random knots, cosine-interpolated."""
    knots = [rnd.uniform(-amp, amp) for _ in range(n // smooth + 3)]
    out = []
    for i in range(n):
        k, f = divmod(i / smooth, 1)
        k = int(k); f = (1 - math.cos(f * math.pi)) / 2
        out.append(knots[k] * (1 - f) + knots[k + 1] * f)
    return out


def smooth_path(pts, closed=False):
    """Catmull-Rom through points → cubic Béziers."""
    if closed:
        pts = pts[-1:] + pts + pts[:2]
    else:
        pts = pts[:1] + pts + pts[-1:]
    d = f"M{pts[1][0]:.1f},{pts[1][1]:.1f}"
    for i in range(1, len(pts) - 2):
        p0, p1, p2, p3 = pts[i - 1], pts[i], pts[i + 1], pts[i + 2]
        c1 = (p1[0] + (p2[0] - p0[0]) / 6, p1[1] + (p2[1] - p0[1]) / 6)
        c2 = (p2[0] - (p3[0] - p1[0]) / 6, p2[1] - (p3[1] - p1[1]) / 6)
        d += f" C{c1[0]:.1f},{c1[1]:.1f} {c2[0]:.1f},{c2[1]:.1f} {p2[0]:.1f},{p2[1]:.1f}"
    return d + (" Z" if closed else "")


def wobbly(points, amp=4.0, closed=True, overshoot=0):
    """Hand-tremble a polyline (normal-direction noise). overshoot>0 lets the line run past its start,
    like a kid who doesn't quite meet the start point."""
    n = len(points)
    w = noise1d(n + overshoot, amp)
    out = []
    for i in range(n + overshoot):
        x, y = points[i % n]
        a, b = points[(i - 1) % n], points[(i + 1) % n]
        nx, ny = -(b[1] - a[1]), b[0] - a[0]
        L = math.hypot(nx, ny) or 1
        out.append((x + nx / L * w[i], y + ny / L * w[i]))
    return smooth_path(out, closed=closed and overshoot == 0)


def ellipse_pts(cx, cy, rx, ry, n=48, egg=0.0, t0=0.0, lump=0.0):
    pts = []
    ph = [rnd.uniform(0, 6.3) for _ in range(3)]
    for i in range(n):
        t = t0 + 2 * math.pi * i / n
        r = 1 + lump * (0.6 * math.sin(2 * t + ph[0]) + 0.4 * math.sin(3 * t + ph[1]))
        pts.append((cx + rx * r * math.cos(t) * (1 + egg * math.cos(t)), cy + ry * r * math.sin(t)))
    return pts


def line_pts(pts, per=10):
    """Densify a polyline so the wobble has something to bend."""
    out = []
    for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
        for k in range(per):
            f = k / per
            out.append((x0 + (x1 - x0) * f, y0 + (y1 - y0) * f))
    out.append(pts[-1])
    return out


def scribble(clip_id, bbox, color, angle=-28, gap=24, width=13, opacity=0.95):
    """Back-and-forth crayon colouring, clipped (loosely) to a shape."""
    x0, y0, x1, y1 = bbox
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    R = math.hypot(x1 - x0, y1 - y0) / 2 + 20
    a = math.radians(angle)
    ux, uy, vx, vy = math.cos(a), math.sin(a), -math.sin(a), math.cos(a)
    pts, s, flip = [], -R, False
    while s <= R:
        e1 = (-R if not flip else R) + rnd.uniform(-12, 12)
        e2 = (R if not flip else -R) + rnd.uniform(-12, 12)
        for e in (e1,) if pts else (e1,):
            pts.append((cx + ux * e + vx * s, cy + uy * e + vy * s))
        pts.append((cx + ux * e2 + vx * (s + gap / 2), cy + uy * e2 + vy * (s + gap / 2)))
        s += gap + rnd.uniform(-6, 6)
        flip = not flip
    d = "M" + " L".join(f"{x:.1f},{y:.1f}" for x, y in pts)
    return (f'<path d="{d}" fill="none" stroke="{color}" stroke-width="{width}" stroke-linejoin="round" '
            f'stroke-linecap="round" opacity="{opacity}" clip-path="url(#{clip_id})" filter="url(#crayon)"/>')


def stroke(d, color=INK, w=11, extra=""):
    return (f'<path d="{d}" fill="none" stroke="{color}" stroke-width="{w}" stroke-linecap="round" '
            f'stroke-linejoin="round" filter="url(#crayon)" {extra}/>')


FILTERS = """
<filter id="crayon" x="-15%" y="-15%" width="130%" height="130%" color-interpolation-filters="sRGB">
  <feTurbulence type="fractalNoise" baseFrequency="0.04" numOctaves="2" seed="3" result="wob"/>
  <feDisplacementMap in="SourceGraphic" in2="wob" scale="5" xChannelSelector="R" yChannelSelector="G" result="d"/>
  <feTurbulence type="fractalNoise" baseFrequency="0.85" numOctaves="2" seed="11" result="grain"/>
  <feColorMatrix in="grain" type="matrix" values="0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  -3.2 0 0 0 2.35" result="mask"/>
  <feComposite in="d" in2="mask" operator="in"/>
</filter>
<filter id="paper" x="0" y="0" width="100%" height="100%">
  <feTurbulence type="fractalNoise" baseFrequency="0.6" numOctaves="3" seed="2" result="n"/>
  <feColorMatrix in="n" type="matrix" values="0 0 0 0 0.45  0 0 0 0 0.38  0 0 0 0 0.28  0 0 0 0.07 0"/>
  <feComposite in2="SourceGraphic" operator="in"/>
</filter>"""


def sketch(pts, closed=True, amp=5.0, w=11, passes=2, overshoot=6, color=INK):
    """Kid with a black crayon: goes round twice, never on the same line, never quite closing."""
    out = []
    for k in range(passes):
        off = (rnd.uniform(-5, 5), rnd.uniform(-5, 5))
        p = [(x + off[0], y + off[1]) for x, y in pts]
        out.append(stroke(wobbly(p, amp, closed=closed, overshoot=overshoot if closed else 0),
                          color=color, w=w if k == 0 else w * 0.55, extra=f'opacity="{1 if k == 0 else 0.7}"'))
    return out


def hatch(clip_id, bbox, angle, gap, w=6, opacity=0.8):
    return scribble(clip_id, bbox, INK, angle=angle, gap=gap, width=w, opacity=opacity)


def fish():
    """Black crayon only. Lopsided on purpose: humped back, saggy belly, one huge eye,
    a crooked open mouth with three teeth. The ugliness is in the drawing, the calm in the layout."""
    g = []
    # body: lopsided lemon, hump on the back, belly sagging toward the tail
    body = []
    for i in range(60):
        t = 2 * math.pi * i / 60
        rx, ry = 250, 165
        hump = 28 * max(0, -math.sin(t)) * max(0, math.cos(t + 1.2))   # back hump behind the head
        sag = 22 * max(0, math.sin(t)) * max(0, -math.cos(t))           # belly sags at the rear
        point = 1 + 0.16 * max(0, math.cos(t)) ** 3                     # pointy nose
        body.append((455 + rx * math.cos(t) * point, 585 + (ry + hump + sag) * math.sin(t)))
    body_d = smooth_path(body, closed=True)
    defs = f'<clipPath id="cb"><path d="{body_d}"/></clipPath>'
    # the classic kid fish: tail lines cross the body end instead of joining it
    tail = line_pts([(250, 545), (80, 420), (112, 585), (70, 760), (262, 640)], per=8)
    fin = line_pts([(340, 440), (372, 352), (430, 395), (470, 338), (540, 425)], per=8)
    belly_fin = line_pts([(395, 742), (410, 812), (462, 770)], per=8)
    # sparse hatching on the back only: shading, not colouring
    # a few loose shading strokes on the back only, each at its own angle
    for i in range(6):
        x = 330 + i * 42 + rnd.uniform(-8, 8)
        top, bot = 418 + abs(i - 2.5) * 10 + rnd.uniform(-6, 6), 520 + rnd.uniform(-25, 15)
        lean = rnd.uniform(18, 34)
        g.append(f'<path d="M{x:.0f},{top:.0f} L{x + lean:.0f},{bot:.0f}" stroke="{INK}" stroke-width="6" '
                 f'stroke-linecap="round" opacity="0.75" clip-path="url(#cb)" filter="url(#crayon)"/>')
    g += sketch(body, amp=6, w=13)
    g += sketch(tail, closed=False, amp=5, w=12)
    g += sketch(fin, closed=False, amp=4, w=11, passes=1)
    g += sketch(belly_fin, closed=False, amp=3, w=10, passes=1)
    # gill: one shaky arc
    g += sketch([(575 + 22 * math.sin(math.pi * i / 12), 500 + 165 * i / 12) for i in range(13)], closed=False, amp=3, w=9, passes=1)
    # scales: crosses and ticks, unevenly spread, like a kid who got bored halfway
    for (x, y, k) in [(380, 600, "x"), (430, 660, "v"), (330, 650, "x"), (470, 610, "v"), (305, 575, "v")]:
        if k == "x":
            g += sketch(line_pts([(x - 14, y - 14), (x + 14, y + 14)], 4), False, 1.5, 8, 1)
            g += sketch(line_pts([(x + 14, y - 14), (x - 14, y + 14)], 4), False, 1.5, 8, 1)
        else:
            g += sketch(line_pts([(x - 16, y - 10), (x, y + 12), (x + 16, y - 10)], 4), False, 1.5, 8, 1)
    # one huge eye, pupil looking off to the side (up toward its own words)
    eye = ellipse_pts(628, 515, 62, 58, 36, lump=0.04)
    g.append(f'<path d="{wobbly(eye, 2.5)}" fill="#FFFDF7"/>')
    g += sketch(eye, amp=3, w=11, overshoot=4)
    g.append(f'<path d="{wobbly(ellipse_pts(655, 497, 21, 24, 20), 1.5)}" fill="{INK}" filter="url(#crayon)"/>')
    # crooked open mouth with three uneven teeth
    mouth = [(694, 558), (752, 545), (760, 604), (744, 660), (690, 642), (676, 600)]
    g.append(f'<path d="{smooth_path(mouth, True)}" fill="{INK}" opacity="0.9" filter="url(#crayon)"/>')
    g += sketch(line_pts(mouth + [mouth[0]], 5), closed=False, amp=2, w=10, passes=1)
    for (x, y, h, wd) in [(704, 562, 30, 11), (731, 556, 22, 9), (722, 650, -26, 10)]:
        g.append(f'<path d="M{x - wd},{y} L{x + rnd.uniform(-3, 3):.0f},{y + h} L{x + wd},{y}" fill="#FFFDF7" '
                 f'stroke="{INK}" stroke-width="4" stroke-linejoin="round"/>')
    return defs, g


def bubbles_and_speech(with_speech=True):
    g = []
    for (x, y, r) in [(792, 560, 13), (826, 492, 22), (866, 430, 11)]:
        g += sketch(ellipse_pts(x, y, r, r * 0.9, 20), amp=1.8, w=8, passes=1, overshoot=3)
    if not with_speech:
        return g
    cx, cy, rx, ry = 792, 236, 182, 104
    pts = []
    for i in range(60):
        t = 2 * math.pi * i / 60
        r = 1 + 0.05 * math.sin(4 * t + 0.9) + 0.03 * math.sin(7 * t)
        pts.append((cx + rx * r * math.cos(t), cy + ry * r * math.sin(t) * (1 - 0.1 * math.cos(t))))
    k = 18
    pts = pts[:k] + [(752, 372), (716, 408)] + pts[k + 4:]
    g.append(f'<path d="{smooth_path(pts, True)}" fill="#FFFDF7" opacity="0.9"/>')
    g += sketch(pts, amp=3.5, w=11, overshoot=5)

    def word(ox, oy, s=1.0):
        out = [line_pts([(ox, oy - 66 * s), (ox + 3, oy)], per=6),
               [(ox + 2 + 17 * s + 17 * s * math.cos(math.pi + 2 * math.pi * i / 20), oy - 18 * s + 18 * s * math.sin(math.pi + 2 * math.pi * i / 20)) for i in range(21)]]
        lx = ox + 52 * s
        out.append(line_pts([(lx, oy - 72 * s), (lx + 4, oy + 3)], per=6))
        ax = lx + 24 * s
        out.append([(ax + 17 * s + 17 * s * math.cos(-0.3 + 2 * math.pi * i / 20), oy - 18 * s + 19 * s * math.sin(-0.3 + 2 * math.pi * i / 20)) for i in range(21)])
        out.append(line_pts([(ax + 35 * s, oy - 40 * s), (ax + 37 * s, oy + 4)], per=5))
        return out

    def tilt(pts, ox, oy, deg):
        a = math.radians(deg)
        return [(ox + (x - ox) * math.cos(a) - (y - oy) * math.sin(a), oy + (x - ox) * math.sin(a) + (y - oy) * math.cos(a)) for x, y in pts]
    for (ox, oy, sc, deg) in ((648, 256, 0.95, -8), (800, 284, 1.15, 6)):
        for p in word(ox, oy, sc):
            j = rnd.uniform(-6, 6)
            p = [(x, y + j) for x, y in tilt(p, ox + 50, oy, deg + rnd.uniform(-5, 5))]
            g.append(stroke(wobbly(p, 2.4, closed=False), w=11))
    return g


def svg(body, size=1024, view="0 0 1024 1024", extra_defs=""):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" viewBox="{view}">'
            f'<defs>{FILTERS}{extra_defs}</defs>{body}</svg>')



rnd.seed(7)
defs, fish_g = fish()
speech = bubbles_and_speech()
(OUT / "logo.svg").write_text(svg("".join(fish_g + speech), extra_defs=defs))

# App icon: the drawing on a sheet of paper (macOS squircle).
icon = ('<rect x="100" y="100" width="824" height="824" rx="185" fill="#F7F2E7"/>'
        '<rect x="100" y="100" width="824" height="824" rx="185" fill="#F7F2E7" filter="url(#paper)"/>'
        '<rect x="101" y="101" width="822" height="822" rx="184" fill="none" stroke="#000" stroke-opacity="0.08" stroke-width="2"/>'
        '<g transform="translate(512 518) scale(0.8) translate(-528 -478)">' + "".join(fish_g + speech) + '</g>')
(OUT / "icon.svg").write_text(svg(icon, extra_defs=defs))
# Menu bar: one-colour template outline, no crayon grain (it would be noise at 18 px).
def menubar():
    rnd.seed(3)
    body = ellipse_pts(470, 540, 270, 200, n=40, egg=0.12)
    tail = [(210, 540), (60, 380), (90, 540), (60, 700), (210, 540)]
    eye = ellipse_pts(620, 490, 46, 46, 24)
    mouth = ellipse_pts(735, 560, 30, 44, 24)
    st = 'fill="none" stroke="#000" stroke-width="58" stroke-linecap="round" stroke-linejoin="round"'
    parts = [f'<path d="{smooth_path(body, True)}" {st}/>', f'<path d="M{" L".join(f"{x},{y}" for x, y in tail)}" {st}/>',
             f'<path d="{smooth_path(eye, True)}" fill="#000"/>', f'<path d="{smooth_path(mouth, True)}" fill="#000"/>',
             f'<circle cx="860" cy="390" r="44" {st.replace("58", "44")}/>', f'<circle cx="930" cy="230" r="30" {st.replace("58", "40")}/>']
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 120 1024 840">{"".join(parts)}</svg>'
(OUT / "menubar.svg").write_text(menubar())
print("wrote", *(p.name for p in OUT.glob("*.svg")))
