"""生成 iOS 图标（不透明、不圆角，系统自己裁圆）。"""
from PIL import Image, ImageDraw, ImageFilter
import os

S = 1024
TOP = (22, 28, 38)
BOT = (8, 12, 18)
GREEN = (56, 245, 176)


def bolt_polygon(k=0.84):
    pts = [(632, 120), (300, 586), (472, 586), (398, 906), (742, 418), (536, 418)]
    return [(512 + (x - 512) * k, 512 + (y - 512) * k) for x, y in pts]


def render() -> Image.Image:
    img = Image.new("RGB", (S, S), BOT)
    d = ImageDraw.Draw(img)
    for y in range(S):
        t = y / (S - 1)
        d.line([(0, y), (S, y)],
               fill=tuple(int(TOP[i] + (BOT[i] - TOP[i]) * t) for i in range(3)))

    glow = Image.new("RGB", (S, S), (0, 0, 0))
    ImageDraw.Draw(glow).polygon(bolt_polygon(), fill=(30, 120, 90))
    img = Image.blend(img, glow.filter(ImageFilter.GaussianBlur(56)), 0.55)

    body = Image.new("RGB", (S, S), (0, 0, 0))
    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).polygon(bolt_polygon(), fill=255)
    body.paste(Image.new("RGB", (S, S), GREEN), (0, 0), mask)
    img.paste(body, (0, 0), mask)
    return img


def main():
    out = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "build", "icons")
    os.makedirs(out, exist_ok=True)
    base = render()
    for name, size in (("Icon60x60@2x.png", 120), ("Icon60x60@3x.png", 180), ("Icon1024.png", 1024)):
        base.resize((size, size), Image.LANCZOS).save(os.path.join(out, name))
    print("icons ->", out)


if __name__ == "__main__":
    main()
