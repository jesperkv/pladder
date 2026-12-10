"""Draws Pladder's logo: a crayon fish, drawn like a kid would, talking ("bla bla").
Everything is generated with seeded jitter so it's reproducible:  python3 make_logo.py
Writes logo.svg (fish + speech bubble, transparent), icon.svg (app icon on paper), menubar.svg."""
import math, random
from pathlib import Path

OUT = Path(__file__).parent
rnd = random.Random(7)
INK, ORANGE, YELLOW, TEAL, RED, BLUE, PINK = "#262B40", "#F2862B", "#F6C431", "#36AFA6", "#E2463F", "#3E8FD8", "#F08DA0"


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


def fish():
    g = []
    body = ellipse_pts(450, 585, 245, 168, n=56, egg=0.12, lump=0.035)
    body_d = smooth_path(body, closed=True)
    tail = line_pts([(238, 585), (92, 452), (118, 590), (96, 728), (238, 585)], per=8)[:-1]
    fin = line_pts([(360, 432), (420, 335), (478, 360), (548, 420)], per=8)
    belly_fin = line_pts([(400, 748), (440, 822), (478, 806), (515, 752)], per=8)
    defs = (f'<clipPath id="cb"><path d="{body_d}" transform="translate(450 585) scale(1.07) translate(-450 -585)"/></clipPath>'
            f'<clipPath id="ct"><path d="{smooth_path(tail, True)}" transform="translate(160 590) scale(1.1) translate(-160 -590)"/></clipPath>'
            f'<clipPath id="cf"><path d="{smooth_path(fin + [(360, 432)], True)}"/></clipPath>'
            f'<clipPath id="cbf"><path d="{smooth_path(belly_fin, True)}"/></clipPath>')
    # colour first, outlines on top (that's how kids do it too: colour goes over the line)
    g.append(scribble("ct", (80, 440, 250, 740), YELLOW, angle=62, gap=20))
    g.append(scribble("cf", (350, 320, 560, 440), TEAL, angle=20, gap=18, width=13))
    g.append(scribble("cbf", (390, 740, 530, 830), TEAL, angle=70, gap=16, width=13))
    g.append(scribble("cb", (200, 410, 700, 760), ORANGE, angle=-26, gap=15))
    # outlines: drawn twice, slightly off, never quite closing
    g.append(stroke(wobbly(body, 6, overshoot=6), w=13))
    g.append(stroke(wobbly(tail, 5, closed=False), w=12))
    # tail stripes
    for (a, b) in [((150, 520), (205, 585)), ((140, 655), (200, 598))]:
        g.append(stroke(wobbly(line_pts([a, b], 6), 2, closed=False), color="#D9A01E", w=9))
    g.append(stroke(wobbly(fin, 4, closed=False), w=11))
    g.append(stroke(wobbly(belly_fin, 3.5, closed=False), w=10))
    # scales: a few lazy U's
    for (x, y) in [(400, 545), (455, 600), (360, 630), (420, 665), (330, 560)]:
        arc = [(x - 24 + 48 * i / 10, y + 22 * math.sin(math.pi * i / 10)) for i in range(11)]
        g.append(stroke(wobbly(arc, 2, closed=False), color="#B85A1C", w=8))
    # gill
    gill = [(560 + 18 * math.sin(math.pi * i / 10), 505 + 150 * i / 10) for i in range(11)]
    g.append(stroke(wobbly(gill, 2.5, closed=False), w=9))
    # cheek
    g.append(f'<circle cx="640" cy="640" r="26" fill="{PINK}" opacity="0.75" filter="url(#crayon)"/>')
    # big eye
    g.append(f'<path d="{wobbly(ellipse_pts(612, 520, 54, 56, 36), 2.5)}" fill="#FFFDF7" filter="url(#crayon)"/>')
    g.append(stroke(wobbly(ellipse_pts(612, 520, 54, 56, 36), 2.5, overshoot=3), w=10))
    g.append(f'<path d="{wobbly(ellipse_pts(630, 528, 23, 25, 24), 1.5)}" fill="{INK}" filter="url(#crayon)"/>')
    g.append('<circle cx="638" cy="518" r="7" fill="#FFFDF7"/>')
    # open mouth, mid-word
    mouth = ellipse_pts(700, 604, 26, 36, 32, lump=0.05)
    g.append(f'<path d="{wobbly(mouth, 2)}" fill="#8E1F2A" filter="url(#crayon)"/>')
    g.append(f'<path d="{wobbly(ellipse_pts(702, 622, 15, 11, 20), 1)}" fill="{RED}" filter="url(#crayon)"/>')
    g.append(stroke(wobbly(mouth, 2.5, overshoot=3), w=11))
    return defs, g


def bubbles_and_speech(with_speech=True):
    g = []
    for (x, y, r) in [(768, 548, 15), (806, 480, 21), (850, 412, 13)]:
        g.append(stroke(wobbly(ellipse_pts(x, y, r, r, 24), 1.8, overshoot=2), color=BLUE, w=8))
    if not with_speech:
        return g
    # speech bubble: a lumpy round cloud with a little tail
    cx, cy, rx, ry = 790, 238, 178, 108
    pts = []
    for i in range(60):
        t = 2 * math.pi * i / 60
        r = 1 + 0.035 * math.sin(5 * t + 0.6)
        pts.append((cx + rx * r * math.cos(t), cy + ry * r * math.sin(t)))
    # tail toward the bubbles
    k = 18  # around the bottom-left
    pts = pts[:k] + [(742, 378), (700, 400)] + pts[k + 4:]
    g.append(f'<path d="{smooth_path(pts, True)}" fill="#FFFDF7" opacity="0.96"/>')
    g.append(stroke(wobbly(pts, 3, overshoot=4), w=11))
    # "bla bla" in kid letters
    def word(ox, oy, s=1.0):
        out = []
        # b
        out.append(line_pts([(ox, oy - 66 * s), (ox + 2, oy)], per=6))
        out.append([(ox + 2 + 17 * s + 17 * s * math.cos(math.pi + 2 * math.pi * i / 20), oy - 18 * s + 18 * s * math.sin(math.pi + 2 * math.pi * i / 20)) for i in range(21)])
        # l
        lx = ox + 50 * s
        out.append(line_pts([(lx, oy - 70 * s), (lx + 3, oy + 2)], per=6))
        # a
        ax = lx + 22 * s
        out.append([(ax + 17 * s + 17 * s * math.cos(-0.3 + 2 * math.pi * i / 20), oy - 18 * s + 19 * s * math.sin(-0.3 + 2 * math.pi * i / 20)) for i in range(21)])
        out.append(line_pts([(ax + 35 * s, oy - 40 * s), (ax + 36 * s, oy + 3)], per=5))
        return out
    def tilt(pts, ox, oy, deg):
        a = math.radians(deg)
        return [(ox + (x - ox) * math.cos(a) - (y - oy) * math.sin(a), oy + (x - ox) * math.sin(a) + (y - oy) * math.cos(a)) for x, y in pts]
    for (ox, oy, sc, deg) in ((640, 258, 1.0, -6), (796, 282, 1.12, 5)):
        strokes = word(ox, oy, sc)
        for i, p in enumerate(strokes):
            jitter = rnd.uniform(-5, 5)
            p = [(x, y + jitter) for x, y in tilt(p, ox + 50, oy, deg + rnd.uniform(-4, 4))]
            g.append(stroke(wobbly(p, 2.2, closed=False), w=11))
    return g


def svg(body, size=1024, view="0 0 1024 1024", extra_defs=""):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" viewBox="{view}">'
            f'<defs>{FILTERS}{extra_defs}</defs>{body}</svg>')


rnd.seed(7)
defs, fish_g = fish()
speech = bubbles_and_speech()
(OUT / "logo.svg").write_text(svg("".join(fish_g + speech), extra_defs=defs))

# App icon: the drawing on a sheet of paper (macOS squircle), fish a bit smaller.
icon = ('<rect x="100" y="100" width="824" height="824" rx="185" fill="#FBF5E8"/>'
        '<rect x="100" y="100" width="824" height="824" rx="185" fill="#FBF5E8" filter="url(#paper)"/>'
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
