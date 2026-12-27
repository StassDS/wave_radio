#!/usr/bin/env python3
"""Рисует иконку приложения (нужен Pillow: pip install pillow).

Создаёт в assets/icon/: icon.png (1024), icon_foreground.png (для адаптивной
иконки Android), icon_256.png (для AppImage) и tv_banner.png (меню Android TV). Готовые файлы лежат в проекте,
скрипт нужен только если хотите поменять рисунок.
"""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

OUT = Path(__file__).resolve().parent.parent / "assets" / "icon"
OUT.mkdir(parents=True, exist_ok=True)

S = 2048  # рисуем крупно, потом уменьшаем (сглаживание)


def gradient(size, c1, c2):
    img = Image.new("RGB", (size, size))
    px = img.load()
    for y in range(size):
        for x in range(size):
            t = (x + y) / (2 * (size - 1))
            px[x, y] = tuple(int(c1[i] + (c2[i] - c1[i]) * t) for i in range(3))
    return img


def waves(draw, scale=1.0, cx=0.5, cy=0.5, color=(255, 255, 255, 255)):
    """Точка и три дуги «радиоволны» в правом верхнем квадранте."""
    ox, oy = 0.30, 0.70  # положение точки в исходной сетке 0..1
    dx, dy = (cx - 0.51) * S, (cy - 0.49) * S

    def p(u, v):
        return (
            (0.5 + (u - 0.5) * scale) * S + dx,
            (0.5 + (v - 0.5) * scale) * S + dy,
        )

    px, py = p(ox, oy)
    dot = 0.065 * S * scale
    draw.ellipse([px - dot, py - dot, px + dot, py + dot], fill=color)

    width = int(0.055 * S * scale)
    for r in (0.19, 0.31, 0.43):
        rr = r * S * scale
        draw.arc([px - rr, py - rr, px + rr, py + rr], 270, 360, fill=color, width=width)
        cap = width / 2
        # круглые концы дуг
        for ex, ey in ((px, py - rr + cap), (px + rr - cap, py)):
            draw.ellipse([ex - cap, ey - cap, ex + cap, ey + cap], fill=color)


# Полная иконка: скруглённый квадрат с градиентом
bg = gradient(S, (79, 107, 237), (142, 227, 200)).convert("RGBA")
mask = Image.new("L", (S, S), 0)
ImageDraw.Draw(mask).rounded_rectangle([0, 0, S - 1, S - 1], radius=int(S * 0.22), fill=255)
icon = Image.new("RGBA", (S, S), (0, 0, 0, 0))
icon.paste(bg, (0, 0), mask)
waves(ImageDraw.Draw(icon))
icon.resize((1024, 1024), Image.LANCZOS).save(OUT / "icon.png")
icon.resize((256, 256), Image.LANCZOS).save(OUT / "icon_256.png")

# Передний план адаптивной иконки: только волны, в безопасной зоне (≈62%)
fg = Image.new("RGBA", (S, S), (0, 0, 0, 0))
waves(ImageDraw.Draw(fg), scale=0.62)
fg.resize((1024, 1024), Image.LANCZOS).save(OUT / "icon_foreground.png")

# Карточка 16:9 для меню Android TV: волны и название
W, H = 1280, 720
banner = gradient(W, (79, 107, 237), (142, 227, 200)).crop((0, (W - H) // 2, W, (W + H) // 2))
sign = Image.new("RGBA", (S, S), (0, 0, 0, 0))
waves(ImageDraw.Draw(sign), scale=0.9)
sign = sign.resize((420, 420), Image.LANCZOS)
banner.paste(sign, (90, 150), sign)
for name in ("segoeuib.ttf", "DejaVuSans-Bold.ttf", "arialbd.ttf"):
    try:
        font = ImageFont.truetype(name, 190)
        break
    except OSError:
        continue
else:
    raise SystemExit("Нет жирного шрифта с кириллицей для tv_banner.png")
ImageDraw.Draw(banner).text((530, H // 2), "Волна", font=font, fill="white", anchor="lm")
banner.resize((640, 360), Image.LANCZOS).save(OUT / "tv_banner.png")

print("Иконки сохранены в", OUT)
