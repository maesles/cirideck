#!/usr/bin/env python3
"""Render the cirideck boot logo in the formats each boot stage needs.

    files/logo/boot-logo.png   preview
    files/logo/boot-logo.bmp   coreboot splash (CONFIG_BMP_LOGO): 24-bit,
                                     uncompressed, BITMAPINFOHEADER, < 1 MB
    files/logo/boot-logo.ppm   kernel boot logo
                                     (CONFIG_LOGO_LINUX_CLUT224_FILE): <= 224 colours
    <plymouth theme>/logo.png, cursor.png, cirideck.script
                                     Plymouth theme: the same logo with the
                                     cursor blinking (from cirideck.script.in)

The logo is drawn upright for the device's landscape (keyboard) orientation;
coreboot and fbcon rotate it onto the portrait panel, and Plymouth's drm
renderer does its own rotation (PLYMOUTH_ROTATE stays 0). Every stage centres
the same box on a black screen, so the hand-offs read as one splash.

The outputs are committed, so builds don't need Pillow. Re-run after editing:
    python3 scripts/make-logo.py [path/to/font.otf]
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "files" / "logo"
THEME = ROOT / "packaging" / "writerdeck" / "root" / "usr" / "share" / "plymouth" / "themes" / "cirideck"
# Zilla Slab SemiBold (Mozilla, SIL OFL 1.1 — see files/logo/fonts/OFL.txt)
FONT = sys.argv[1] if len(sys.argv) > 1 else str(OUT / "fonts" / "ZillaSlab-SemiBold.ttf")

TEXT = "cirideck"
SIZE = 160                    # font px; ~2000x1200 landscape panel
BG = (0, 0, 0)
INK = (236, 229, 214)         # warm paper white
CURSOR = (242, 169, 59)       # amber block cursor
PAD = 24
SS = 4                        # supersample factor for clean antialiasing
# Degrees counter-clockwise to turn the Plymouth images. 0: Plymouth's drm
# renderer already presents a landscape canvas on the Duet (verified on the
# device: 90 and 270 both came out sideways).
PLYMOUTH_ROTATE = 0


def render() -> tuple[Image.Image, Image.Image, Image.Image]:
    """Return (full logo, logo without the cursor, cursor alpha mask), all the
    same size, so the Plymouth layers line up exactly with the static logo."""
    font = ImageFont.truetype(FONT, SIZE * SS)
    probe = ImageDraw.Draw(Image.new("RGB", (1, 1)))
    l, t, r, b = probe.textbbox((0, 0), TEXT, font=font)
    asc, desc = font.getmetrics()
    adv = font.getlength("n")                 # one lowercase letter's width
    gap = int(adv * 0.30)
    cur_w, cur_h = int(adv * 0.62), int(asc * 0.72)

    w = (r - l) + gap + cur_w + 2 * PAD * SS
    h = (asc + desc) + 2 * PAD * SS
    text = Image.new("RGB", (w, h), BG)
    x0, y0 = PAD * SS - l, PAD * SS
    ImageDraw.Draw(text).text((x0, y0), TEXT, font=font, fill=INK)
    baseline = y0 + asc
    cx = PAD * SS + (r - l) + gap
    mask = Image.new("L", (w, h), 0)
    ImageDraw.Draw(mask).rectangle([cx, baseline - cur_h, cx + cur_w, baseline], fill=255)

    size = (w // SS, h // SS)
    text = text.resize(size, Image.LANCZOS)
    mask = mask.resize(size, Image.LANCZOS)
    full = text.copy()
    full.paste(Image.new("RGB", size, CURSOR), mask=mask)

    # trim to content + padding, so every stage centres the same box
    l, t, r, b = Image.eval(full, lambda v: 255 if v > 8 else 0).convert("L").getbbox()
    box = (l - PAD, t - PAD, r + PAD, b + PAD)
    return full.crop(box), text.crop(box), mask.crop(box)


def write_plymouth(text: Image.Image, mask: Image.Image) -> None:
    THEME.mkdir(parents=True, exist_ok=True)
    text = text.rotate(PLYMOUTH_ROTATE, expand=True)
    mask = mask.rotate(PLYMOUTH_ROTATE, expand=True)
    x0, y0, x1, y1 = mask.getbbox()
    cursor = Image.new("RGBA", mask.size, CURSOR + (0,))
    cursor.putalpha(mask)
    text.save(THEME / "logo.png")
    cursor.crop((x0, y0, x1, y1)).save(THEME / "cursor.png")
    tmpl = (OUT / "cirideck.script.in").read_text()
    (THEME / "cirideck.script").write_text(
        tmpl.replace("@CURSOR_X@", str(x0)).replace("@CURSOR_Y@", str(y0)))


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    img, text, mask = render()
    write_plymouth(text, mask)
    img.save(OUT / "boot-logo.png")
    img.save(OUT / "boot-logo.bmp")       # Pillow writes 24-bit BI_RGB

    q = img.quantize(colors=200, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE).convert("RGB")
    w, h = q.size
    px = q.load()
    with open(OUT / "boot-logo.ppm", "w") as f:
        f.write(f"P3\n# cirideck boot logo (scripts/make-logo.py)\n{w} {h}\n255\n")
        for y in range(h):
            f.write(" ".join(f"{px[x, y][0]} {px[x, y][1]} {px[x, y][2]}" for x in range(w)))
            f.write("\n")

    bmp = (OUT / "boot-logo.bmp").stat().st_size
    ncol = len(q.getcolors(1 << 16))
    print(f"{w}x{h}, bmp {bmp} bytes, ppm {ncol} colours -> {OUT}")
    assert bmp < 1 << 20, "coreboot BMP_LOGO must be < 1 MB uncompressed"
    assert ncol <= 224, "kernel clut224 logo must have <= 224 colours"


if __name__ == "__main__":
    main()
