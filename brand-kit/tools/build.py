"""OpenScroll brand kit: the hollow-core Scroll S in ink and bright gold."""
import math, os, subprocess
from fontTools.ttLib import TTFont
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen

import pathlib
ROOT = pathlib.Path(__file__).resolve().parents[2]
KIT = str(ROOT / 'brand-kit')
FONT = str(ROOT / 'app/assets/fonts/Literata-Bold.ttf')

# Geometry, in a 100 box. The S: five rows 12 apart, 26 to 74; the foot is
# the scroll's sheet. The scroll: two turns round a hollow core, drawn a
# little taller than round so its top meets the top row and its foot the
# sheet.
W = 4.6
TOP, BOT = 26, 74
ROWS = [(26, 66, 93), (38, 58, 67), (50, 61.5, 89.5), (62, 83, 93)]  # y, from, to
SHEET_END = 84
CX, R_OUT, R_IN, PITCH = 28, 24, 9, 8
K = (BOT - TOP) / (R_OUT + (R_OUT - PITCH / 2))   # vertical stretch
CY = BOT - R_OUT * K

def spiral_pts(n=700):
    b = PITCH / (2 * math.pi)
    end = 2 * math.pi * 4 + 3 * math.pi / 2
    start = end - (R_OUT - R_IN) / b
    pts = []
    for i in range(n + 1):
        phi = start + (end - start) * i / n
        r = R_OUT - b * (end - phi)
        pts.append((CX + r * math.cos(phi), CY - r * K * math.sin(phi)))
    return pts

SPIRAL = spiral_pts()

PALETTES = {
    # for dark grounds / light grounds / one-colour
    'dark':  dict(ink='#FFFFFF', accent='#F5C518', short='#B8903A', bg='#000000'),
    'light': dict(ink='#000000', accent='#C79A00', short='#8C6A12', bg='#FFFFFF'),
    'black': dict(ink='#000000', accent='#000000', short='#000000', bg='#FFFFFF'),
    'white': dict(ink='#FFFFFF', accent='#FFFFFF', short='#FFFFFF', bg='#000000'),
}

def poly(pts):
    return 'M' + ' L'.join(f'{x:.2f} {y:.2f}' for x, y in pts)

def cut(pts, f):
    """The first fraction f of a polyline, by length."""
    if f >= 1: return pts
    if f <= 0: return pts[:1]
    seg = [math.dist(a, b) for a, b in zip(pts, pts[1:])]
    want, acc = sum(seg) * f, 0
    out = [pts[0]]
    for (a, b), s in zip(zip(pts, pts[1:]), seg):
        if acc + s >= want:
            t = (want - acc) / s
            out.append((a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t))
            return out
        out.append(b); acc += s
    return out

CAP = 'stroke-linecap="round" stroke-linejoin="round" fill="none"'

def mark_body(c, roll=1, sheet=1, rows=(1, 1, 1, 1)):
    """The mark's shapes; the fractions draw it part way (for motion)."""
    out = []
    if roll > 0:
        out.append(f'<path d="{poly(cut(SPIRAL, roll))}" stroke="{c["ink"]}" stroke-width="{W}" {CAP}/>')
    if sheet > 0:
        x0, y0 = SPIRAL[-1]
        out.append(f'<path d="M{x0:.2f} {y0:.2f} H{x0 + (SHEET_END - x0) * sheet:.2f}" stroke="{c["ink"]}" stroke-width="{W}" {CAP}/>')
    for (y, a, b), f in zip(ROWS, rows):
        if f > 0:
            col = c['accent'] if b - a > 15 else c['short']
            out.append(f'<path d="M{a} {y} H{a + (b - a) * f:.2f}" stroke="{col}" stroke-width="{W}" {CAP}/>')
    return ''.join(out)

# The mark's own box: its ink, with the stroke's half width round it.
BOX = (CX - R_OUT - W / 2, TOP - W / 2, 93 + W / 2 - (CX - R_OUT - W / 2), BOT - TOP + W)

def svg_doc(view, body, w=None, h=None, title='OpenScroll'):
    size = f' width="{w}" height="{h}"' if w else ''
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{view}"{size} role="img" aria-label="{title}">{body}</svg>\n'

def mark_svg(pal):
    x, y, w, h = BOX
    return svg_doc(f'{x:.2f} {y:.2f} {w:.2f} {h:.2f}', mark_body(PALETTES[pal]))

def icon_body(pal, rounded=True, scale=.74):
    c = PALETTES[pal]
    x, y, w, h = BOX
    s = 100 * scale / w
    tx, ty = 50 - (x + w / 2) * s, 50 - (y + h / 2) * s
    bg = f'<rect width="100" height="100" rx="{22.37 if rounded else 0}" fill="{c["bg"]}"/>'
    return bg + f'<g transform="translate({tx:.3f} {ty:.3f}) scale({s:.4f})">{mark_body(c)}</g>'

def icon_svg(pal, rounded=True):
    return svg_doc('0 0 100 100', icon_body(pal, rounded))

# The wordmark, as outlines of Literata Bold: "Open" in ink, "Scroll" gold.
_font = TTFont(FONT)
_gs, _cmap, _hmtx = _font.getGlyphSet(), _font.getBestCmap(), _font['hmtx']
UPM = _font['head'].unitsPerEm
CAP_H = _font['OS/2'].sCapHeight

def text_paths(s, size, x0, base):
    k = size / UPM
    x, d = x0, ''
    for ch in s:
        g = _cmap[ord(ch)]
        pen = SVGPathPen(_gs)
        _gs[g].draw(TransformPen(pen, (k, 0, 0, -k, x, base)))
        d += pen.getCommands()
        x += _hmtx[g][0] * k
    return d, x

def wordmark(c, size, x0, base):
    d1, x = text_paths('Open', size, x0, base)
    d2, x = text_paths('Scroll', size, x, base)
    return f'<path d="{d1}" fill="{c["ink"]}"/><path d="{d2}" fill="{c["accent"]}"/>', x

def lockup_h(pal):
    c = PALETTES[pal]
    x, y, w, h = BOX
    # Capitals as tall as half the mark; centred on it.
    size = (h * .5) / (CAP_H / UPM)
    base = y + h / 2 + (CAP_H / UPM * size) / 2
    gap = h * .32
    body, end = wordmark(c, size, x + w + gap, base)
    return svg_doc(f'{x:.2f} {y:.2f} {end - x:.2f} {h:.2f}', mark_body(c) + body)

def lockup_v(pal):
    c = PALETTES[pal]
    x, y, w, h = BOX
    size = (h * .3) / (CAP_H / UPM)
    _, tw = text_paths('OpenScroll', size, 0, 0)
    width = max(w, tw)
    gap = h * .34
    base = y + h + gap + CAP_H / UPM * size
    body, _ = wordmark(c, size, x + w / 2 - tw / 2, base)
    left = min(x, x + w / 2 - tw / 2)
    return svg_doc(f'{left:.2f} {y:.2f} {width:.2f} {base - y + size * .26:.2f}', mark_body(c) + body)

def wordmark_svg(pal):
    c = PALETTES[pal]
    size = 100
    body, end = wordmark(c, size, 0, CAP_H / UPM * size)
    return svg_doc(f'0 {-size * .02:.2f} {end:.2f} {CAP_H / UPM * size + size * .26:.2f}', body)

# Motion. Unroll: the roll turns out from its core, the sheet runs off it,
# then the S is written in, a line at a time. Loader: the lines write in
# and clear again in turn, over a still roll.
def ease(t): return 1 - (1 - max(0, min(1, t))) ** 3
def ease_io(t):
    t = max(0, min(1, t)); return 3 * t * t - 2 * t * t * t

UNROLL_S, LOADER_S = 2.4, 1.6

def unroll_at(t):
    return dict(roll=ease(t / .9), sheet=ease((t - .72) / .4),
                rows=tuple(ease((t - .98 - .12 * i) / .36) for i in range(4)))

def loader_at(t):
    t = t % LOADER_S
    rows = []
    for i in range(4):
        a = (t - .1 * i) / LOADER_S
        a = a % 1
        rows.append(ease_io(a / .35) if a < .5 else 1 - ease_io((a - .5) / .35))
    return dict(roll=1, sheet=1, rows=tuple(rows))

def frame_svg(pal, state, px):
    c = PALETTES[pal]
    x, y, w, h = BOX
    s = 100 * .74 / w
    tx, ty = 50 - (x + w / 2) * s, 50 - (y + h / 2) * s
    return svg_doc('0 0 100 100', f'<rect width="100" height="100" fill="{c["bg"]}"/><g transform="translate({tx:.3f} {ty:.3f}) scale({s:.4f})">{mark_body(c, **state)}</g>', px, px)

def css_motion_svg(pal, loop):
    """An SVG that moves by itself (CSS), for the web and anything that shows SVG."""
    c = PALETTES[pal]
    x, y, w, h = BOX
    parts = [f'<path class="roll" pathLength="1" d="{poly(SPIRAL)}" stroke="{c["ink"]}" stroke-width="{W}" {CAP}/>']
    x0, y0 = SPIRAL[-1]
    parts.append(f'<path class="sheet" pathLength="1" d="M{x0:.2f} {y0:.2f} H{SHEET_END}" stroke="{c["ink"]}" stroke-width="{W}" {CAP}/>')
    for i, (yy, a, b) in enumerate(ROWS):
        col = c['accent'] if b - a > 15 else c['short']
        parts.append(f'<path class="row r{i}" pathLength="1" d="M{a} {yy} H{b}" stroke="{col}" stroke-width="{W}" {CAP}/>')
    if loop:
        style = ('.row{stroke-dasharray:1 1;animation:write %ss cubic-bezier(.65,0,.35,1) infinite}' % LOADER_S +
                 ''.join(f'.r{i}{{animation-delay:{.1 * i:.1f}s}}' for i in range(4)) +
                 '@keyframes write{0%{stroke-dashoffset:1;opacity:0}1%{opacity:1}35%,50%{stroke-dashoffset:0}85%{stroke-dashoffset:-1;opacity:1}86%,100%{stroke-dashoffset:-1;opacity:0}}')
    else:
        style = ('path{stroke-dasharray:1 1;stroke-dashoffset:1;opacity:0;animation:draw var(--d) cubic-bezier(.33,1,.68,1) var(--s) forwards}'
                 '.roll{--d:.9s;--s:0s}.sheet{--d:.4s;--s:.72s}' +
                 ''.join(f'.r{i}{{--d:.36s;--s:{.98 + .12 * i:.2f}s}}' for i in range(4)) +
                 '@keyframes draw{0%{opacity:1;stroke-dashoffset:1}100%{opacity:1;stroke-dashoffset:0}}'
                 '@media (prefers-reduced-motion:reduce){path{animation:none;opacity:1;stroke-dashoffset:0}}')
    if loop:
        style += '@media (prefers-reduced-motion:reduce){.row{animation:none;stroke-dashoffset:0;opacity:1}}'
    return svg_doc(f'{x:.2f} {y:.2f} {w:.2f} {h:.2f}', f'<style>{style}</style>' + ''.join(parts))

def raster(svg_text, out, px):
    tmp = out + '.svg.tmp'
    open(tmp, 'w').write(svg_text)
    subprocess.run(['magick', '-background', 'none', '-density', str(max(72, int(72 * px / 100 * 1.0) + 1)), f'svg:{tmp}', '-resize', f'{px}x{px}', out], check=True)
    os.remove(tmp)

def raster_w(svg_text, out, width):
    tmp = out + '.svg.tmp'
    open(tmp, 'w').write(svg_text)
    subprocess.run(['magick', '-background', 'none', '-density', '600', f'svg:{tmp}', '-resize', f'{width}x', out], check=True)
    os.remove(tmp)

def write(path, text):
    open(os.path.join(KIT, path), 'w').write(text)

if __name__ == '__main__':
    for p in ('light', 'dark', 'black', 'white'):
        write(f'svg/mark-{p}.svg', mark_svg(p))
    for p in ('dark', 'light'):
        write(f'svg/app-icon-{p}.svg', icon_svg(p))
        write(f'svg/app-icon-{p}-square.svg', icon_svg(p, rounded=False))
        write(f'svg/lockup-horizontal-{p}.svg', lockup_h(p))
        write(f'svg/lockup-stacked-{p}.svg', lockup_v(p))
        write(f'svg/wordmark-{p}.svg', wordmark_svg(p))
    write('svg/favicon.svg', icon_svg('dark'))
    write('motion/unroll-dark.svg', css_motion_svg('dark', False))
    write('motion/unroll-light.svg', css_motion_svg('light', False))
    write('motion/loader-dark.svg', css_motion_svg('dark', True))
    write('motion/loader-light.svg', css_motion_svg('light', True))
    print('svg done')

def build_rasters():
    import shutil
    png = os.path.join(KIT, 'png')
    for p in ('dark', 'light'):
        for px in ((1024, 512, 256, 192, 180, 128, 64, 32, 16) if p == 'dark' else (1024, 512, 180)):
            raster_w(icon_svg(p), f'{png}/app-icon-{p}-{px}.png', px)
        raster_w(icon_svg(p, rounded=False), f'{png}/app-icon-{p}-square-1024.png', 1024)
        raster_w(lockup_h(p), f'{png}/lockup-horizontal-{p}-1600.png', 1600)
        raster_w(lockup_v(p), f'{png}/lockup-stacked-{p}-1000.png', 1000)
        raster_w(wordmark_svg(p), f'{png}/wordmark-{p}-1600.png', 1600)
    for p in ('light', 'dark', 'black', 'white'):
        raster_w(mark_svg(p), f'{png}/mark-{p}-1024.png', 1024)

def build_motion():
    import tempfile
    mo = os.path.join(KIT, 'motion')
    fps = 30
    for name, total, at in (('unroll', UNROLL_S + 1.0, unroll_at), ('loader', LOADER_S, loader_at)):
        for p in ('dark', 'light'):
            d = tempfile.mkdtemp()
            n = round(total * fps)
            for i in range(n):
                open(f'{d}/f.svg', 'w').write(frame_svg(p, at(i / fps), 1080))
                subprocess.run(['magick', '-density', '600', f'svg:{d}/f.svg', '-resize', '1080x1080', f'{d}/f{i:04d}.png'], check=True)
            subprocess.run(['ffmpeg', '-loglevel', 'error', '-y', '-framerate', str(fps), '-i', f'{d}/f%04d.png',
                            '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-crf', '18', f'{mo}/{name}-{p}.mp4'], check=True)
            subprocess.run(['ffmpeg', '-loglevel', 'error', '-y', '-framerate', str(fps), '-i', f'{d}/f%04d.png', '-vf',
                            'scale=480:480:flags=lanczos,split[a][b];[a]palettegen=max_colors=64[p];[b][p]paletteuse=dither=none',
                            '-loop', '0', f'{mo}/{name}-{p}.gif'], check=True)
            print(name, p, n, 'frames')
