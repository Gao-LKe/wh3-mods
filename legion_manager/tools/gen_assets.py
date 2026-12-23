"""生成军团管理美术资源（Pillow）：

- src/ui/skins/default/legion_manager_wheel.png  （64×64 透明底古铜战旗轮盘图标，保留原风格）
- src/ui/skins/default/legion_manager_*.png      （暗金面板/托盘/渐隐线/胶囊/纤细线性金色图标）
- dist/legion_manager.png                        （512×512 中英双语封面图，保留原风格）

用法：
    uv run --no-project --with pillow python tools/gen_assets.py
"""

import math
import os

from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))
SKIN_DIR = os.path.join(ROOT, "src", "ui", "skins", "default")

# 原古铜风格（仅用于轮盘入口、旧 dropdown 兼容与封面图）
GOLD_LIGHT = (242, 201, 138)
GOLD = (181, 120, 58)
GOLD_DARK = (104, 59, 23)
BROWN_OUTLINE = (38, 18, 6)
BANNER_DARK = (46, 24, 10)
BG_TOP = (23, 24, 19)
BG_BOTTOM = (45, 39, 27)

# 新暗金线性图标与容器色板（与改版设计稿一致）
LINE_GOLD = (209, 184, 136, 255)        # #D1B888 柔和暗金线性主色
LINE_GOLD_BRIGHT = (224, 188, 114, 255) # #E0BC72 亮金点缀
LINE_GOLD_MUTED = (168, 146, 106, 255)  # #A8926A 次要暗金
LINE_SHADOW = (0, 0, 0, 85)

FONT_CN_BOLD = r"C:\Windows\Fonts\msyhbd.ttc"
FONT_EN_BOLD = r"C:\Windows\Fonts\segoeuib.ttf"


def lerp(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(len(a)))


def save_skin(img, filename):
    os.makedirs(SKIN_DIR, exist_ok=True)
    out = os.path.join(SKIN_DIR, filename)
    img.save(out, "PNG", optimize=True)
    print("Wrote", out, img.size, os.path.getsize(out), "bytes")


def draw_banner(draw, ox, oy, scale, shadow=True):
    """在 (ox, oy) 处绘制古铜战旗，基准尺寸约 64×64（scale 放大倍数）。"""

    def p(x, y):
        return (ox + x * scale, oy + y * scale)

    def rect(x0, y0, x1, y1, **kw):
        draw.rectangle([p(x0, y0), p(x1, y1)], **kw)

    def poly(points, **kw):
        draw.polygon([p(x, y) for x, y in points], **kw)

    if shadow:
        rect(20.5, 7.5, 24.0, 59.5, fill=(0, 0, 0, 70))
        poly([(22, 10), (57, 9), (51, 23), (57, 35), (22, 36)], fill=(0, 0, 0, 55))

    pole_x0, pole_x1 = 18.5, 22.5
    steps = 24
    for i in range(steps):
        t = i / float(steps - 1)
        y0 = 9.0 + (58.0 - 9.0) * i / steps
        y1 = 9.0 + (58.0 - 9.0) * (i + 1) / steps
        col = lerp(GOLD_LIGHT, GOLD_DARK, t)
        rect(pole_x0, y0, pole_x1, y1 + 0.1, fill=col)
    rect(pole_x0, 9.0, pole_x1, 58.0, outline=BROWN_OUTLINE, width=max(1, int(scale * 0.6)))
    draw.ellipse([p(17.0, 56.0), p(24.0, 61.0)], fill=GOLD, outline=BROWN_OUTLINE,
                 width=max(1, int(scale * 0.6)))
    poly([(20.5, 2.0), (24.0, 7.0), (20.5, 12.0), (17.0, 7.0)], fill=GOLD_LIGHT,
         outline=BROWN_OUTLINE)
    draw.ellipse([p(19.3, 6.0), p(21.7, 8.4)], fill=BROWN_OUTLINE)

    cloth = [
        (22.5, 12.0), (33.0, 10.2), (44.5, 12.8), (56.5, 10.6),
        (50.5, 23.0), (56.5, 35.2), (44.5, 33.4), (33.0, 36.0), (22.5, 34.0),
    ]
    poly(cloth, fill=GOLD, outline=BROWN_OUTLINE)
    poly([(23.5, 13.2), (33.0, 11.6), (44.5, 14.0), (53.4, 12.4),
          (51.5, 17.0), (44.5, 18.2), (33.0, 16.0), (23.5, 17.4)], fill=GOLD_LIGHT)
    poly([(23.5, 28.8), (33.0, 31.0), (44.5, 29.4), (51.8, 31.0), (52.6, 33.2),
          (44.5, 32.0), (33.0, 34.4), (23.5, 32.8)], fill=GOLD_DARK)
    draw.line([p(x, y) for x, y in cloth + [cloth[0]]], fill=BROWN_OUTLINE, joint="curve",
              width=max(1, int(scale * 0.8)))

    cx, cy = 36.5, 23.4
    d = 4.6
    poly([(cx, cy - d), (cx + d, cy), (cx, cy + d), (cx - d, cy)], fill=BANNER_DARK)
    d2 = 2.1
    poly([(cx, cy - d2), (cx + d2, cy), (cx, cy + d2), (cx - d2, cy)], fill=GOLD_LIGHT)
    for dx in (-9.5, 9.5):
        poly([(cx + dx, cy - 1.5), (cx + dx + 1.5, cy), (cx + dx, cy + 1.5),
              (cx + dx - 1.5, cy)], fill=BANNER_DARK)


def gen_wheel_icon():
    scale = 4
    size = 64
    canvas = Image.new("RGBA", (size * scale, size * scale), (0, 0, 0, 0))
    draw = ImageDraw.Draw(canvas)
    draw_banner(draw, 0, 0, scale, shadow=True)
    save_skin(canvas.resize((size, size), Image.LANCZOS), "legion_manager_wheel.png")


def gen_dropdown_icon():
    """64×64 透明底金色上折角（保留兼容旧引用）。"""
    scale = 4
    S = 64 * scale
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    pts = [(15.5 * scale, 41.0 * scale), (32.0 * scale, 24.0 * scale), (48.5 * scale, 41.0 * scale)]

    def stroke(points, width, colour):
        draw.line(points, fill=colour, width=int(width * scale), joint="curve")
        r = width * scale / 2.0
        for (x, y) in (points[0], points[-1], points[len(points) // 2]):
            draw.ellipse([x - r, y - r, x + r, y + r], fill=colour)

    stroke([(x, y + 1.4 * scale) for x, y in pts], 13.0, (0, 0, 0, 110))
    stroke(pts, 12.5, BROWN_OUTLINE)
    stroke(pts, 9.5, GOLD_DARK)
    stroke(pts, 7.2, GOLD)
    stroke([(x, y - 1.2 * scale) for x, y in pts], 2.4, GOLD_LIGHT)
    save_skin(img.resize((64, 64), Image.LANCZOS), "legion_manager_dropdown.png")


# ---------------- 纤细暗金线性图标工具（64×64，4x 超采样） ----------------

def _new_icon_canvas():
    scale = 4
    img = Image.new("RGBA", (64 * scale, 64 * scale), (0, 0, 0, 0))
    return img, ImageDraw.Draw(img), scale


def _stroke_polyline(draw, pts, width, colour, scale, closed=False, cap=True):
    spts = [(x * scale, y * scale) for (x, y) in pts]
    if closed:
        spts = spts + [spts[0]]
    w = max(1, int(round(width * scale)))
    draw.line(spts, fill=colour, width=w, joint="curve")
    if cap:
        r = width * scale * 0.5
        for (x, y) in spts:
            draw.ellipse([x - r, y - r, x + r, y + r], fill=colour)


def _with_shadow(draw, fn, scale, dy=1.4):
    fn(LINE_SHADOW, dy)
    fn(LINE_GOLD, 0.0)


def gen_new_legion_icon():
    """纤细暗金加号「+」（顶栏新建军团）。"""
    img, draw, s = _new_icon_canvas()

    def draw_it(col, dy):
        _stroke_polyline(draw, [(32, 14 + dy), (32, 50 + dy)], 4.8, col, s)
        _stroke_polyline(draw, [(14, 32 + dy), (50, 32 + dy)], 4.8, col, s)

    _with_shadow(draw, draw_it, s)
    save_skin(img.resize((64, 64), Image.LANCZOS), "legion_manager_new_legion.png")


def gen_close_icon():
    """纤细暗金叉号「×」（顶栏关闭）。"""
    img, draw, s = _new_icon_canvas()

    def draw_it(col, dy):
        _stroke_polyline(draw, [(17, 17 + dy), (47, 47 + dy)], 4.8, col, s)
        _stroke_polyline(draw, [(47, 17 + dy), (17, 47 + dy)], 4.8, col, s)

    _with_shadow(draw, draw_it, s)
    save_skin(img.resize((64, 64), Image.LANCZOS), "legion_manager_close.png")


def gen_refresh_icon():
    """纤细顺时针环形刷新箭头。"""
    img, draw, s = _new_icon_canvas()
    cx, cy, r = 32.0, 32.0, 17.5

    def draw_it(col, dy):
        pts = []
        # 从右上角缺口顺时针绕约 295 度（PIL 角度 0=3点，顺时针增加）
        for deg in range(15, 315, 5):
            a = math.radians(deg)
            pts.append((cx + math.cos(a) * r, cy + math.sin(a) * r + dy))
        _stroke_polyline(draw, pts, 4.4, col, s)
        # 右上角顺时针箭头（指向 315° 的切线）
        end_a = math.radians(315)
        ex, ey = cx + math.cos(end_a) * r, cy + math.sin(end_a) * r + dy
        _stroke_polyline(draw, [(ex - 11.5, ey + 1.5), (ex + 2.0, ey + 1.0), (ex + 1.5, ey - 12.0)], 4.4, col, s)

    _with_shadow(draw, draw_it, s)
    save_skin(img.resize((64, 64), Image.LANCZOS), "legion_manager_refresh.png")


def gen_sort_icon():
    """纤细暗金双向排序箭头「⇅」（顶栏排序按钮）。"""
    img, draw, s = _new_icon_canvas()

    def draw_it(col, dy):
        # 左侧向上箭头
        _stroke_polyline(draw, [(22, 48 + dy), (22, 16 + dy)], 4.4, col, s)
        _stroke_polyline(draw, [(13, 25 + dy), (22, 16 + dy), (31, 25 + dy)], 4.4, col, s)
        # 右侧向下箭头
        _stroke_polyline(draw, [(42, 16 + dy), (42, 48 + dy)], 4.4, col, s)
        _stroke_polyline(draw, [(33, 39 + dy), (42, 48 + dy), (51, 39 + dy)], 4.4, col, s)

    _with_shadow(draw, draw_it, s)
    save_skin(img.resize((64, 64), Image.LANCZOS), "legion_manager_sort.png")


def gen_debug_icons():
    """纤细线性经典甲虫（Bug）图标（顶栏调试开关：关闭暗金 / 开启亮绿）。"""
    def make_bug(filename, colour):
        img, draw, s = _new_icon_canvas()

        def draw_it(col, dy):
            w = max(1, int(round(4.0 * s)))
            # 虫体椭圆翅鞘
            draw.ellipse([19.5 * s, (23.0 + dy) * s, 44.5 * s, (53.0 + dy) * s], outline=col, width=w)
            # 头部半圆/小椭圆
            draw.ellipse([24.5 * s, (14.0 + dy) * s, 39.5 * s, (27.0 + dy) * s], outline=col, width=w)
            # 背部中缝与前胸横线
            _stroke_polyline(draw, [(32, 24.5 + dy), (32, 52 + dy)], 3.4, col, s)
            _stroke_polyline(draw, [(20.5, 25 + dy), (43.5, 25 + dy)], 3.4, col, s)
            # 两根触角
            _stroke_polyline(draw, [(27.5, 15.5 + dy), (21, 9 + dy)], 3.6, col, s)
            _stroke_polyline(draw, [(36.5, 15.5 + dy), (43, 9 + dy)], 3.6, col, s)
            # 左右各 3 条对称虫足
            _stroke_polyline(draw, [(20.5, 30 + dy), (11, 26 + dy)], 3.6, col, s)
            _stroke_polyline(draw, [(43.5, 30 + dy), (53, 26 + dy)], 3.6, col, s)
            _stroke_polyline(draw, [(19.5, 38 + dy), (10, 38 + dy)], 3.6, col, s)
            _stroke_polyline(draw, [(44.5, 38 + dy), (54, 38 + dy)], 3.6, col, s)
            _stroke_polyline(draw, [(21.5, 46 + dy), (12, 51 + dy)], 3.6, col, s)
            _stroke_polyline(draw, [(42.5, 46 + dy), (52, 51 + dy)], 3.6, col, s)

        draw_it(LINE_SHADOW, 1.4)
        draw_it(colour, 0.0)
        save_skin(img.resize((64, 64), Image.LANCZOS), filename)

    make_bug("legion_manager_debug.png", LINE_GOLD)
    make_bug("legion_manager_debug_on.png", (146, 206, 118, 255))


def gen_command_icon():
    """纤细线性燕尾令旗（军团行指令按钮）。"""
    img, draw, s = _new_icon_canvas()

    def draw_it(col, dy):
        _stroke_polyline(draw, [(16, 10 + dy), (16, 54 + dy)], 4.4, col, s)
        _stroke_polyline(draw, [
            (16, 13 + dy), (49, 13 + dy), (41, 24.5 + dy), (49, 36 + dy), (16, 36 + dy)
        ], 4.4, col, s)

    _with_shadow(draw, draw_it, s)
    save_skin(img.resize((64, 64), Image.LANCZOS), "legion_manager_command.png")


def gen_banner_line_icon():
    """亮金纤细战旗（顶栏标题前与军团父条战旗方框内）。"""
    img, draw, s = _new_icon_canvas()

    def draw_it(col, dy):
        _stroke_polyline(draw, [(16, 10 + dy), (16, 54 + dy)], 4.6, col, s)
        _stroke_polyline(draw, [
            (16, 13 + dy), (49, 13 + dy), (41, 24.5 + dy), (49, 36 + dy), (16, 36 + dy)
        ], 4.6, col, s)

    draw_it(LINE_SHADOW, 1.4)
    draw_it(LINE_GOLD_BRIGHT, 0.0)
    save_skin(img.resize((64, 64), Image.LANCZOS), "legion_manager_banner_line.png")


def gen_rename_icon():
    """纤细线性斜铅笔（军团行改名）。"""
    img, draw, s = _new_icon_canvas()

    def draw_it(col, dy):
        pts = [
            (14, 50 + dy), (17, 37 + dy), (41, 13 + dy),
            (51, 23 + dy), (27, 47 + dy), (14, 50 + dy),
        ]
        _stroke_polyline(draw, pts, 4.2, col, s)
        _stroke_polyline(draw, [(35, 19 + dy), (45, 29 + dy)], 3.8, col, s)

    _with_shadow(draw, draw_it, s)
    save_skin(img.resize((64, 64), Image.LANCZOS), "legion_manager_rename.png")


def gen_delete_icon():
    """纤细线性垃圾桶（军团行删除）。"""
    img, draw, s = _new_icon_canvas()

    def draw_it(col, dy):
        _stroke_polyline(draw, [(13, 18 + dy), (51, 18 + dy)], 4.2, col, s)
        _stroke_polyline(draw, [(24, 18 + dy), (24, 12 + dy), (40, 12 + dy), (40, 18 + dy)], 4.0, col, s)
        _stroke_polyline(draw, [(18, 18 + dy), (21, 52 + dy), (43, 52 + dy), (46, 18 + dy)], 4.2, col, s)
        _stroke_polyline(draw, [(28, 27 + dy), (28, 44 + dy)], 3.4, col, s)
        _stroke_polyline(draw, [(36, 27 + dy), (36, 44 + dy)], 3.4, col, s)

    _with_shadow(draw, draw_it, s)
    save_skin(img.resize((64, 64), Image.LANCZOS), "legion_manager_delete.png")


def gen_locate_icon():
    """纤细准星十字定位图标（卡片右侧操作列顶部）。"""
    img, draw, s = _new_icon_canvas()
    cx, cy, r = 32.0, 32.0, 13.5

    def draw_it(col, dy):
        w = max(1, int(round(4.4 * s)))
        draw.ellipse([(cx - r) * s, (cy - r + dy) * s, (cx + r) * s, (cy + r + dy) * s],
                     outline=col, width=w)
        _stroke_polyline(draw, [(32, 9 + dy), (32, 18 + dy)], 4.4, col, s)
        _stroke_polyline(draw, [(32, 46 + dy), (32, 55 + dy)], 4.4, col, s)
        _stroke_polyline(draw, [(9, 32 + dy), (18, 32 + dy)], 4.4, col, s)
        _stroke_polyline(draw, [(46, 32 + dy), (55, 32 + dy)], 4.4, col, s)
        cr = 3.2 * s
        draw.ellipse([cx * s - cr, (cy + dy) * s - cr, cx * s + cr, (cy + dy) * s + cr], fill=col)

    _with_shadow(draw, draw_it, s)
    save_skin(img.resize((64, 64), Image.LANCZOS), "legion_manager_locate.png")


def gen_force_ops_icon():
    """纤细线性齿轮（卡片右侧军队管理）。"""
    img, draw, s = _new_icon_canvas()
    cx, cy = 32.0, 32.0

    def draw_it(col, dy):
        w = max(1, int(round(4.4 * s)))
        r_mid = 15.5
        r_in = 7.5
        draw.ellipse([(cx - r_mid) * s, (cy - r_mid + dy) * s, (cx + r_mid) * s, (cy + r_mid + dy) * s],
                     outline=col, width=w)
        draw.ellipse([(cx - r_in) * s, (cy - r_in + dy) * s, (cx + r_in) * s, (cy + r_in + dy) * s],
                     outline=col, width=max(1, int(round(3.6 * s))))
        for k in range(8):
            a = k * math.pi / 4.0
            x0, y0 = cx + math.cos(a) * 16.5, cy + math.sin(a) * 16.5 + dy
            x1, y1 = cx + math.cos(a) * 23.0, cy + math.sin(a) * 23.0 + dy
            _stroke_polyline(draw, [(x0, y0), (x1, y1)], 5.6, col, s)

    _with_shadow(draw, draw_it, s)
    save_skin(img.resize((64, 64), Image.LANCZOS), "legion_manager_force_ops.png")


def gen_more_icon():
    """精致横向三圆点「···」（卡片右侧更多操作）。"""
    img, draw, s = _new_icon_canvas()

    def draw_it(col, dy):
        r = 4.6 * s
        for cx in (15.0, 32.0, 49.0):
            draw.ellipse([cx * s - r, (32.0 + dy) * s - r, cx * s + r, (32.0 + dy) * s + r], fill=col)

    _with_shadow(draw, draw_it, s)
    save_skin(img.resize((64, 64), Image.LANCZOS), "legion_manager_more.png")


def gen_pin_icon():
    """纤细水滴定位针（身份列地区名前）。"""
    img, draw, s = _new_icon_canvas()
    cx, cy = 32.0, 24.0

    def draw_it(col, dy):
        pts = []
        # 上半圆 + 底部尖点
        for deg in range(200, 345, 8):
            a = math.radians(deg)
            pts.append((cx + math.cos(a) * 15.0, cy + math.sin(a) * 15.0 + dy))
        pts.extend([(46.5, 29 + dy), (32.0, 53.0 + dy), (17.5, 29 + dy)])
        for deg in range(160, 205, 8):
            a = math.radians(deg)
            pts.append((cx + math.cos(a) * 15.0, cy + math.sin(a) * 15.0 + dy))
        _stroke_polyline(draw, pts, 4.4, col, s, closed=True)
        ir = 4.8 * s
        draw.ellipse([cx * s - ir, (cy + dy) * s - ir, cx * s + ir, (cy + dy) * s + ir], fill=col)

    draw_it(LINE_SHADOW, 1.4)
    draw_it(LINE_GOLD_MUTED, 0.0)
    save_skin(img.resize((64, 64), Image.LANCZOS), "legion_manager_pin.png")


def gen_hp_icon():
    """淡绿心形图标 #72A45A（HP 进度条左）。"""
    img, draw, s = _new_icon_canvas()
    col = (114, 164, 90, 255)
    pts = []
    for i in range(64):
        t = 2.0 * math.pi * i / 64.0
        x = 16.0 * (math.sin(t) ** 3)
        y = -(13.0 * math.cos(t) - 5.0 * math.cos(2 * t) - 2.0 * math.cos(3 * t) - math.cos(4 * t))
        pts.append((32.0 + x * 1.42, 30.5 + y * 1.42))
    draw.polygon([(x * s, (y + 1.5) * s) for x, y in pts], fill=(0, 0, 0, 80))
    draw.polygon([(x * s, y * s) for x, y in pts], fill=col)
    save_skin(img.resize((64, 64), Image.LANCZOS), "legion_manager_hp.png")


def gen_ap_icon():
    """青蓝闪电图标 #6FA6BF（行动力进度条左）。"""
    img, draw, s = _new_icon_canvas()
    col = (111, 166, 191, 255)
    pts = [(36, 7), (14, 36), (30, 36), (27, 57), (50, 27), (34, 27)]
    draw.polygon([(x * s, (y + 1.5) * s) for x, y in pts], fill=(0, 0, 0, 80))
    draw.polygon([(x * s, y * s) for x, y in pts], fill=col)
    save_skin(img.resize((64, 64), Image.LANCZOS), "legion_manager_ap.png")


def gen_shield_icon():
    """纤细盾牌轮廓图标 #B89D6C（军团汇总兵队数前）。"""
    img, draw, s = _new_icon_canvas()
    pts = [(32, 9), (51, 18), (51, 31), (45, 45), (32, 55), (19, 45), (13, 31), (13, 18)]
    _stroke_polyline(draw, [(x, y + 1.4) for x, y in pts], 4.4, LINE_SHADOW, s, closed=True)
    _stroke_polyline(draw, pts, 4.4, (184, 157, 108, 255), s, closed=True)
    save_skin(img.resize((64, 64), Image.LANCZOS), "legion_manager_shield.png")


def gen_coin_icon():
    """青绿描边金币徽（维护费前，#2E6E52 底 + #69B58E 环 + 中心亮符）。"""
    img, draw, s = _new_icon_canvas()
    cx, cy = 32.0, 32.0
    r = 22.0
    draw.ellipse([(cx - r) * s, (cy - r + 1.5) * s, (cx + r) * s, (cy + r + 1.5) * s], fill=(0, 0, 0, 90))
    draw.ellipse([(cx - r) * s, (cy - r) * s, (cx + r) * s, (cy + r) * s],
                 fill=(46, 110, 82, 255), outline=(105, 181, 142, 255), width=int(4.0 * s))
    ir = 9.0
    draw.ellipse([(cx - ir) * s, (cy - ir) * s, (cx + ir) * s, (cy + ir) * s],
                 outline=(216, 245, 229, 255), width=int(3.2 * s))
    for ang in (45, 135, 225, 315):
        a = math.radians(ang)
        _stroke_polyline(draw, [
            (cx + math.cos(a) * 8.5, cy + math.sin(a) * 8.5),
            (cx + math.cos(a) * 14.0, cy + math.sin(a) * 14.0),
        ], 3.0, (216, 245, 229, 255), s)
    save_skin(img.resize((64, 64), Image.LANCZOS), "legion_manager_coin.png")


def gen_diamond_icon():
    """金色 45° 小菱形 #C89F52（分组标题前）。"""
    img, draw, s = _new_icon_canvas()
    pts = [(32, 12), (52, 32), (32, 52), (12, 32)]
    draw.polygon([(x * s, y * s) for x, y in pts], fill=(200, 159, 82, 255))
    save_skin(img.resize((64, 64), Image.LANCZOS), "legion_manager_diamond.png")


def gen_dot_icon(filename, colour):
    img, draw, s = _new_icon_canvas()
    r = 18.0 * s
    c = 32.0 * s
    draw.ellipse([c - r, c - r, c + r, c + r], fill=colour)
    save_skin(img.resize((64, 64), Image.LANCZOS), filename)


def gen_leader_star_icon():
    """主帅头像左上角暗圆金环星徽。"""
    img, draw, s = _new_icon_canvas()
    cx, cy = 32.0, 32.0
    r = 26.0
    draw.ellipse([(cx - r) * s, (cy - r) * s, (cx + r) * s, (cy + r) * s],
                 fill=(28, 22, 14, 235), outline=(229, 188, 100, 255), width=int(3.6 * s))
    pts = []
    for k in range(10):
        ang = math.radians(-90 + k * 36)
        rad = 15.5 if k % 2 == 0 else 6.6
        pts.append(((cx + math.cos(ang) * rad) * s, (cy + math.sin(ang) * rad) * s))
    draw.polygon(pts, fill=(242, 203, 107, 255))
    save_skin(img.resize((64, 64), Image.LANCZOS), "legion_manager_leader_star.png")


def gen_chevron_icons():
    """纤细折叠折角箭头（向下 & 向右）。"""
    img, draw, s = _new_icon_canvas()
    pts_d = [(16, 24), (32, 41), (48, 24)]
    _stroke_polyline(draw, pts_d, 5.2, (200, 159, 82, 255), s)
    save_skin(img.resize((64, 64), Image.LANCZOS), "legion_manager_chevron_down.png")

    img2, draw2, s2 = _new_icon_canvas()
    pts_r = [(24, 16), (41, 32), (24, 48)]
    _stroke_polyline(draw2, pts_r, 5.2, (200, 159, 82, 255), s2)
    save_skin(img2.resize((64, 64), Image.LANCZOS), "legion_manager_chevron_right.png")


# ---------------- 暗金容器 / 托盘 / 渐隐线 / 进度条 / 胶囊贴图 ----------------

def gen_panel_bg():
    """128×128 9-slice 主面板底图（margin=18）：#13100C + #4A3D28 1px 框 + 四角 14×14 青铜角标。"""
    w, h = 128, 128
    img = Image.new("RGBA", (w, h), (19, 16, 12, 252))
    draw = ImageDraw.Draw(img)
    # 1px 外框
    draw.rectangle([0, 0, w - 1, h - 1], outline=(74, 61, 40, 255), width=1)
    # 顶部内侧 1px 淡金高光
    draw.line([(1, 1), (w - 2, 1)], fill=(224, 186, 114, 52), width=1)
    # 四角 14×14 青铜 2px L 形角标 #B59150
    c = (181, 145, 80, 255)
    L = 14
    # 左上
    draw.rectangle([0, 0, L - 1, 1], fill=c)
    draw.rectangle([0, 0, 1, L - 1], fill=c)
    # 右上
    draw.rectangle([w - L, 0, w - 1, 1], fill=c)
    draw.rectangle([w - 2, 0, w - 1, L - 1], fill=c)
    # 左下
    draw.rectangle([0, h - 2, L - 1, h - 1], fill=c)
    draw.rectangle([0, h - L, 1, h - 1], fill=c)
    # 右下
    draw.rectangle([w - L, h - 2, w - 1, h - 1], fill=c)
    draw.rectangle([w - 2, h - L, w - 1, h - 1], fill=c)
    save_skin(img, "legion_manager_panel_bg.png")


def gen_header_bg():
    """256×50 通栏顶栏半透明暗金底 + 底部渐隐金线（透出后方原版流动烟雾动画）。"""
    w, h = 256, 50
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    top, bot = (28, 23, 17, 140), (19, 16, 12, 185)
    for y in range(h - 1):
        t = y / float(max(1, h - 2))
        draw.line([(0, y), (w - 1, y)], fill=lerp(top, bot, t))
    # 底部 1px 渐隐金线
    for x in range(w):
        u = x / float(w - 1)
        if u < 0.2:
            a = int(round(30 + (142 - 30) * (u / 0.2)))
        elif u > 0.8:
            a = int(round(30 + (142 - 30) * ((1.0 - u) / 0.2)))
        else:
            a = 142
        img.putpixel((x, h - 1), (208, 170, 98, a))
    save_skin(img, "legion_manager_header_bg.png")


def gen_footer_bg():
    """256×42 底部栏半透明暗金底 + 顶部渐隐金线（透出后方原版底部流动烟雾动画）。"""
    w, h = 256, 42
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    top, bot = (19, 16, 12, 185), (28, 23, 17, 140)
    for y in range(1, h):
        t = (y - 1) / float(max(1, h - 2))
        draw.line([(0, y), (w - 1, y)], fill=lerp(top, bot, t))
    # 顶部 1px 渐隐金线
    for x in range(w):
        u = x / float(w - 1)
        if u < 0.2:
            a = int(round(24 + (96 - 24) * (u / 0.2)))
        elif u > 0.8:
            a = int(round(24 + (96 - 24) * ((1.0 - u) / 0.2)))
        else:
            a = 96
        img.putpixel((x, 0), (196, 158, 86, a))
    save_skin(img, "legion_manager_footer_bg.png")


def gen_legion_bars():
    """256×48 军团折叠父条（普通态 & 悬停态）：暖棕横渐变 + 左侧 3px 金锚条。"""
    specs = [
        ("legion_manager_legion_bar.png",
         (40, 33, 23, 255), (30, 25, 18, 255),
         (196, 158, 86, 68), (200, 159, 82, 255)),
        ("legion_manager_legion_bar_hover.png",
         (48, 39, 27, 255), (36, 30, 21, 255),
         (216, 178, 104, 128), (226, 186, 104, 255)),
    ]
    w, h = 256, 48
    for fname, left_c, right_c, border_c, anchor_c in specs:
        img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        draw = ImageDraw.Draw(img)
        for x in range(w):
            t = x / float(w - 1)
            draw.line([(x, 0), (x, h - 1)], fill=lerp(left_c, right_c, t))
        draw.rectangle([0, 0, w - 1, h - 1], outline=border_c, width=1)
        draw.line([(3, 1), (w - 2, 1)], fill=(232, 198, 130, 24), width=1)
        draw.rectangle([0, 0, 2, h - 1], fill=anchor_c)
        save_skin(img, fname)


def gen_subrow_cards():
    """128×128 军队/散列卡片 9-slice 底图（普通态无晕染 / 悬停态四边血红内晕染）。"""
    w, h = 128, 128
    base = (27, 23, 18)

    # 普通态：暖黑底 #1B1712 + 2px 暗红外框 #580D0B
    norm = Image.new("RGBA", (w, h), base + (255,))
    draw_n = ImageDraw.Draw(norm)
    draw_n.rectangle([0, 0, w - 1, h - 1], outline=(88, 13, 11, 255), width=2)
    save_skin(norm, "legion_manager_subrow.png")

    # 悬停态：暗黑底 + 紧贴四条红边内侧的鲜明血红内晕染（带细腻暗红云雾肌理）
    hov = Image.new("RGBA", (w, h), base + (255,))
    px = hov.load()
    glow_w = 32.0
    border_c = (200, 43, 36)
    glow_c = (168, 24, 22)
    for y in range(h):
        for x in range(w):
            # 2px 外框
            if x < 2 or x >= w - 2 or y < 2 or y >= h - 2:
                px[x, y] = border_c + (255,)
                continue
            dx = min(x - 2, w - 3 - x)
            dy = min(y - 2, h - 3 - y)
            tx = max(0.0, 1.0 - dx / glow_w)
            ty = max(0.0, 1.0 - dy / glow_w)
            # 柔和衰减，四角自然叠加更深
            edge = 1.0 - (1.0 - (tx ** 1.35)) * (1.0 - (ty ** 1.35))
            if edge > 0.001:
                tex = 0.88 + 0.12 * math.sin(x * 0.27 + y * 0.19) * math.cos(x * 0.13 - y * 0.31)
                a = min(0.88, edge * 0.85 * tex)
                r = int(round(base[0] * (1.0 - a) + glow_c[0] * a))
                g = int(round(base[1] * (1.0 - a) + glow_c[1] * a))
                b = int(round(base[2] * (1.0 - a) + glow_c[2] * a))
                px[x, y] = (r, g, b, 255)
    save_skin(hov, "legion_manager_subrow_hover.png")


def gen_commander_cards():
    """256×64 主帅卡片透明底暖金微光叠层（不遮挡下层 subrow 悬停红边晕染）。"""
    w, h = 256, 64
    glow = (201, 160, 78)
    for fname, max_alpha in (
        ("legion_manager_card_commander.png", 0.20),
        ("legion_manager_card_commander_hover.png", 0.26),
    ):
        img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        draw = ImageDraw.Draw(img)
        glow_end = int(w * 0.38)
        for x in range(2, glow_end):
            t = 1.0 - ((x - 2) / float(max(1, glow_end - 2)))
            a = int(round(255 * max_alpha * (t ** 1.35)))
            if a > 0:
                draw.line([(x, 2), (x, h - 3)], fill=(glow[0], glow[1], glow[2], a))
        save_skin(img, fname)


def gen_unit_tray():
    """精确 299×119 暗凹兵牌托盘底槽（2×10 个 26×54 空槽，GAP=3，左右 6px、上下 4px，无星星）。"""
    cols, rows = 10, 2
    cw, ch, gap = 26, 54, 3
    pad_x, pad_y = 6, 4
    w = pad_x * 2 + cols * cw + (cols - 1) * gap  # 299
    h = pad_y * 2 + rows * ch + (rows - 1) * gap  # 119
    img = Image.new("RGBA", (w, h), (17, 14, 11, 255))
    draw = ImageDraw.Draw(img)

    # 内凹顶部与左侧微阴影
    draw.line([(1, 1), (w - 2, 1)], fill=(0, 0, 0, 140), width=1)
    draw.line([(1, 2), (w - 2, 2)], fill=(0, 0, 0, 70), width=1)
    draw.line([(1, 1), (1, h - 2)], fill=(0, 0, 0, 90), width=1)
    # 外框 1px 极淡暗金
    draw.rectangle([0, 0, w - 1, h - 1], outline=(196, 158, 86, 36), width=1)

    # 20 个空槽虚线暗框（绝无星星）
    fill_slot = (23, 19, 15, 255)
    dash_col = (196, 158, 86, 42)
    for row in range(rows):
        for col in range(cols):
            x0 = pad_x + col * (cw + gap)
            y0 = pad_y + row * (ch + gap)
            x1 = x0 + cw - 1
            y1 = y0 + ch - 1
            draw.rectangle([x0, y0, x1, y1], fill=fill_slot)
            # 四边细虚线框（每 3px 画 2px）
            for x in range(x0, x1 + 1):
                if (x - x0) % 4 < 2 or x == x0 or x == x1:
                    img.putpixel((x, y0), dash_col)
                    img.putpixel((x, y1), dash_col)
            for y in range(y0, y1 + 1):
                if (y - y0) % 4 < 2 or y == y0 or y == y1:
                    img.putpixel((x0, y), dash_col)
                    img.putpixel((x1, y), dash_col)

    save_skin(img, "legion_manager_unit_tray.png")


def gen_dividers_and_tree():
    """水平渐隐金线、垂直渐隐金线与树形从属金线。"""
    # 水平渐隐金线 256×2
    hw = 256
    himg = Image.new("RGBA", (hw, 2), (0, 0, 0, 0))
    for x in range(hw):
        t = 1.0 - (x / float(hw - 1))
        a = int(round(78 * (t ** 1.15)))
        himg.putpixel((x, 0), (200, 159, 82, a))
    save_skin(himg, "legion_manager_hdivider.png")

    # 垂直渐隐分隔线 2×128
    vh = 128
    vimg = Image.new("RGBA", (2, vh), (0, 0, 0, 0))
    for y in range(vh):
        u = y / float(vh - 1)
        if u < 0.22:
            factor = u / 0.22
        elif u > 0.78:
            factor = (1.0 - u) / 0.22
        else:
            factor = 1.0
        a = int(round(58 * factor))
        vimg.putpixel((0, y), (196, 158, 86, a))
    save_skin(vimg, "legion_manager_vdivider.png")

    # 树形从属线 2×128
    timg = Image.new("RGBA", (2, vh), (0, 0, 0, 0))
    for y in range(vh):
        u = y / float(vh - 1)
        a = int(round(115 - 65 * u))
        timg.putpixel((0, y), (200, 159, 82, a))
    save_skin(timg, "legion_manager_tree_line.png")


def gen_bar_fills():
    """8px 细进度条横向渐变填充贴图（HP 绿 / HP 中黄绿 / AP 金黄）。"""
    specs = [
        ("legion_manager_bar_hp_fill.png", (75, 120, 66, 255), (116, 166, 91, 255)),
        ("legion_manager_bar_hp_mid.png", (111, 130, 62, 255), (155, 179, 82, 255)),
        ("legion_manager_bar_ap_fill.png", (178, 148, 0, 255), (212, 177, 0, 255)),
    ]
    w, h = 128, 8
    for fname, left_c, right_c in specs:
        img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        draw = ImageDraw.Draw(img)
        for x in range(w):
            t = x / float(w - 1)
            c = lerp(left_c, right_c, t)
            draw.line([(x, 0), (x, h - 1)], fill=c)
            # 顶部 1px 极淡高光
            hi = (min(255, c[0] + 28), min(255, c[1] + 28), min(255, c[2] + 28), 255)
            img.putpixel((x, 0), hi)
        save_skin(img, fname)


def gen_pills_and_boxes():
    """胶囊与小标签底图（姿态、指令、主帅徽章、军团战旗方框）。"""
    def make_rrect(fname, w, h, radius, fill, outline):
        img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        draw = ImageDraw.Draw(img)
        draw.rounded_rectangle([0, 0, w - 1, h - 1], radius=radius, fill=fill, outline=outline, width=1)
        save_skin(img, fname)

    make_rrect("legion_manager_pill_cmd.png", 96, 22, 10, (46, 56, 40, 220), (110, 148, 86, 118))
    make_rrect("legion_manager_pill_stance.png", 64, 20, 2, (46, 38, 25, 220), (200, 159, 82, 76))
    make_rrect("legion_manager_pill_leader.png", 64, 20, 2, (58, 46, 26, 235), (216, 174, 91, 150))
    make_rrect("legion_manager_banner_box.png", 32, 32, 3, (22, 18, 13, 255), (200, 159, 82, 92))
    # 主帅亮金头像边框覆盖层（透明中心，仅 2px 亮金框）
    pb = Image.new("RGBA", (54, 62), (0, 0, 0, 0))
    pbd = ImageDraw.Draw(pb)
    pbd.rectangle([0, 0, 53, 61], outline=(216, 174, 91, 255), width=1)
    pbd.rectangle([1, 1, 52, 60], outline=(216, 174, 91, 90), width=1)
    save_skin(pb, "legion_manager_portrait_gold_border.png")

    # 纤细暗金垂直滚动条轨道与滑块（10px 轨道 / 8px 圆角滑块）
    tr = Image.new("RGBA", (10, 32), (0, 0, 0, 0))
    trd = ImageDraw.Draw(tr)
    trd.rounded_rectangle([2, 0, 7, 31], radius=3, fill=(14, 11, 8, 210), outline=(196, 158, 86, 42), width=1)
    save_skin(tr, "legion_manager_scroll_track.png")

    th = Image.new("RGBA", (8, 44), (0, 0, 0, 0))
    thd = ImageDraw.Draw(th)
    thd.rounded_rectangle([1, 0, 6, 43], radius=3, fill=(140, 114, 69, 235), outline=(200, 159, 82, 180), width=1)
    save_skin(th, "legion_manager_scroll_thumb.png")

    thh = Image.new("RGBA", (8, 44), (0, 0, 0, 0))
    thhd = ImageDraw.Draw(thh)
    thhd.rounded_rectangle([1, 0, 6, 43], radius=3, fill=(207, 167, 92, 250), outline=(242, 211, 136, 220), width=1)
    save_skin(thh, "legion_manager_scroll_thumb_hover.png")


# ---------------- 封面图（保留原样） ----------------

def vertical_gradient(w, h, top, bottom):
    img = Image.new("RGB", (w, h))
    draw = ImageDraw.Draw(img)
    for y in range(h):
        t = y / float(max(1, h - 1))
        draw.line([(0, y), (w, y)], fill=lerp(top, bottom, t))
    return img


def gen_cover():
    scale = 4
    size = 512
    S = size * scale
    base = vertical_gradient(S, S, BG_TOP, BG_BOTTOM).convert("RGBA")

    glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([S * 0.18, S * 0.08, S * 0.82, S * 0.72], fill=(92, 76, 46, 110))
    glow = glow.filter(ImageFilter.GaussianBlur(radius=70 * scale))
    base = Image.alpha_composite(base, glow)

    draw = ImageDraw.Draw(base)

    def box(inset, width, color):
        draw.rounded_rectangle(
            [inset * scale, inset * scale, S - inset * scale, S - inset * scale],
            radius=10 * scale, outline=color, width=max(1, int(width * scale)),
        )

    box(18, 3, GOLD_DARK)
    box(27, 1.2, GOLD)
    box(32, 0.8, (126, 98, 51))
    for cx, cy in ((27, 27), (485, 27), (27, 485), (485, 485)):
        d = 5.5
        draw.polygon(
            [(cx * scale, (cy - d) * scale), ((cx + d) * scale, cy * scale),
             (cx * scale, (cy + d) * scale), ((cx - d) * scale, cy * scale)],
            fill=GOLD,
        )

    banner_scale = 4.4 * scale
    bx = (256 - 32 * 4.4) * scale
    by = 78 * scale
    draw_banner(draw, bx, by, banner_scale, shadow=True)

    f_cn = ImageFont.truetype(FONT_CN_BOLD, 84 * scale)
    title = "军团管理"
    tw = draw.textlength(title, font=f_cn)
    tx = (S - tw) / 2
    ty = 300 * scale
    draw.text((tx + 2 * scale, ty + 3 * scale), title, font=f_cn, fill=(0, 0, 0, 150))
    draw.text((tx, ty), title, font=f_cn, fill=GOLD_LIGHT)

    ly = 408 * scale
    draw.line([(120 * scale, ly), (246 * scale, ly)], fill=GOLD_DARK, width=2 * scale)
    draw.line([(266 * scale, ly), (392 * scale, ly)], fill=GOLD_DARK, width=2 * scale)
    d = 4.2 * scale
    draw.polygon([(256 * scale, ly - d), (256 * scale + d, ly),
                  (256 * scale, ly + d), (256 * scale - d, ly)], fill=GOLD)

    f_en = ImageFont.truetype(FONT_EN_BOLD, 34 * scale)
    sub = "Legion Manager"
    sw = draw.textlength(sub, font=f_en)
    sx = (S - sw) / 2
    sy = 424 * scale
    draw.text((sx + 1 * scale, sy + 2 * scale), sub, font=f_en, fill=(0, 0, 0, 140))
    draw.text((sx, sy), sub, font=f_en, fill=(232, 218, 191, 255))

    cover = base.resize((size, size), Image.LANCZOS).convert("RGB")
    out = os.path.join(ROOT, "dist", "legion_manager.png")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    cover.save(out, "PNG", optimize=True)
    print("Wrote", out, os.path.getsize(out), "bytes")


if __name__ == "__main__":
    # 保留原风格
    gen_wheel_icon()
    gen_dropdown_icon()
    # 纤细暗金线性图标
    gen_new_legion_icon()
    gen_close_icon()
    gen_refresh_icon()
    gen_debug_icons()
    gen_sort_icon()
    gen_command_icon()
    gen_banner_line_icon()
    gen_rename_icon()
    gen_delete_icon()
    gen_locate_icon()
    gen_force_ops_icon()
    gen_more_icon()
    gen_pin_icon()
    gen_hp_icon()
    gen_ap_icon()
    gen_shield_icon()
    gen_coin_icon()
    gen_diamond_icon()
    gen_dot_icon("legion_manager_dot_red.png", (181, 84, 71, 255))
    gen_dot_icon("legion_manager_dot_green.png", (111, 163, 90, 255))
    gen_leader_star_icon()
    gen_chevron_icons()
    # 容器 / 托盘 / 渐隐线 / 进度条 / 胶囊
    gen_panel_bg()
    gen_header_bg()
    gen_footer_bg()
    gen_legion_bars()
    gen_subrow_cards()
    gen_commander_cards()
    gen_unit_tray()
    gen_dividers_and_tree()
    gen_bar_fills()
    gen_pills_and_boxes()
    # 封面图
    gen_cover()
