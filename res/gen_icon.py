"""Draws the Noom Remote logo and writes every icon file made from it: python res/gen_icon.py (needs Pillow).

Two upright bars, the two computers, with a link between them; together an N."""
import os

from PIL import Image, ImageDraw

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
TILE = '#1b1d20'
MINT = '#3dd6a5'
LINK = '#1f9d78'
# On a square of 64.
RADIUS = 14
STROKE = 9
LEFT, RIGHT, TOP, BOTTOM = 19, 45, 18, 46


def strokes(bar, link):
    return [
        ((LEFT, TOP), (RIGHT, BOTTOM), link),
        ((LEFT, TOP), (LEFT, BOTTOM), bar),
        ((RIGHT, TOP), (RIGHT, BOTTOM), bar),
    ]


def draw(size, tile=TILE, bar=MINT, link=LINK, zoom=1.0):
    scale = 8 if size < 512 else 4
    unit = size * scale / 64
    image = Image.new('RGBA', (size * scale, size * scale))
    pen = ImageDraw.Draw(image)
    if tile:
        pen.rounded_rectangle((0, 0, size * scale - 1, size * scale - 1), RADIUS * unit, fill=tile)

    def at(point):
        return tuple((32 + (v - 32) * zoom) * unit for v in point)

    half = STROKE * zoom * unit / 2
    for start, end, colour in strokes(bar, link):
        start, end = at(start), at(end)
        pen.line((start, end), fill=colour, width=round(half * 2))
        for x, y in (start, end):
            pen.ellipse((x - half, y - half, x + half, y + half), fill=colour)
    return image.resize((size, size), Image.LANCZOS)


def svg():
    lines = '\n'.join(
        f'  <path d="M{a[0]} {a[1]}L{b[0]} {b[1]}" stroke="{colour}"/>'
        for a, b, colour in strokes(MINT, LINK))
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" fill="none" '
            f'stroke-width="{STROKE}" stroke-linecap="round">\n'
            f'  <rect width="64" height="64" rx="{RADIUS}" fill="{TILE}"/>\n{lines}\n</svg>\n')


def path(name):
    return os.path.join(ROOT, name)


def ico(name, sizes, zoom=1.0):
    images = [draw(size, zoom=zoom) for size in sizes]
    images[-1].save(path(name), sizes=[(s, s) for s in sizes], append_images=images[:-1])


def main():
    for name in ('res/logo.svg', 'flutter/assets/icon.svg'):
        with open(path(name), 'w', encoding='utf-8', newline='\n') as f:
            f.write(svg())
    for name, size in (('32x32', 32), ('64x64', 64), ('128x128', 128), ('128x128@2x', 256),
                       ('icon', 1024), ('mac-icon', 1024)):
        draw(size).save(path(f'res/{name}.png'), optimize=True)
    for name in ('res/icon.ico', 'flutter/windows/runner/resources/app_icon.ico'):
        ico(name, [16, 20, 24, 32, 40, 48, 64, 128, 256])
    # Drawn larger, because Windows shows it at 16 pixels.
    ico('res/tray-icon.ico', [32], zoom=1.2)
    draw(1024).save(path('flutter/macos/Runner/AppIcon.icns'))
    # macOS colours the menu bar icon itself and only takes the shape.
    for name, colour in (('dark', '#000000'), ('light', '#ffffff')):
        draw(44, tile=None, bar=colour, link=colour, zoom=1.35).save(path(f'res/mac-tray-{name}-x2.png'))


if __name__ == '__main__':
    main()
