"""Draws the app's icon for the web, Windows and Android versions: a page with a highlighted line and a pen stroke."""

from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
N = 1024


def draw(rounded: bool, scale: float) -> Image.Image:
    im = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    d.rounded_rectangle((0, 0, N - 1, N - 1), 200 if rounded else 0, fill="#35618E")
    s = lambda *v: [N / 2 + (x - N / 2) * scale for x in v]
    d.rounded_rectangle(s(252, 162, 772, 862), 44 * scale, fill="white")
    for y, right in ((282, 692), (522, 692), (612, 560)):
        d.rounded_rectangle(s(332, y, right, y + 34), 17 * scale, fill="#B4BECB")
    d.rounded_rectangle(s(312, 372, 712, 456), 16 * scale, fill="#FFD84D")
    d.rounded_rectangle(s(332, 397, 692, 431), 17 * scale, fill="#5B6675")
    pts = [(340, 770), (420, 722), (480, 776), (560, 716), (690, 752)]
    curve = []
    for i in range(len(pts) - 1):  # a smooth line through the points
        p = [pts[max(i - 1, 0)], pts[i], pts[i + 1], pts[min(i + 2, len(pts) - 1)]]
        for k in range(41):
            t = k / 40
            curve.append(tuple(0.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - e) * t**2 + (3 * b - a - 3 * c + e) * t**3)
                               for a, b, c, e in zip(*p)))
    r = 17 * scale
    for x, y in curve:
        x, y = s(x, y)
        d.ellipse((x - r, y - r, x + r, y + r), fill="#D32F2F")
    return im


def save(im: Image.Image, size: int, path: str) -> None:
    im.resize((size, size), Image.LANCZOS).save(ROOT / path)


full, small, app = draw(False, 1), draw(False, 0.86), draw(True, 1)
for n in (192, 512):
    save(full, n, f"web/icons/Icon-{n}.png")
    save(small, n, f"web/icons/Icon-maskable-{n}.png")
save(full.convert("RGB"), 180, "web/icons/apple-touch-icon.png")
save(app, 32, "web/favicon.png")
app.save(ROOT / "windows/runner/resources/app_icon.ico", sizes=[(n, n) for n in (16, 24, 32, 48, 64, 128, 256)])
for name, n in (("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)):
    save(app, n, f"android/app/src/main/res/mipmap-{name}/ic_launcher.png")
