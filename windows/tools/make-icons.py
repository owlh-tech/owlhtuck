"""Makes tuck-win's icons from the Mac app's.

    python windows/tools/make-icons.py

Writes windows/assets/owlhtuck.ico (the exe icon, from AppIcon.png) and
windows/assets/tray-owl.png (a white owl on transparent, for the tray, which
tuck-win recolours at run time). Needs Pillow.
"""

from pathlib import Path

from PIL import Image, ImageChops, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "macos" / "assets" / "AppIcon.png"
OUT = ROOT / "windows" / "assets"

ICO_SIZES = [16, 20, 24, 32, 40, 48, 64, 256]
TRAY = 64

# The Mac icon is a rounded square inside a transparent margin with a drop
# shadow. Windows icons have neither, so cut the square out on a clean mask.
SQUARE = (100, 100, 924, 924)
RADIUS = 0.23   # of the side, a little over macOS's corner so no shadow shows


def square(src):
    sq = src.crop(SQUARE)
    side = sq.width
    big = Image.new("L", (side * 4, side * 4), 0)
    ImageDraw.Draw(big).rounded_rectangle(
        (0, 0, side * 4 - 1, side * 4 - 1), radius=RADIUS * side * 4, fill=255)
    mask = big.resize((side, side), Image.LANCZOS)
    sq.putalpha(ImageChops.multiply(sq.getchannel("A"), mask))
    return sq


def owl_mask(sq):
    # The owl is white on navy: its alpha is how far a pixel is from navy
    # towards white. The navy is at most about 60 in luminance.
    lum = sq.convert("L")
    alpha = lum.point(lambda v: max(0, min(255, (v - 70) * 255 // (235 - 70))))
    alpha = ImageChops.multiply(alpha, sq.getchannel("A"))
    box = alpha.point(lambda v: 255 if v > 128 else 0).getbbox()
    owl = alpha.crop(box)
    # Fit into a square, centred, a pixel of air at the edges at 64 px.
    side = max(owl.size)
    pad = side // 30
    canvas = Image.new("L", (side + 2 * pad, side + 2 * pad), 0)
    canvas.paste(owl, ((canvas.width - owl.width) // 2, (canvas.height - owl.height) // 2))
    return canvas.resize((TRAY, TRAY), Image.LANCZOS)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    sq = square(Image.open(SRC).convert("RGBA"))

    # Each size resampled from the full image, not from the next size up.
    frames = [sq.resize((s, s), Image.LANCZOS) for s in ICO_SIZES]
    frames[-1].save(OUT / "owlhtuck.ico", format="ICO",
                    sizes=[(s, s) for s in ICO_SIZES], append_images=frames[:-1])

    mask = owl_mask(sq)
    tray = Image.new("RGBA", mask.size, (255, 255, 255, 0))
    tray.putalpha(mask)
    tray.save(OUT / "tray-owl.png", optimize=True)


if __name__ == "__main__":
    main()
