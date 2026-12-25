#!/usr/bin/env python3
"""Проверка темы Wave Radio без зависимостей.

    python3 scripts/validate_theme.py theme.json [ещё.json ...]

Код выхода: 0 — ошибок нет (предупреждения возможны), 1 — есть ошибки.
"""
import json
import re
import sys
from pathlib import Path

# На Windows консоль может быть в cp1252: печатаем русский текст как UTF-8.
if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8")

COLOR_RE = re.compile(r"^#([0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$")
COLOR_KEYS = ["background", "surface", "primary", "secondary", "text", "textMuted"]
KNOWN = {
    "name", "author", "brightness", "colors", "gradient",
    "shape", "typography", "layout", "backgroundImage", "objects",
}
IMAGE_RE = re.compile(r'^(?!\.)(?!.*\.\.)[^\\/:*?"<>|\x00-\x1f]+\.(png|jpe?g|gif|webp|bmp)$', re.I)
ANCHORS = ("topLeft", "top", "topRight", "left", "center", "right",
           "bottomLeft", "bottom", "bottomRight")
MAX_OBJECTS = 8
BUNDLED = Path(__file__).resolve().parent.parent / "assets/themes/images"
# поле -> (минимум, максимум) или список допустимых значений
BACKGROUND_FIELDS = {
    "fit": ("cover", "contain", "fill", "tile"), "anchor": ANCHORS,
    "opacity": [0, 1], "blur": [0, 40],
}
OBJECT_FIELDS = {
    "anchor": ANCHORS, "size": [0.02, 1], "maxWidth": [0.02, 1],
    "x": [-0.5, 0.5], "y": [-0.5, 0.5], "opacity": [0, 1],
    "flip": (True, False), "layer": ("back", "front"),
}


def rgba(h):
    h = h.lstrip("#")
    if len(h) == 6:
        h = "FF" + h
    a, r, g, b = (int(h[i:i + 2], 16) for i in (0, 2, 4, 6))
    return a / 255, r, g, b


def lum(rgb):
    def ch(v):
        v /= 255
        return v / 12.92 if v <= 0.03928 else ((v + 0.055) / 1.055) ** 2.4
    r, g, b = rgb
    return 0.2126 * ch(r) + 0.7152 * ch(g) + 0.0722 * ch(b)


def blend(top, bottom):
    a, r, g, b = rgba(top)
    _, br, bg, bb = rgba(bottom)
    return (r * a + br * (1 - a), g * a + bg * (1 - a), b * a + bb * (1 - a))


def contrast(c1, c2):
    l1, l2 = lum(c1), lum(c2)
    hi, lo = max(l1, l2), min(l1, l2)
    return (hi + 0.05) / (lo + 0.05)


def check_image(where, v, fields, folder, errors, warns):
    """Картинка темы: имя файла, поля и наличие самого файла."""
    if not isinstance(v, dict):
        errors.append(f"{where} — объект с полем src")
        return
    src = v.get("src")
    if not isinstance(src, str) or len(src) > 120 or not IMAGE_RE.match(src):
        errors.append(f"{where}.src: нужно имя файла PNG, JPG, GIF, WebP или BMP без пути, получено {src!r}")
    elif not (folder / src).is_file() and not (BUNDLED / src).is_file():
        warns.append(f"{where}: рядом с темой нет файла {src}")
    for k, x in v.items():
        if k == "src":
            continue
        rule = fields.get(k)
        if rule is None:
            warns.append(f'{where}: неизвестное поле "{k}" будет проигнорировано')
        elif isinstance(rule, list):
            if isinstance(x, bool) or not isinstance(x, (int, float)) or not rule[0] <= x <= rule[1]:
                errors.append(f"{where}.{k} должно быть числом {rule[0]}…{rule[1]}")
        elif not any(x is r or (isinstance(x, str) and x == r) for r in rule):
            errors.append(f"{where}.{k}: допустимо {', '.join(json.dumps(r) for r in rule)}")


def check(d, folder=Path(".")):
    errors, warns = [], []
    if not isinstance(d, dict):
        return ["Корень должен быть объектом JSON"], []
    if not str(d.get("name", "")).strip():
        errors.append('Нет поля "name"')
    for k in d:
        if k not in KNOWN:
            warns.append(f'Неизвестное поле "{k}" будет проигнорировано')
    if d.get("brightness", "dark") not in ("dark", "light"):
        errors.append('"brightness" должно быть "dark" или "light"')

    colors = d.get("colors")
    if not isinstance(colors, dict):
        errors.append('"colors" должно быть объектом')
        colors = {}
    for k, v in colors.items():
        if k not in COLOR_KEYS:
            warns.append(f'Неизвестный цвет "{k}"')
        elif not isinstance(v, str) or not COLOR_RE.match(v):
            errors.append(f'colors.{k}: нужен формат #RRGGBB или #AARRGGBB, получено {v!r}')

    g = d.get("gradient")
    if g is not None:
        if not isinstance(g, list) or len(g) < 2:
            errors.append('"gradient" — список минимум из 2 цветов')
        else:
            for i, v in enumerate(g):
                if not isinstance(v, str) or not COLOR_RE.match(v):
                    errors.append(f"gradient[{i}]: неверный цвет {v!r}")

    bg = d.get("backgroundImage")
    if bg is not None:
        check_image("backgroundImage", bg, BACKGROUND_FIELDS, folder, errors, warns)
    objects = d.get("objects")
    if objects is not None and not isinstance(objects, list):
        errors.append('"objects" — список картинок')
    for i, o in enumerate(objects if isinstance(objects, list) else []):
        check_image(f"objects[{i}]", o, OBJECT_FIELDS, folder, errors, warns)
    if isinstance(objects, list) and len(objects) > MAX_OBJECTS:
        warns.append(f"objects: показываются только первые {MAX_OBJECTS}")

    r = (d.get("shape") or {}).get("radius")
    if r is not None and (not isinstance(r, (int, float)) or not 0 <= r <= 40):
        errors.append("shape.radius должен быть числом 0–40")
    typo = d.get("typography") or {}
    fs = typo.get("fontScale")
    if fs is not None and (not isinstance(fs, (int, float)) or not 0.8 <= fs <= 1.4):
        errors.append("typography.fontScale должен быть числом 0.8–1.4")
    ff = typo.get("fontFamily")
    if ff is not None and not isinstance(ff, str):
        errors.append("typography.fontFamily — строка или null")
    lay = d.get("layout") or {}
    if lay.get("stationView") not in (None, "list", "grid"):
        errors.append('layout.stationView: "list" или "grid"')
    if lay.get("playerBar") not in (None, "docked", "floating"):
        errors.append('layout.playerBar: "docked" или "floating"')
    if "showArtwork" in lay and not isinstance(lay["showArtwork"], bool):
        errors.append("layout.showArtwork должен быть true/false")

    if not errors:
        dark = d.get("brightness", "dark") == "dark"
        bg = colors.get("background", "#101216" if dark else "#F4F5F8")
        sf = colors.get("surface", "#1A1D24" if dark else "#FFFFFF")
        solid = blend(sf, bg)
        bgc = rgba(bg)[1:]
        tx = colors.get("text", "#E8EAF0" if dark else "#1B1E27")
        pr = colors.get("primary", "#6C8CFF")
        mu = colors.get("textMuted", "#8A90A0" if dark else "#6B7280")
        for label, a, b, need in [
            ("text на background", blend(tx, bg), bgc, 4.5),
            ("text на surface", blend(tx, bg), solid, 4.5),
            ("primary на surface", blend(pr, bg), solid, 3.0),
            ("textMuted на surface", blend(mu, bg), solid, 3.0),
        ]:
            ratio = contrast(a, b)
            if ratio < need:
                warns.append(f"Низкий контраст {label}: {ratio:.1f}:1 (нужно от {need})")
        if dark and lum(bgc) > 0.4:
            warns.append('brightness "dark", но фон светлый')
        if not dark and lum(bgc) < 0.3:
            warns.append('brightness "light", но фон тёмный')
    return errors, warns


def main(argv):
    if not argv:
        print(__doc__)
        return 2
    bad = False
    for path in argv:
        try:
            with open(path, encoding="utf-8") as f:
                data = json.load(f)
        except Exception as e:  # noqa: BLE001
            print(f"{path}: не JSON — {e}")
            bad = True
            continue
        errors, warns = check(data, Path(path).resolve().parent)
        status = "ОШИБКА" if errors else "ok"
        print(f"{path}: {status}")
        for e in errors:
            print("  ✗", e)
        for w in warns:
            print("  !", w)
        bad = bad or bool(errors)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
