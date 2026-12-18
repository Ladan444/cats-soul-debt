"""Рисует недостающие иконки предметов 20×20 скриптом (в тон иконок из листов автора: тёмный контур, мягкие тона):
honey, agata_ingredients, honey_bun; tincture_liara берётся копией флакона icon_item_placeholder (это и есть настойка).
Крупно (×8) → Lanczos → адаптивная палитра, как в icon_pipeline.py --smooth. Запуск: python Tools/draw_item_icons.py
Когда художница нарисует настоящие иконки — просто заменить файлы icon_<id>.png в Game/CatsSoulDebt/assets/ui/."""
import shutil
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "Game" / "CatsSoulDebt" / "assets" / "ui"
K = 8
S = 20 * K
OUTLINE = (42, 30, 24, 255)
INK = (30, 22, 16, 255)


def canvas():
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    return im, ImageDraw.Draw(im)


def outlined(d, shape, fill, w=K, outline=OUTLINE):
    """shape: ('ellipse'|'rrect'|'poly', args) с тёмным контуром толщиной w."""
    kind, a = shape
    if kind == "ellipse":
        d.ellipse(a, fill=fill, outline=outline, width=w)
    elif kind == "rrect":
        d.rounded_rectangle(a[0], radius=a[1], fill=fill, outline=outline, width=w)
    else:
        d.polygon(a, fill=fill, outline=outline)
        d.line(list(a) + [a[0]], fill=outline, width=w, joint="curve")


def finish(im: Image.Image, name: str, colors: int = 14) -> None:
    arr = np.asarray(im.resize((20, 20), Image.LANCZOS)).astype(np.float32)
    a = np.clip(arr[..., 3] / 255.0, 0, 1)
    rgb = Image.fromarray(arr[..., :3].astype(np.uint8)).quantize(colors=colors, method=Image.MEDIANCUT, dither=Image.NONE).convert("RGB")
    out = np.dstack([np.asarray(rgb), np.where(a >= 0.5, 255, 0).astype(np.uint8)])
    Image.fromarray(out, "RGBA").save(OUT / f"icon_{name}.png")
    print("  icon_%s.png" % name)


def honey():
    im, d = canvas()
    outlined(d, ("rrect", ((34, 44, 126, 144), 30)), (222, 160, 48, 255))          # горшок
    d.rounded_rectangle((44, 56, 70, 130), radius=12, fill=(246, 206, 96, 255))     # блик
    outlined(d, ("rrect", ((28, 22, 132, 52), 10)), (138, 94, 58, 255))             # крышка-тряпица
    d.line([(32, 50), (128, 50)], fill=(228, 200, 150, 255), width=K // 2)           # бечёвка
    d.polygon([(100, 52), (118, 52), (116, 86), (109, 94), (102, 86)], fill=(240, 180, 56, 255))   # потёк
    outlined(d, ("rrect", ((52, 96, 108, 128), 8)), (232, 214, 176, 255), w=K // 2)  # этикетка
    d.line([(60, 108), (100, 108)], fill=(138, 94, 58, 255), width=K // 2)
    finish(im, "honey")


def agata_ingredients():
    im, d = canvas()
    outlined(d, ("ellipse", (26, 44, 134, 148)), (150, 154, 160, 255))               # мешочек
    d.ellipse((42, 62, 80, 112), fill=(190, 194, 198, 255))                          # блик
    outlined(d, ("poly", [(56, 50), (66, 20), (76, 44), (86, 16), (96, 46), (106, 50)]), (120, 124, 132, 255))  # стянутая горловина
    d.line([(52, 52), (108, 52)], fill=(138, 94, 58, 255), width=K)                  # бечёвка
    d.polygon([(100, 78), (114, 78), (106, 96), (118, 96), (98, 126), (104, 104), (94, 104)], fill=(250, 220, 90, 255), outline=OUTLINE)  # искра «грозы»
    d.ellipse((38, 112, 46, 120), fill=(176, 122, 224, 255))
    d.ellipse((60, 126, 66, 132), fill=(176, 122, 224, 255))
    finish(im, "agata_ingredients")


def honey_bun():
    im, d = canvas()
    outlined(d, ("ellipse", (14, 48, 146, 146)), (206, 140, 62, 255))                # булка
    d.chord((30, 56, 132, 116), 180, 360, fill=(236, 176, 84, 255))                  # румяная корка
    d.ellipse((42, 62, 76, 80), fill=(250, 214, 140, 255))                           # блик
    outlined(d, ("poly", [(34, 78), (126, 78), (122, 96), (112, 92), (108, 112), (98, 98), (88, 118), (78, 100), (64, 116), (56, 96), (44, 100)]), (244, 190, 60, 255), w=K // 2)   # мёд
    d.line([(24, 128), (136, 128)], fill=(150, 96, 48, 255), width=K)               # низ
    finish(im, "honey_bun")


def _stroke_poly(d, pts, fill, w):
    d.line(pts, fill=fill, width=w, joint="curve")
    r = w // 2
    for x, y in (pts[0], pts[-1]):
        d.ellipse((x - r, y - r, x + r, y + r), fill=fill)


def fishing_rod():
    im, d = canvas()
    # Тонкая леска от кончика дугообразного удилища к поплавку и крючку
    line_pts = [(140, 32), (136, 56), (132, 74)]
    _stroke_poly(d, line_pts, INK, 10)
    _stroke_poly(d, line_pts, (224, 228, 232, 255), 5)
    hook_stem = [(132, 114), (132, 138), (120, 144), (110, 134), (114, 122)]
    _stroke_poly(d, hook_stem, INK, 11)
    _stroke_poly(d, hook_stem, (200, 210, 220, 255), 5)

    # Изогнутое ореховое удилище с плавным изгибом вершинки к воде
    rod_pts = [(20, 140), (48, 106), (78, 72), (104, 46), (124, 34), (140, 32)]
    _stroke_poly(d, rod_pts, INK, 22)
    _stroke_poly(d, [(20, 140), (46, 108)], INK, 28)  # рукоять
    _stroke_poly(d, rod_pts, (154, 98, 52, 255), 10)
    _stroke_poly(d, [(20, 140), (46, 108)], (104, 62, 34, 255), 14)
    _stroke_poly(d, [(48, 104), (78, 70), (104, 44), (124, 32)], (202, 146, 84, 255), 4)
    outlined(d, ("ellipse", (40, 98, 60, 118)), (218, 176, 76, 255), w=K // 2, outline=INK)

    # Контрастный красно-белый поплавок
    outlined(d, ("ellipse", (114, 72, 148, 116)), (248, 244, 236, 255), w=K, outline=INK)
    d.chord((118, 76, 144, 112), 180, 360, fill=(224, 48, 42, 255))
    d.line([(118, 94), (144, 94)], fill=INK, width=5)
    finish(im, "fishing_rod", colors=20)


def fish_perch():
    im, d = canvas()
    # Хвост и плавники (красно-оранжевые акценты)
    outlined(d, ("poly", [(38, 84), (14, 58), (22, 84), (14, 112)]), (218, 86, 44, 255), w=K, outline=INK)
    outlined(d, ("poly", [(52, 56), (62, 28), (74, 40), (84, 26), (96, 40), (106, 34), (112, 56)]), (126, 140, 72, 255), w=K, outline=INK)
    outlined(d, ("poly", [(44, 106), (34, 130), (62, 118)]), (228, 76, 38, 255), w=K, outline=INK)
    outlined(d, ("poly", [(84, 112), (76, 138), (106, 122)]), (228, 76, 38, 255), w=K, outline=INK)
    # Тело окуня
    body = [(34, 84), (52, 58), (84, 48), (118, 54), (144, 78), (142, 92), (114, 114), (78, 116), (48, 104)]
    outlined(d, ("poly", body), (128, 154, 78, 255), w=K, outline=INK)
    d.polygon([(40, 80), (54, 62), (84, 52), (116, 58), (136, 76), (104, 78), (64, 78)], fill=(74, 106, 48, 255))
    d.polygon([(52, 96), (82, 110), (114, 108), (134, 90), (96, 94)], fill=(232, 228, 190, 255))
    # Вертикальные тёмные полосы
    for x in (58, 74, 90, 106):
        d.line([(x, 56), (x - 4, 98)], fill=(38, 56, 28, 255), width=8)
    # Жабра, грудной плавник, яркий глаз
    d.arc((102, 66, 120, 104), 120, 240, fill=INK, width=5)
    d.polygon([(104, 88), (86, 98), (92, 110)], fill=(230, 82, 42, 255))
    d.ellipse((114, 64, 134, 84), fill=(246, 224, 112, 255), outline=INK, width=5)
    d.ellipse((121, 71, 129, 79), fill=INK)
    finish(im, "fish_perch", colors=18)


def fish_crucian():
    im, d = canvas()
    # Хвост и округлые плавники
    outlined(d, ("poly", [(42, 82), (14, 54), (22, 82), (14, 110)]), (194, 132, 46, 255), w=K, outline=INK)
    outlined(d, ("poly", [(58, 48), (68, 24), (104, 28), (112, 52)]), (204, 144, 50, 255), w=K, outline=INK)
    outlined(d, ("poly", [(68, 118), (62, 138), (94, 128)]), (204, 144, 50, 255), w=K, outline=INK)
    # Единый упитанный контур карася с заострённым носиком справа
    body = [
        (36, 82), (48, 54), (78, 40), (112, 44), (136, 62), (148, 82),
        (144, 96), (118, 118), (82, 126), (50, 112),
    ]
    outlined(d, ("poly", body), (232, 174, 58, 255), w=K, outline=INK)
    # Коричнево-золотая спинка, яркий бочок, светлое брюшко
    d.polygon([(46, 70), (54, 54), (80, 44), (112, 48), (134, 66), (108, 68), (66, 68)], fill=(166, 104, 34, 255))
    d.ellipse((54, 64, 114, 102), fill=(250, 214, 108, 255))
    d.polygon([(56, 104), (84, 120), (116, 114), (134, 96), (96, 102)], fill=(244, 224, 168, 255))
    # Жабра, грудной плавник, чёткий глаз
    d.arc((102, 62, 122, 106), 115, 245, fill=(112, 68, 22, 255), width=6)
    d.polygon([(102, 88), (82, 98), (88, 112)], fill=(208, 146, 52, 255), outline=INK)
    d.ellipse((116, 66, 136, 86), fill=(248, 236, 188, 255), outline=INK, width=5)
    d.ellipse((123, 73, 131, 81), fill=INK)
    finish(im, "fish_crucian", colors=18)


def fish_pike():
    im, d = canvas()
    # Вильчатый хвост
    outlined(d, ("poly", [(38, 114), (12, 108), (24, 128), (16, 148), (44, 132)]), (82, 122, 94, 255), w=K, outline=INK)
    # Сдвинутые назад спинной и анальный плавники
    outlined(d, ("poly", [(38, 106), (34, 80), (60, 82), (62, 100)]), (88, 128, 96, 255), w=K, outline=INK)
    outlined(d, ("poly", [(50, 128), (58, 148), (78, 132), (70, 114)]), (88, 128, 96, 255), w=K, outline=INK)
    # Длинное прогонистое тело-торпеда и острая пасть
    body = [
        (28, 120), (58, 86), (92, 54), (120, 32), (148, 24),
        (146, 38), (128, 52), (102, 78), (72, 106), (44, 128),
    ]
    outlined(d, ("poly", body), (92, 138, 102, 255), w=K, outline=INK)
    # Тёмно-сизая спина и светлое брюшко
    d.polygon([(38, 114), (64, 86), (94, 56), (122, 36), (142, 28), (120, 48), (82, 82), (48, 112)], fill=(52, 92, 74, 255))
    d.polygon([(50, 122), (80, 96), (110, 68), (132, 48), (114, 56), (78, 88), (48, 116)], fill=(208, 222, 186, 255))
    # Светлые оливково-жёлтые пятнышки по боку
    for px, py in [(58, 104), (72, 90), (86, 76), (100, 64), (70, 98), (84, 86)]:
        d.ellipse((px - 5, py - 5, px + 5, py + 5), fill=(210, 228, 136, 255))
    # Жёлтый хищный глаз и линия пасти
    d.line([(128, 42), (144, 32)], fill=INK, width=4)
    d.ellipse((110, 38, 128, 56), fill=(246, 214, 88, 255), outline=INK, width=4)
    d.ellipse((116, 44, 122, 50), fill=INK)
    finish(im, "fish_pike", colors=18)


if __name__ == "__main__":
    honey()
    agata_ingredients()
    honey_bun()
    shutil.copyfile(OUT / "icon_item_placeholder.png", OUT / "icon_tincture_liara.png")
    print("  icon_tincture_liara.png (копия флакона)")
    fishing_rod()
    fish_perch()
    fish_crucian()
    fish_pike()
    # подключаем иконки к предметам и проверяем пути в .tres
    items = [
        ("honey", "honey"),
        ("agata_ingredients", "agata_ingredients"),
        ("honey_bun", "honey_bun"),
        ("tincture_liara", "tincture_liara"),
        ("fishing_rod", "fishing_rod"),
        ("fish_perch", "fish_perch"),
        ("fish_crucian", "fish_crucian"),
        ("fish_pike", "fish_pike"),
    ]
    for item, icon in items:
        f = ROOT / "Game" / "CatsSoulDebt" / "data" / "items" / f"{item}.tres"
        if not f.exists():
            print(f"  [skip] {f.name} (не найден)")
            continue
        s = f.read_text(encoding="utf-8")
        expected = f"res://assets/ui/icon_{icon}.png"
        s2 = s.replace("res://assets/ui/icon_item_placeholder.png", expected)
        if s2 != s:
            f.write_text(s2, encoding="utf-8", newline="")
        if expected not in s2:
            print(f"  [warn] {f.name}: не найден путь {expected}")
        else:
            print(f"  [ok] {f.name} -> {expected}")
