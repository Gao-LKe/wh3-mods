"""生成军团管理美术资源（Pillow）：

- src/ui/skins/default/legion_manager_wheel.png  （64×64 透明底金色军团战旗轮盘图标）
- dist/!legion_manager.png                       （512×512 中英双语封面图）

用法：
    uv run --no-project --with pillow python tools/gen_assets.py
"""

import math
import os

from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))

GOLD_LIGHT = (242, 201, 138)
GOLD = (181, 120, 58)
GOLD_DARK = (104, 59, 23)
BROWN_OUTLINE = (38, 18, 6)
BANNER_DARK = (46, 24, 10)
BG_TOP = (23, 24, 19)
BG_BOTTOM = (45, 39, 27)

FONT_CN_BOLD = r"C:\Windows\Fonts\msyhbd.ttc"
FONT_EN_BOLD = r"C:\Windows\Fonts\segoeuib.ttf"


def lerp(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))


def draw_banner(draw, ox, oy, scale, shadow=True):
    """在 (ox, oy) 处绘制战旗，基准尺寸约 64×64（scale 放大倍数）。"""

    def p(x, y):
        return (ox + x * scale, oy + y * scale)

    def rect(x0, y0, x1, y1, **kw):
        draw.rectangle([p(x0, y0), p(x1, y1)], **kw)

    def poly(points, **kw):
        draw.polygon([p(x, y) for x, y in points], **kw)

    # 旗杆阴影
    if shadow:
        rect(20.5, 7.5, 24.0, 59.5, fill=(0, 0, 0, 70))
        poly([(22, 10), (57, 9), (51, 23), (57, 35), (22, 36)], fill=(0, 0, 0, 55))

    # 旗杆（竖向金色渐变）
    pole_x0, pole_x1 = 18.5, 22.5
    steps = 24
    for i in range(steps):
        t = i / float(steps - 1)
        y0 = 9.0 + (58.0 - 9.0) * i / steps
        y1 = 9.0 + (58.0 - 9.0) * (i + 1) / steps
        col = lerp(GOLD_LIGHT, GOLD_DARK, t)
        rect(pole_x0, y0, pole_x1, y1 + 0.1, fill=col)
    rect(pole_x0, 9.0, pole_x1, 58.0, outline=BROWN_OUTLINE, width=max(1, int(scale * 0.6)))
    # 杆底配重珠
    draw.ellipse([p(17.0, 56.0), p(24.0, 61.0)], fill=GOLD, outline=BROWN_OUTLINE,
                 width=max(1, int(scale * 0.6)))
    # 杆顶枪尖/菱形饰
    poly([(20.5, 2.0), (24.0, 7.0), (20.5, 12.0), (17.0, 7.0)], fill=GOLD_LIGHT,
         outline=BROWN_OUTLINE)
    draw.ellipse([p(19.3, 6.0), p(21.7, 8.4)], fill=BROWN_OUTLINE)

    # 旗面（燕尾旗，顶部与底部带波浪）
    cloth = [
        (22.5, 12.0), (33.0, 10.2), (44.5, 12.8), (56.5, 10.6),
        (50.5, 23.0), (56.5, 35.2), (44.5, 33.4), (33.0, 36.0), (22.5, 34.0),
    ]
    poly(cloth, fill=GOLD, outline=BROWN_OUTLINE)
    # 高光带与暗部带
    poly([(23.5, 13.2), (33.0, 11.6), (44.5, 14.0), (53.4, 12.4),
          (51.5, 17.0), (44.5, 18.2), (33.0, 16.0), (23.5, 17.4)], fill=GOLD_LIGHT)
    poly([(23.5, 28.8), (33.0, 31.0), (44.5, 29.4), (51.8, 31.0), (52.6, 33.2),
          (44.5, 32.0), (33.0, 34.4), (23.5, 32.8)], fill=GOLD_DARK)
    # 旗面轮廓再描一次，保证清晰
    draw.line([p(x, y) for x, y in cloth + [cloth[0]]], fill=BROWN_OUTLINE, joint="curve",
              width=max(1, int(scale * 0.8)))

    # 中央菱形纹章
    cx, cy = 36.5, 23.4
    d = 4.6
    poly([(cx, cy - d), (cx + d, cy), (cx, cy + d), (cx - d, cy)], fill=BANNER_DARK)
    d2 = 2.1
    poly([(cx, cy - d2), (cx + d2, cy), (cx, cy + d2), (cx - d2, cy)], fill=GOLD_LIGHT)
    # 两侧小饰点
    for dx in (-9.5, 9.5):
        poly([(cx + dx, cy - 1.5), (cx + dx + 1.5, cy), (cx + dx, cy + 1.5),
              (cx + dx - 1.5, cy)], fill=BANNER_DARK)


def gen_wheel_icon():
    scale = 4
    size = 64
    canvas = Image.new("RGBA", (size * scale, size * scale), (0, 0, 0, 0))
    draw = ImageDraw.Draw(canvas)
    draw_banner(draw, 0, 0, scale, shadow=True)
    icon = canvas.resize((size, size), Image.LANCZOS)
    out = os.path.join(ROOT, "src", "ui", "skins", "default", "legion_manager_wheel.png")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    icon.save(out, "PNG", optimize=True)
    print("Wrote", out, os.path.getsize(out), "bytes")


def vertical_gradient(w, h, top, bottom):
    img = Image.new("RGB", (w, h))
    draw = ImageDraw.Draw(img)
    for y in range(h):
        t = y / float(max(1, h - 1))
        draw.line([(0, y), (w, y)], fill=lerp(top, bottom, t))
    return img


def gen_dropdown_icon():
    """64×64 透明底金色上折角（原下折角倒置），用于向上展开的更多操作菜单。"""
    scale = 4
    S = 64 * scale
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)

    def pt(x, y):
        return (x * scale, y * scale)

    pts = [pt(15.5, 41.0), pt(32.0, 24.0), pt(48.5, 41.0)]

    def stroke(points, width, colour):
        draw.line(points, fill=colour, width=int(width * scale), joint="curve")
        r = width * scale / 2.0
        for (x, y) in (points[0], points[-1], points[len(points) // 2]):
            draw.ellipse([x - r, y - r, x + r, y + r], fill=colour)

    shadow = [(x, y + 1.4 * scale) for x, y in pts]
    stroke(shadow, 13.0, (0, 0, 0, 110))
    stroke(pts, 12.5, BROWN_OUTLINE)
    stroke(pts, 9.5, GOLD_DARK)
    stroke(pts, 7.2, GOLD)
    hi = [(x, y - 1.2 * scale) for x, y in pts]
    stroke(hi, 2.4, GOLD_LIGHT)

    icon = img.resize((64, 64), Image.LANCZOS)
    out = os.path.join(ROOT, "src", "ui", "skins", "default", "legion_manager_dropdown.png")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    icon.save(out, "PNG", optimize=True)
    print("Wrote", out, os.path.getsize(out), "bytes")


def gen_cover():
    scale = 4
    size = 512
    S = size * scale
    base = vertical_gradient(S, S, BG_TOP, BG_BOTTOM).convert("RGBA")

    # 中心柔光
    glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([S * 0.18, S * 0.08, S * 0.82, S * 0.72], fill=(92, 76, 46, 110))
    glow = glow.filter(ImageFilter.GaussianBlur(radius=70 * scale))
    base = Image.alpha_composite(base, glow)

    draw = ImageDraw.Draw(base)

    # 边框：外粗内细 + 四角菱形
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

    # 战旗主徽（放大，居中偏上）
    banner_scale = 4.4 * scale
    bx = (256 - 32 * 4.4) * scale
    by = (78) * scale
    draw_banner(draw, bx, by, banner_scale, shadow=True)

    # 标题中文
    f_cn = ImageFont.truetype(FONT_CN_BOLD, 84 * scale)
    title = "军团管理"
    tw = draw.textlength(title, font=f_cn)
    tx = (S - tw) / 2
    ty = 300 * scale
    draw.text((tx + 2 * scale, ty + 3 * scale), title, font=f_cn, fill=(0, 0, 0, 150))
    draw.text((tx, ty), title, font=f_cn, fill=GOLD_LIGHT)

    # 分隔线 + 菱形
    ly = 408 * scale
    draw.line([(120 * scale, ly), (246 * scale, ly)], fill=GOLD_DARK, width=2 * scale)
    draw.line([(266 * scale, ly), (392 * scale, ly)], fill=GOLD_DARK, width=2 * scale)
    d = 4.2 * scale
    draw.polygon([(256 * scale, ly - d), (256 * scale + d, ly),
                  (256 * scale, ly + d), (256 * scale - d, ly)], fill=GOLD)

    # 英文副标题
    f_en = ImageFont.truetype(FONT_EN_BOLD, 34 * scale)
    sub = "Legion Manager"
    sw = draw.textlength(sub, font=f_en)
    sx = (S - sw) / 2
    sy = 424 * scale
    draw.text((sx + 1 * scale, sy + 2 * scale), sub, font=f_en, fill=(0, 0, 0, 140))
    draw.text((sx, sy), sub, font=f_en, fill=(232, 218, 191, 255))

    cover = base.resize((size, size), Image.LANCZOS).convert("RGB")
    out = os.path.join(ROOT, "dist", "!legion_manager.png")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    cover.save(out, "PNG", optimize=True)
    print("Wrote", out, os.path.getsize(out), "bytes")


if __name__ == "__main__":
    gen_wheel_icon()
    gen_dropdown_icon()
    gen_cover()
