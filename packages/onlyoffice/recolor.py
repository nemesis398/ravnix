"""Move ONLYOFFICE's icons onto the theme's colors.

    recolor.py COLORS FILE...           rewrite each FILE in place
    recolor.py --check COLORS FILE...   exit 1 if a color is off COLORS

COLORS is a JSON file mapping every target name below to "#rrggbb". A
color's target comes from its hue and lightness, not from a list of
ONLYOFFICE's colors, so the shades between two colors move too. There are
two schemes, chosen by the file's kind:

*.png, the toolbar's icon sprites. Every pixel that is not fully transparent
gets its target and keeps its alpha, so the edges, which ONLYOFFICE smooths
through alpha, stay smooth.

    grey, light (l >= 0.75)      text       the glyph of the dark theme
    grey, middle                 secondary  a dimmed glyph
    grey, dark (l < 0.45)        canvas     the glyph of the light theme
    blue, saturated              accent     the highlight
    blue, a pale tint (l >= .8)  label      the highlight's second tone
    purple                       accent
    green / teal / red /
    orange / yellow              the state hue of the same name

*.svg whole, and *.html inside its <svg> elements and in its tiles' label
colors (gradientColorStart and the like): the file-type icons and the start
page's tiles. Every hex color literal (#rgb, #rrggbb) gets its
target. These icons say which kind of file a thing is, so a hue keeps its
name rather than becoming the accent, and their white page goes dark:

    grey, near white (l >= 0.9)  wash       the page, and the letter on a badge
    grey, middle                 muted      the page's outline
    grey, dark (l < 0.45)        text       a glyph on the page
    each hue, tints included     the Catppuccin hue nearest to it that
                                 carries no state (docs/style.md): red Pink,
                                 orange Flamingo, yellow Rosewater, and Green,
                                 Teal, Blue, Lavender, Pink; a gradient
                                 between two shades of one hue turns flat

Named colors in fill, stroke and stop-color attributes (white, black, gray)
are recolored like their hex value. --check also refuses any named color
left there and any hex with alpha (#rgba, #rrggbbaa).

A PNG that is not one (some "PNGs" of 9.4.0 and 10.0.0 are empty files) is
skipped and named on stderr.
"""

import json
import re
import sys

import numpy as np
from PIL import Image

PNG_MAGIC = b"\x89PNG\r\n\x1a\n"
NAMES = [
    "text", "secondary", "canvas", "label", "accent", "wash", "muted",
    "red", "peach", "yellow", "green", "teal", "blue", "lavender", "pink",
    "flamingo", "rosewater",
]
HEX = re.compile(r"#([0-9a-fA-F]{6}|[0-9a-fA-F]{3})(?![0-9a-fA-F])")
# A color the check refuses outright: a hex with alpha, or a named color in
# an attribute (`fill="gray"`), which the start page's SVGs use.
NAMED = {"white": "#ffffff", "black": "#000000", "gray": "#808080", "grey": "#808080"}
NAMED_ATTR = re.compile(r'(?:fill|stroke|stop-color)="(white|black|gr[ae]y)"')
ALPHA_HEX = re.compile(r"#(?:[0-9a-fA-F]{8}|[0-9a-fA-F]{4})(?![0-9a-fA-F])")
# In a .html file: the inline SVG, and the start page's script values of its
# tiles' labels. An SVG ends before the next one begins: 10.0.0's start page
# keeps templates like `<svg class=icon><use href=#pin>` in its script, never
# closed, and a region from one of them to the next `</svg>` took in the
# page's CSS.
HTML_REGIONS = re.compile(
    r'<svg[\s>](?:(?!<svg[\s>]).)*?</svg>|(?:gradientColor(?:Start|End)|bgColorWinXP):"#[0-9a-fA-F]{3,6}"', re.S
)


def rgb(hex_color):
    h = hex_color.lstrip("#")
    if len(h) == 3:
        h = "".join(c * 2 for c in h)
    return [int(h[i : i + 2], 16) for i in (0, 2, 4)]


def hls(px):
    """Hue in degrees, lightness and chroma of an (n, 3) uint8 array."""
    c = px.astype(np.float64) / 255.0
    mx, mn = c.max(axis=1), c.min(axis=1)
    chroma = mx - mn
    r, g, b = c[:, 0], c[:, 1], c[:, 2]
    safe = np.where(chroma == 0, 1, chroma)
    hue = np.select(
        [mx == r, mx == g],
        [((g - b) / safe) % 6, (b - r) / safe + 2],
        (r - g) / safe + 4,
    ) * 60.0
    return hue, (mx + mn) / 2, chroma


def classify(px, scheme):
    """The index into NAMES of every color of an (n, 3) uint8 array."""
    hue, light, chroma = hls(px)
    grey = chroma < 0.08
    if scheme == "icon":
        greys = [(light >= 0.75, "text"), ((light >= 0.45) & (light < 0.75), "secondary"), (light < 0.45, "canvas")]
        bands = [
            ((hue >= 330) | (hue < 15), "red"),
            ((hue >= 15) & (hue < 40), "peach"),
            ((hue >= 40) & (hue < 75), "yellow"),
            ((hue >= 75) & (hue < 165), "green"),
            ((hue >= 165) & (hue < 195), "teal"),
            ((hue >= 195) & (hue < 260) & (light < 0.8), "accent"),
            ((hue >= 195) & (hue < 260) & (light >= 0.8), "label"),
            ((hue >= 260) & (hue < 330), "accent"),
        ]
    else:
        greys = [(light >= 0.9, "wash"), ((light >= 0.45) & (light < 0.9), "muted"), (light < 0.45, "text")]
        bands = [
            ((hue >= 345) | (hue < 15), "pink"),
            ((hue >= 15) & (hue < 40), "flamingo"),
            ((hue >= 40) & (hue < 75), "rosewater"),
            ((hue >= 75) & (hue < 165), "green"),
            ((hue >= 165) & (hue < 195), "teal"),
            ((hue >= 195) & (hue < 245), "blue"),
            ((hue >= 245) & (hue < 290), "lavender"),
            ((hue >= 290) & (hue < 345), "pink"),
        ]
    out = np.full(len(px), -1)
    for mask, name in greys:
        out[grey & mask] = NAMES.index(name)
    for mask, name in bands:
        out[~grey & mask] = NAMES.index(name)
    assert (out >= 0).all(), "a color fell through every class"
    return out


def png(path, lut, allowed, check):
    with open(path, "rb") as f:
        if f.read(8) != PNG_MAGIC:
            print(f"recolor: skipped {path}: not a PNG", file=sys.stderr)
            return True
    img = np.array(Image.open(path).convert("RGBA"))
    seen = img[:, :, 3] > 0
    px = img[:, :, :3][seen]
    if check:
        return report(path, {str(tuple(p)) for p in np.unique(px, axis=0).tolist()} - {str(c) for c in allowed})
    img[:, :, :3][seen] = lut[classify(px, "icon")]
    Image.fromarray(img, "RGBA").save(path, optimize=True)
    return True


def svg(path, lut, allowed, check):
    with open(path, encoding="utf-8") as f:
        text = f.read()
    regions = [m.span() for m in HTML_REGIONS.finditer(text)] if path.endswith(".html") else [(0, len(text))]
    found = sorted(
        [(m.start(), m.end(), m.group(0)) for a, b in regions for m in HEX.finditer(text, a, b)]
        + [(m.start(1), m.end(1), NAMED[m.group(1)]) for a, b in regions for m in NAMED_ATTR.finditer(text, a, b)]
    )
    if check:
        named = [m.group(1) for a, b in regions for m in NAMED_ATTR.finditer(text, a, b)]
        alpha = [m.group(0) for a, b in regions for m in ALPHA_HEX.finditer(text, a, b)]
        off = {tuple(rgb(h)) for _, _, h in found} - allowed
        return report(path, {str(c) for c in off} | set(named) | set(alpha))
    if not found:
        return True
    px = np.array([rgb(h) for _, _, h in found], dtype=np.uint8)
    new = ["#%02x%02x%02x" % tuple(lut[i]) for i in classify(px, "kind")]
    parts, last = [], 0
    for (start, end, _), color in zip(found, new):
        parts += [text[last:start], color]
        last = end
    with open(path, "w", encoding="utf-8") as f:
        f.write("".join(parts) + text[last:])
    return True


def report(path, off):
    if off:
        print(f"recolor: {path}: {len(off)} colors off the theme, e.g. {sorted(off)[:3]}", file=sys.stderr)
    return not off


def main(argv):
    check = argv[:1] == ["--check"]
    if check:
        argv = argv[1:]
    if len(argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2
    with open(argv[0]) as f:
        given = json.load(f)
    missing = set(NAMES) - set(given)
    if missing:
        print(f"recolor: COLORS lacks {sorted(missing)}", file=sys.stderr)
        return 2
    lut = np.array([rgb(given[n]) for n in NAMES], dtype=np.uint8)
    allowed = {tuple(v) for v in lut.tolist()}
    ok = True
    for path in argv[1:]:
        if path.endswith(".png"):
            ok &= png(path, lut, allowed, check)
        elif path.endswith((".svg", ".html")):
            ok &= svg(path, lut, allowed, check)
        else:
            print(f"recolor: {path}: neither .png, .svg nor .html", file=sys.stderr)
            return 2
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
