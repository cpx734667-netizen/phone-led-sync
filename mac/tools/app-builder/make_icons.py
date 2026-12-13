from PIL import Image, ImageDraw, ImageFilter

S = 1024
BG_TOP = (22, 28, 38, 255)
BG_BOT = (8, 12, 18, 255)
GREEN = (56, 245, 176, 255)
RED = (255, 77, 94, 255)


def rounded_bg():
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    grad = Image.new("RGBA", (S, S))
    d = ImageDraw.Draw(grad)
    for y in range(S):
        t = y / (S - 1)
        c = tuple(int(BG_TOP[i] + (BG_BOT[i] - BG_TOP[i]) * t) for i in range(3)) + (255,)
        d.line([(0, y), (S, y)], fill=c)
    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, S - 1, S - 1], radius=228, fill=255)
    img.paste(grad, (0, 0), mask)
    # 一圈很淡的高光描边
    edge = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(edge).rounded_rectangle([6, 6, S - 7, S - 7], radius=222,
                                           outline=(80, 110, 130, 90), width=6)
    img = Image.alpha_composite(img, edge)
    return img, mask


def bolt_polygon():
    # 经典闪电形状（缩到 84% 并居中，四周留出图标边距）
    pts = [(632, 120), (300, 586), (472, 586),
           (398, 906), (742, 418), (536, 418)]
    k = 0.84
    cx, cy = 512, 512
    return [(cx + (x - cx) * k, cy + (y - cy) * k) for x, y in pts]


def bolt_icon():
    img, _ = rounded_bg()
    glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.polygon(bolt_polygon(), fill=(56, 245, 176, 200))
    glow = glow.filter(ImageFilter.GaussianBlur(46))
    img = Image.alpha_composite(img, glow)
    body = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(body).polygon(bolt_polygon(), fill=GREEN)
    img = Image.alpha_composite(img, body)
    # 顶部再叠一层浅色高光，让闪电有厚度
    hi = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(hi).polygon(bolt_polygon(), fill=(210, 255, 238, 70))
    img = Image.alpha_composite(img, Image.composite(
        hi, Image.new("RGBA", (S, S), (0, 0, 0, 0)),
        Image.new("L", (S, S), 255)).filter(ImageFilter.GaussianBlur(1)))
    return img


def stop_icon():
    img, _ = rounded_bg()
    glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(glow).rounded_rectangle([300, 300, 724, 724], radius=140, fill=(255, 77, 94, 180))
    img = Image.alpha_composite(img, glow.filter(ImageFilter.GaussianBlur(50)))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle([268, 268, 756, 756], radius=150, fill=RED)
    d.rounded_rectangle([300, 300, 724, 724], radius=130,
                        outline=(255, 190, 196, 160), width=8)
    d.rounded_rectangle([410, 410, 614, 614], radius=34, fill=(255, 245, 246, 255))
    return img


bolt_icon().save("start_1024.png")
stop_icon().save("stop_1024.png")
print("icons written")
