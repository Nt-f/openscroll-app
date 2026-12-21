"""The Liquid Glass app icon (iOS 26 and later, macOS 26 and later), and
the iOS 18 dark and tinted icons for the systems before it.

    python3 tool/build-glass-icon.py      (from app/; run by build-icons.sh)

Writes AppIcon.icon, an Icon Composer bundle, into ios/Runner and
macos/Runner. Xcode 26 compiles it in place of the asset catalog's AppIcon
on the systems that take it; older ones keep the PNGs. The mark is
web/logo.svg split into one layer per colour, so each appearance can give
each its own: default and dark (the logo's colours on black) and tinted
(greys on black, which the system tints).
Open the bundle in Icon Composer to preview or adjust it.
"""

import json
import re
import pathlib
import shutil
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent

# The logo's 100-unit box on the 1024 canvas: 84% of it, centred, as on the
# flat icons.
BOX = 1024 * 0.842
AT = (1024 - BOX) / 2
PLACE = f'translate({AT:.2f} {AT:.2f}) scale({BOX / 100:.4f})'

# The mark's three strokes, as web/logo.svg draws them: the scroll with its
# sheet, the long lines and the short ones.
_LOGO = (ROOT / 'web' / 'logo.svg').read_text()
PATHS = {k: re.search(rf'id="{k}" d="([^"]+)"', _LOGO).group(1) for k in ('scroll', 'gold', 'antique')}
WIDTH = re.search(r'stroke-width="([0-9.]+)"', _LOGO).group(1)

# name: (light, dark, tinted). The icon is the black tile in both light and
# dark; tinted draws the strokes in greys the system colours by brightness.
COLORS = {
    'bg': ('#000000', '#000000', None),
    'scroll': ('#FFFFFF', '#FFFFFF', '#FFFFFF'),
    'gold': ('#F5C518', '#F5C518', '#D1D1D6'),
    'antique': ('#B8903A', '#B8903A', '#8E8E93'),
}
LIGHT, DARK, TINTED = 0, 1, 2

# Each layer's drawing, in the logo's own units, in one colour.
LAYERS = {
    name: (lambda d: lambda c: f'<path d="{d}" stroke="{c}" stroke-width="{WIDTH}" stroke-linecap="round" stroke-linejoin="round" fill="none"/>')(d)
    for name, d in PATHS.items()
}
# Front to back, as Icon Composer lists them: the lines stand in front of
# the scroll, in their own group, so the glass gives the two their own depth.
GROUPS = [['gold', 'antique'], ['scroll']]


def svg(body, title):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">\n'
            f'  <title>OpenScroll {title}</title>\n  <g transform="{PLACE}">{body}</g>\n</svg>\n')


def p3(hex_color):
    r, g, b = (int(hex_color[i:i + 2], 16) / 255 for i in (1, 3, 5))
    return f'extended-srgb:{r:.5f},{g:.5f},{b:.5f},1.00000'


def icon_json():
    groups = []
    for names in GROUPS:
        layers = []
        for name in names:
            _, dark, tinted = COLORS[name]
            layers.append({
                'name': name,
                'image-name': f'{name}.svg',
                'glass': True,
                # The SVG's own colour by default; the others per appearance.
                'fill-specializations': [
                    {'appearance': 'dark', 'value': {'solid': p3(dark)}},
                    {'appearance': 'tinted', 'value': {'solid': p3(tinted)}},
                ],
            })
        groups.append({
            'layers': layers,
            'shadow': {'kind': 'neutral', 'opacity': 0.5},
            'translucency': {'enabled': True, 'value': 0.2},
        })
    light, dark, _ = COLORS['bg']
    return {
        'fill': {'automatic-gradient': p3(light)},
        'fill-specializations': [
            {'value': {'automatic-gradient': p3(light)}},
            {'appearance': 'dark', 'value': {'automatic-gradient': p3(dark)}},
        ],
        'groups': groups,
        'supported-platforms': {'squares': 'shared'},
    }


def write_bundle(at):
    if at.exists():
        shutil.rmtree(at)
    (at / 'Assets').mkdir(parents=True)
    for name, draw in LAYERS.items():
        (at / 'Assets' / f'{name}.svg').write_text(svg(draw(COLORS[name][LIGHT]), name))
    (at / 'icon.json').write_text(json.dumps(icon_json(), indent=2) + '\n')


def whole(appearance, background):
    """The mark in one appearance's colours, every layer, back to front."""
    body = ''.join(LAYERS[n](COLORS[n][appearance]) for g in reversed(GROUPS) for n in reversed(g))
    bg = f'<rect width="1024" height="1024" fill="{background}"/>' if background else ''
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">'
            f'{bg}<g transform="{PLACE}">{body}</g></svg>')


def render(svg_text, out, opaque):
    with tempfile.NamedTemporaryFile('w', suffix='.svg', delete=False) as f:
        f.write(svg_text)
    flat = ['-alpha', 'off'] if opaque else []
    subprocess.run(['magick', '-background', 'none', '-density', '96', f.name, '-resize', '1024x1024', *flat, '-strip', str(out)], check=True)
    pathlib.Path(f.name).unlink()


def main():
    for platform in ('ios', 'macos'):
        write_bundle(ROOT / platform / 'Runner' / 'AppIcon.icon')
    # iOS 18 to 25: a dark icon on a transparent ground (the system draws
    # its own dark one), and a tinted one in greys on black, which the
    # system tints by brightness.
    ios = ROOT / 'ios/Runner/Assets.xcassets/AppIcon.appiconset'
    render(whole(DARK, None), ios / 'Icon-App-Dark-1024x1024@1x.png', opaque=False)
    render(whole(TINTED, '#000000'), ios / 'Icon-App-Tinted-1024x1024@1x.png', opaque=True)
    print('glass icon written')


if __name__ == '__main__':
    sys.exit(main())
