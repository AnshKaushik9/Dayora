"""Derives every Android icon resource from assets/branding/dayora_icon.webp.

    python tool/app_icon.py            write the resources
    python tool/app_icon.py --check    compare the resources with the artwork, write nothing

Needs Pillow and NumPy. The app does not.

The artwork shows a rounded blue square on a light page. Android cuts the shape itself, so the square's
edge must not be in the adaptive icon: its colours are continued to the border as background, and sun,
note and check mark with their shadow become the foreground.
"""
import argparse
import io
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / 'assets/branding/dayora_icon.webp'
RES = ROOT / 'android/app/src/main/res'
DENSITIES = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}

SQUARE = (82, 80, 1170, 1174)  # the blue square in the artwork, in pixels
RADIUS = 268  # its corners, roughly
NOTE = (265, 420, 973, 1065)  # the note, whose folded corner has colours close to the background
VISIBLE_DP, CANVAS_DP = 72, 108  # an adaptive icon has 108 dp, of which a launcher shows at most 72
SCALE = 0.94  # keeps the whole drawing inside the circle of 66 dp that no launcher cuts


def smooth(x, low, high):
    t = np.clip((x - low) / (high - low), 0, 1)
    return t * t * (3 - 2 * t)


def blur(mask, radius):
    image = Image.fromarray(np.uint8(np.clip(mask, 0, 1) * 255))  # accepts masks of 0 and 1 as well
    return np.asarray(image.filter(ImageFilter.GaussianBlur(radius)), float) / 255


def grow(mask, pixels):
    """Widens a mask. Shrinks it for a negative number."""
    return blur(mask, abs(pixels) / 2) > (0.02 if pixels > 0 else 0.98)


def terms(x, y):
    return np.stack([np.ones_like(x), x, y, x * x, x * y, y * y, x**3, x * x * y, x * y * y, y**3], -1)


def enclosed(shape):
    """What lies inside the outline of the drawing: the check mark and the folded corner."""
    small = Image.fromarray(np.uint8((shape > 0.5) * 255)).resize((shape.shape[1] // 4, shape.shape[0] // 4), Image.BOX)
    small = small.point(lambda v: 255 if v > 127 else 0).copy()
    ImageDraw.floodfill(small, (0, 0), 128)
    inside = small.point(lambda v: 0 if v == 128 else 255).resize(shape.shape[::-1], Image.BILINEAR)
    return grow(np.asarray(inside) > 127, -8).astype(float)


def layers():
    """Background and foreground on the canvas of the adaptive icon, at the resolution of the artwork."""
    art = np.asarray(Image.open(SOURCE).convert('RGB'), float)
    size = art.shape[0]
    ys, xs = np.mgrid[0:size, 0:size].astype(float)
    red, blue = art[..., 0], art[..., 2]
    left, top, right, bottom = SQUARE
    inner = Image.new('L', (size, size), 0)
    ImageDraw.Draw(inner).rounded_rectangle((left + 40, top + 40, right - 40, bottom - 40), RADIUS - 40, fill=1)
    inner = np.asarray(inner) > 0

    # Sun and note are far from blue. The folded corner is light violet at its outline and dark in its crease.
    warm = smooth(red - blue * 0.55, 20, 70) * inner
    corner = (ys > 780) & (xs > 660)
    fold = smooth(red, 86, 112) * inner * corner
    note = Image.new('L', (size, size), 0)
    ImageDraw.Draw(note).rounded_rectangle((NOTE[0] + 2, NOTE[1] + 2, NOTE[2] - 2, NOTE[3] - 2), 142, fill=1)
    shape = np.maximum(np.maximum(warm, fold), (np.asarray(note) > 0) & corner)
    drawing = np.maximum(shape, enclosed(shape))

    # The blue between drawing and edge, described by a smooth surface that is continued to the border.
    free = inner & ~grow(drawing, 110)
    pick = np.zeros_like(free)
    pick[::5, ::5] = True
    pick &= free
    reach = (right - left) / 2 - 40
    unit = lambda v: v / reach
    fit = [np.linalg.lstsq(terms(unit(xs[pick] - size / 2), unit(ys[pick] - size / 2)), art[..., c][pick], rcond=None)[0]
           for c in range(3)]

    def surface(side):
        few = side // 6
        gy, gx = (np.mgrid[0:few, 0:few] + 0.5) * side / few - side / 2
        limit = lambda v: np.where(np.abs(v) < 0.8 * reach, v,
                                   np.sign(v) * reach * (0.8 + 0.25 * np.tanh((np.abs(v) / reach - 0.8) / 0.25)))
        at = terms(unit(limit(gx)), unit(limit(gy)))
        planes = [Image.fromarray(np.float32(at @ f)).resize((side, side), Image.BICUBIC) for f in fit]
        return np.clip(np.stack([np.asarray(plane, float) for plane in planes], -1), 0, 255)

    side = round((right - left) * CANVAS_DP / VISIBLE_DP / SCALE)
    background = surface(side)

    # The shadow of the drawing is a dark blue. How much of it lies over a place shows in red and green.
    clear = np.maximum(surface(size), 1)
    darker = np.clip(1 - art[..., :2].sum(-1) / clear[..., :2].sum(-1), 0, 0.85)
    near = blur(grow(drawing, 70), 20) * smooth(blur(grow(inner, -40), 24), 0.05, 0.9)
    shadow = (blur(darker, 2) * near)[..., None]
    dark = np.clip((art - (1 - shadow) * clear) / np.maximum(shadow, 0.05), 0, 255)
    # Colour of the drawing alone: take the blue out of its soft edge.
    solid = drawing[..., None]
    behind = shadow * dark + (1 - shadow) * clear
    pure = np.clip((art - (1 - solid) * behind) / np.maximum(solid, 0.05), 0, 255)
    alpha = solid + (1 - solid) * shadow
    colour = (solid * pure + (1 - solid) * shadow * dark) / np.maximum(alpha, 1e-6)
    foreground = Image.fromarray(np.uint8(np.dstack([colour, alpha * 255]).round()))
    canvas = Image.new('RGBA', (side, side))
    canvas.paste(foreground, ((side - size) // 2, (side - size) // 2))
    return Image.fromarray(np.uint8(background.round())), canvas


def shrink(image, size):
    """Scales with premultiplied alpha, so no colour of transparent pixels appears at an edge."""
    if image.mode != 'RGBA':
        return image.resize((size, size), Image.LANCZOS)
    return image.convert('RGBa').resize((size, size), Image.LANCZOS).convert('RGBA')


def legacy(size):
    """The rounded square itself, without the page around it."""
    image = Image.open(SOURCE).convert('RGB')
    art = np.asarray(image, float)
    blue = smooth(art[..., 2] - art[..., 0], 60, 90)
    mask = Image.fromarray(np.uint8(blur(grow(np.maximum(blue, enclosed(blue)), -9), 1.2) * 255))
    image.putalpha(mask)
    left, top, right, bottom = mask.point(lambda v: 255 if v > 127 else 0).getbbox()
    side, x, y = max(right - left, bottom - top), (left + right) // 2, (top + bottom) // 2
    return shrink(image.crop((x - side // 2, y - side // 2, x - side // 2 + side, y - side // 2 + side)), size)


def visible(background, foreground):
    """What a launcher shows before it cuts its shape."""
    full = background.convert('RGBA')
    full.alpha_composite(foreground)
    cut = round(full.width * (1 - VISIBLE_DP / CANVAS_DP) / 2)
    return full.crop((cut, cut, full.width - cut, full.height - cut))


def circle(square, size):
    mask = Image.new('L', (square.width * 2, square.height * 2), 0)
    ImageDraw.Draw(mask).ellipse((0, 0, mask.width - 1, mask.height - 1), fill=255)
    square = square.copy()
    square.putalpha(mask.resize(square.size, Image.LANCZOS))
    return shrink(square, size)


def webp(image):
    out = io.BytesIO()
    image.save(out, 'WEBP', lossless=True, quality=100, method=6)
    return out.getvalue()


def resources():
    background, foreground = layers()
    shown = visible(background, foreground)
    for density, factor in DENSITIES.items():
        folder = f'mipmap-{density}'
        layer, icon = round(CANVAS_DP * factor), round(48 * factor)
        yield f'{folder}/ic_launcher_background.webp', webp(shrink(background, layer))
        yield f'{folder}/ic_launcher_foreground.webp', webp(shrink(foreground, layer))
        yield f'{folder}/ic_launcher.webp', webp(legacy(icon))
        yield f'{folder}/ic_launcher_round.webp', webp(circle(shown, icon))


def main():
    parser = argparse.ArgumentParser(description='Derives the Android icon from the artwork.')
    parser.add_argument('--check', action='store_true', help='compare only')
    parser.add_argument('--out', type=Path, default=RES, help='another resource folder')
    options = parser.parse_args()
    wrong = []
    total = 0
    for name, data in resources():
        path = options.out / name
        total += len(data)
        if options.check:
            if not path.exists() or path.read_bytes() != data:
                wrong.append(name)
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
    if wrong:
        sys.exit('differs from the artwork: ' + ', '.join(wrong))
    print(f'{"checked" if options.check else "written"}: 20 files, {total / 1024:.0f} KB')


if __name__ == '__main__':
    main()
