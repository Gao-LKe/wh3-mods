"""生成 Warband Plus 美术资源（Pillow + 读取游戏 ui.pack 的兵种类别图标）：
- src/ui/skins/default/warband_std_btn.png            （64×64 兵牌栏按钮图标：暗金长剑）
- src/ui/skins/default/warband_std_icon_<cls>.png     （63×63 五类兵种暗金图标）
- src/ui/skins/default/warband_std_panel_bg.png       （1500×900 面板底纹）
- src/ui/skins/default/warband_std_tab.png / _sel.png   （72×72 圆形大类按钮）
- src/ui/skins/default/warband_std_line_h.png          （64×2 金色连接线）
- src/ui/skins/default/warband_std_scroll_track/thumb/left/right.png（横向滚动条暗金皮肤）
- src/ui/skins/default/warband_std_arrow.png          （48×16 升级指向暗金箭头）
- src/ui/skins/default/warband_std_lock.png           （36×36 等级不足锁定图标）
- src/ui/skins/default/warband_std_group_on/off.png   （28×28 右上角小组开关图标）
- src/ui/skins/default/warband_std_elite_on/off.png   （28×28 右上角精英开关图标）
- src/ui/skins/default/warband_std_monster_on/off.png （28×28 右上角怪兽开关图标）
- dist/warband_std.png                                （512×512 封面）

用法：
    uv run --no-project --with pillow --with zstandard python tools/gen_assets.py
"""
from __future__ import annotations

import io
import math
import os
import random
import struct
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))
SKIN_DIR = os.path.join(ROOT, "src", "ui", "skins", "default")
DIST = os.path.join(ROOT, "dist")
GAME_DATA = Path(r"S:/SteamLibrary/steamapps/common/Total War WARHAMMER III/data")
FONT_CN = r"C:\Windows\Fonts\msyhbd.ttc"
FONT_EN = r"C:\Windows\Fonts\segoeuib.ttf"

GOLD = (232, 200, 128)
GOLD_DIM = (168, 146, 106)
GOLD_LIGHT = (250, 228, 168)
GOLD_DARK = (112, 78, 36)
OUTLINE = (28, 16, 8)

CLASS_ICON_DDS = {
    "inf": "infantry_sword",
    "mis": "missile_infantry_bow",
    "cav": "cavalry",
    "mcav": "missile_cavalry_bow",
    "art": "artillery_cannon",
    "mon": "dragon",
}


class PackReader:
    """读取 PFH5 包内指定路径的原始字节（支持 Zstd 压缩条目）。"""

    def __init__(self, path: Path):
        self.path = path
        self.entries = {}
        self._fh = None
        self._dctx = None
        with path.open("rb") as f:
            head = f.read(28)
            if head[:4] != b"PFH5":
                raise ValueError("not PFH5: " + str(path))
            flags, _deps, dep_size, file_count, index_size, _ts = struct.unpack_from("<IIIIII", head, 4)
            pos = 28 + (20 if flags & 0x10 else 0)
            f.seek(pos + dep_size)
            buf = f.read(index_size)
            offset = pos + dep_size + index_size
            pp = 0
            has_ts = bool(flags & 0x40)
            for _ in range(file_count):
                size = struct.unpack_from("<I", buf, pp)[0]
                pp += 4
                if has_ts:
                    pp += 4
                compressed = buf[pp] != 0
                pp += 1
                nul = buf.index(b"\x00", pp)
                name = buf[pp:nul].decode("utf-8", "replace")
                pp = nul + 1
                self.entries[name.replace("\\", "/").lower()] = (offset, size, compressed)
                offset += size

    def read(self, name: str) -> bytes:
        key = name.replace("\\", "/").lower()
        offset, size, compressed = self.entries[key]
        if self._fh is None:
            self._fh = self.path.open("rb")
        self._fh.seek(offset)
        raw = self._fh.read(size)
        if not compressed:
            return raw
        if raw[4:8] == b"\x28\xb5\x2f\xfd":
            import zstandard
            if self._dctx is None:
                self._dctx = zstandard.ZstdDecompressor()
            usz = struct.unpack_from("<I", raw, 0)[0]
            return self._dctx.decompress(raw[4:], max_output_size=usz)
        raise ValueError("unsupported compression: " + name)

    def close(self):
        if self._fh is not None:
            self._fh.close()
            self._fh = None


def draw_sword(size, angle=-45):
    """在透明画布上绘制一把倾斜暗金长剑，返回 RGBA 图像。"""
    ss = 4
    S = size * ss
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    cx = cy = S / 2

    def rot(x, y):
        a = math.radians(angle)
        return (cx + x * math.cos(a) - y * math.sin(a),
                cy + x * math.sin(a) + y * math.cos(a))

    def poly(points, fill, outline=None):
        pts = [rot(x * S, y * S) for x, y in points]
        d.polygon(pts, fill=fill, outline=outline)

    poly([(-0.045, -0.02), (0.045, -0.02), (0.032, -0.36), (0.0, -0.44), (-0.032, -0.36)],
         fill=GOLD, outline=OUTLINE)
    poly([(-0.045, -0.02), (0.0, -0.02), (0.0, -0.44), (-0.032, -0.36)], fill=GOLD_LIGHT)
    d.line([rot(0 * S, -0.04 * S), rot(0 * S, -0.42 * S)], fill=GOLD_DARK, width=max(1, ss))
    poly([(-0.13, -0.02), (0.13, -0.02), (0.13, 0.025), (-0.13, 0.025)], fill=GOLD_DARK, outline=OUTLINE)
    poly([(-0.11, -0.01), (0.11, -0.01), (0.11, 0.01), (-0.11, 0.01)], fill=GOLD)
    poly([(-0.028, 0.025), (0.028, 0.025), (0.028, 0.19), (-0.028, 0.19)], fill=GOLD_DARK, outline=OUTLINE)
    x0, y0 = rot(0, 0.22 * S)
    r = 0.045 * S
    d.ellipse((x0 - r, y0 - r, x0 + r, y0 + r), fill=GOLD, outline=OUTLINE, width=ss)
    im = im.resize((size, size), Image.LANCZOS)

    alpha = im.split()[3]
    glow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    glow.paste(Image.new("RGBA", (size, size), (0, 0, 0, 160)), (0, 0), alpha)
    glow = glow.filter(ImageFilter.GaussianBlur(max(1.0, size * 0.03)))
    out = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    out.alpha_composite(glow, (0, max(1, int(size * 0.03))))
    out.alpha_composite(im)
    return out


def gold_tint(im):
    """把灰白兵种类别图标按亮度重映射为暗金色。"""
    px = im.load()
    for y in range(im.height):
        for x in range(im.width):
            r, g, b, a = px[x, y]
            lum = (r * 299 + g * 587 + b * 114) // 1000
            t = lum / 255.0
            px[x, y] = (
                int(34 + (238 - 34) * t),
                int(20 + (206 - 20) * t),
                int(10 + (132 - 10) * t),
                a,
            )
    return im


def build_class_icon(dds_bytes):
    im = gold_tint(Image.open(io.BytesIO(dds_bytes)).convert("RGBA"))
    small = im.resize((44, 44), Image.LANCZOS)
    canvas = Image.new("RGBA", (63, 63), (0, 0, 0, 0))
    alpha = small.split()[3]
    shadow = Image.new("RGBA", (63, 63), (0, 0, 0, 0))
    shadow.paste(Image.new("RGBA", (44, 44), (0, 0, 0, 150)), (10, 11), alpha)
    shadow = shadow.filter(ImageFilter.GaussianBlur(1.2))
    canvas.alpha_composite(shadow)
    canvas.alpha_composite(small, (9, 9))
    return canvas


def build_panel_bg(w=1500, h=900):
    """图 2 风格深邃靛紫/暖金战锤氛围背景 + 中心微光 + 细腻噪点 + 四周暗角。"""
    base = Image.new("RGBA", (w, h), (18, 16, 26, 255))
    # 纵向氛围渐变：顶部深靛紫 -> 中段暖暗紫红 -> 底部深暗褐
    grad = Image.new("RGBA", (1, h))
    for y in range(h):
        t = y / float(max(1, h - 1))
        if t < 0.45:
            u = t / 0.45
            r = int(16 + (42 - 16) * u)
            g = int(18 + (28 - 18) * u)
            b = int(32 + (44 - 32) * u)
        else:
            u = (t - 0.45) / 0.55
            r = int(42 + (20 - 42) * u)
            g = int(28 + (16 - 28) * u)
            b = int(44 + (20 - 44) * u)
        grad.putpixel((0, y), (r, g, b, 255))
    base = grad.resize((w, h), Image.BILINEAR)

    # 中央偏右（升级树主区）柔和暖金暗光晕
    glow = Image.radial_gradient("L").resize((int(w * 1.05), int(h * 1.05)), Image.BICUBIC)
    glow = glow.point(lambda v: int(max(0, (190 - v) * 0.24)))
    warm = Image.new("RGBA", glow.size, (128, 76, 52, 255))
    warm.putalpha(glow)
    base.alpha_composite(warm, (int(w * 0.08), -int(h * 0.05)))

    # 细腻雾感噪点
    rnd = random.Random(20261219)
    noise = Image.new("L", (160, 100))
    noise.putdata([rnd.randint(0, 56) for _ in range(160 * 100)])
    noise = noise.resize((w, h), Image.BICUBIC).convert("RGBA")
    base = Image.blend(base, noise, 0.09)

    # 四周深暗角压边
    vignette = Image.radial_gradient("L").resize((w, h), Image.BICUBIC)
    vignette = vignette.point(lambda v: int(min(188, max(0, (v - 96) * 1.25))))
    dark = Image.new("RGBA", (w, h), (6, 5, 10, 255))
    dark.putalpha(vignette)
    base.alpha_composite(dark)

    # 顶部 2px 暗金细高光线
    d = ImageDraw.Draw(base)
    d.line([(0, 0), (w - 1, 0)], fill=(176, 144, 88, 120), width=1)
    return base


def build_arrow(w=48, h=16):
    """向右的暗金升级箭头。"""
    ss = 4
    W, H = w * ss, h * ss
    im = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    cy = H // 2
    shaft_l = int(W * 0.08)
    shaft_r = int(W * 0.62)
    thick = max(1, int(H * 0.20))
    d.rectangle((shaft_l, cy - thick // 2, shaft_r, cy + thick // 2), fill=GOLD)
    d.rectangle((shaft_l, cy - thick // 2, shaft_r, cy), fill=GOLD_LIGHT)
    head_l = int(W * 0.58)
    head_r = int(W * 0.94)
    head_h = int(H * 0.42)
    d.polygon([(head_l, cy - head_h), (head_r, cy), (head_l, cy + head_h)], fill=GOLD, outline=OUTLINE)
    d.polygon([(head_l, cy - head_h), (head_r, cy), (head_l, cy)], fill=GOLD_LIGHT)
    im = im.resize((w, h), Image.LANCZOS)
    alpha = im.split()[3]
    glow = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    glow.paste(Image.new("RGBA", (w, h), (0, 0, 0, 140)), (0, 0), alpha)
    glow = glow.filter(ImageFilter.GaussianBlur(1.2))
    out = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    out.alpha_composite(glow, (0, 1))
    out.alpha_composite(im)
    return out


def build_tab_frame(size=72, selected=False):
    """圆形大类页签按钮：暗底金环，选中态亮金环+外发光。"""
    ss = 4
    S = size * ss
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    pad = int(S * 0.08)
    ring_w = max(2, int(S * (0.075 if selected else 0.05)))
    if selected:
        glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        gd = ImageDraw.Draw(glow)
        gd.ellipse((pad - ring_w, pad - ring_w, S - pad + ring_w, S - pad + ring_w),
                   fill=(245, 207, 110, 170))
        glow = glow.filter(ImageFilter.GaussianBlur(S * 0.04))
        im.alpha_composite(glow)
        d = ImageDraw.Draw(im)
    fill = (46, 34, 22, 245) if selected else (26, 20, 16, 238)
    ring = GOLD_LIGHT if selected else GOLD_DIM
    d.ellipse((pad, pad, S - pad, S - pad), fill=fill, outline=ring, width=ring_w)
    inner = pad + ring_w + max(1, int(S * 0.03))
    d.ellipse((inner, inner, S - inner, S - inner),
              outline=(GOLD_DARK if selected else (84, 68, 46)), width=max(1, int(S * 0.018)))
    im = im.resize((size, size), Image.LANCZOS)
    return im


def build_line(w=64, h=2, rgba=(184, 148, 82, 165)):
    im = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    d.rectangle((0, 0, w - 1, h - 1), fill=rgba)
    return im


def build_arrow_up(w=12, h=10, rgba=(72, 186, 224, 240)):
    """向上的升级树小箭头（用于垂直连线顶端）。"""
    ss = 4
    W, H = w * ss, h * ss
    im = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    d.polygon([(W // 2, int(H * 0.10)), (int(W * 0.92), int(H * 0.90)), (int(W * 0.08), int(H * 0.90))], fill=rgba)
    return im.resize((w, h), Image.LANCZOS)


def build_scroll_skin():
    """暗金横向滚动条皮肤：轨道、滑块、左右箭头。"""
    tw, th = 64, 10
    track = Image.new("RGBA", (tw, th), (0, 0, 0, 0))
    d = ImageDraw.Draw(track)
    d.rectangle((0, 1, tw, th - 2), fill=(26, 19, 14, 235))
    d.line([(0, 0), (tw, 0)], fill=(122, 100, 62, 230), width=1)
    d.line([(0, th - 1), (tw, th - 1)], fill=(122, 100, 62, 230), width=1)
    d.line([(0, 2), (tw, 2)], fill=(60, 46, 30, 180), width=1)

    w, h = 48, 16
    ss = 4
    S = (w * ss, h * ss)
    thumb = Image.new("RGBA", S, (0, 0, 0, 0))
    td = ImageDraw.Draw(thumb)
    td.rounded_rectangle((2 * ss, 2 * ss, (w - 2) * ss, (h - 2) * ss), radius=5 * ss,
                         fill=(58, 43, 26, 250), outline=(184, 148, 82, 255), width=2 * ss)
    td.rounded_rectangle((6 * ss, 4 * ss, (w - 6) * ss, 7 * ss), radius=3 * ss,
                         fill=(232, 200, 128, 190))
    td.line([(6 * ss, (h - 5) * ss), ((w - 6) * ss, (h - 5) * ss)], fill=(112, 78, 36, 220), width=ss)
    thumb = thumb.resize((w, h), Image.LANCZOS)

    def arrow(direction):
        aw, ah = 18, 14
        S2 = (aw * ss, ah * ss)
        im = Image.new("RGBA", S2, (0, 0, 0, 0))
        ad = ImageDraw.Draw(im)
        cy = ah * ss // 2
        if direction == "left":
            pts = [(5 * ss, cy), (13 * ss, 3 * ss), (13 * ss, (ah - 3) * ss)]
        else:
            pts = [(aw * ss - 5 * ss, cy), (aw * ss - 13 * ss, 3 * ss), (aw * ss - 13 * ss, (ah - 3) * ss)]
        ad.polygon(pts, fill=(232, 200, 128, 255), outline=(28, 16, 8, 255))
        return im.resize((aw, ah), Image.LANCZOS)

    return track, thumb, arrow("left"), arrow("right")


def build_lock(size=36):
    """等级不足时覆盖在兵牌上的暗金锁图标。"""
    ss = 4
    S = size * ss
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    lw = max(2, int(S * 0.07))
    # 锁梁（上方半圆拱）
    arc_box = (int(S * 0.27), int(S * 0.08), int(S * 0.73), int(S * 0.54))
    d.arc(arc_box, 180, 360, fill=GOLD_LIGHT, width=lw)
    d.line([(int(S * 0.27) + lw // 2, int(S * 0.31)), (int(S * 0.27) + lw // 2, int(S * 0.45))],
           fill=GOLD_LIGHT, width=lw)
    d.line([(int(S * 0.73) - lw // 2, int(S * 0.31)), (int(S * 0.73) - lw // 2, int(S * 0.45))],
           fill=GOLD_LIGHT, width=lw)
    # 锁体
    body = (int(S * 0.20), int(S * 0.40), int(S * 0.80), int(S * 0.90))
    d.rounded_rectangle(body, radius=int(S * 0.08), fill=GOLD, outline=OUTLINE, width=lw // 2)
    d.rectangle((body[0] + lw, body[1] + lw, body[2] - lw, body[1] + int(S * 0.16)), fill=GOLD_LIGHT)
    # 钥匙孔
    kx, ky = S // 2, int(S * 0.62)
    kr = int(S * 0.075)
    d.ellipse((kx - kr, ky - kr, kx + kr, ky + kr), fill=OUTLINE)
    d.polygon([(kx - kr // 2, ky + kr // 2), (kx + kr // 2, ky + kr // 2),
               (kx + kr // 3, ky + int(S * 0.16)), (kx - kr // 3, ky + int(S * 0.16))], fill=OUTLINE)
    im = im.resize((size, size), Image.LANCZOS)
    alpha = im.split()[3]
    glow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    glow.paste(Image.new("RGBA", (size, size), (0, 0, 0, 170)), (0, 0), alpha)
    glow = glow.filter(ImageFilter.GaussianBlur(1.4))
    out = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    out.alpha_composite(glow, (0, 1))
    out.alpha_composite(im)
    return out


def build_group_icon(size=28, off=False):
    """右上角「小组」切换图标：分组开=三圆点成组套环，分组关=同形加斜杠。"""
    ss = 4
    S = size * ss
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    cx = cy = S / 2
    ring_r = S * 0.36
    ring_w = max(2, int(S * 0.075))
    d.ellipse((cx - ring_r, cy - ring_r, cx + ring_r, cy + ring_r), outline=OUTLINE, width=ring_w + 2 * ss)
    d.ellipse((cx - ring_r, cy - ring_r, cx + ring_r, cy + ring_r), outline=GOLD_LIGHT, width=ring_w)
    dot_r = S * 0.10
    dot_pts = [
        (cx, cy - S * 0.16),
        (cx - S * 0.17, cy + S * 0.11),
        (cx + S * 0.17, cy + S * 0.11),
    ]
    for px, py in dot_pts:
        d.ellipse((px - dot_r - ss, py - dot_r - ss, px + dot_r + ss, py + dot_r + ss), fill=OUTLINE)
        d.ellipse((px - dot_r, py - dot_r, px + dot_r, py + dot_r), fill=GOLD)
    if off:
        # 暗红斜杠：不区分小组
        x0, y0 = S * 0.16, S * 0.16
        x1, y1 = S - S * 0.16, S - S * 0.16
        sw = max(3, int(S * 0.13))
        d.line([(x0, y0), (x1, y1)], fill=OUTLINE, width=sw + 2 * ss)
        d.line([(x0, y0), (x1, y1)], fill=(226, 74, 58, 255), width=sw)
    im = im.resize((size, size), Image.LANCZOS)
    alpha = im.split()[3]
    glow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    glow.paste(Image.new("RGBA", (size, size), (0, 0, 0, 140)), (0, 0), alpha)
    glow = glow.filter(ImageFilter.GaussianBlur(1.0))
    out = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    out.alpha_composite(glow, (0, 1))
    out.alpha_composite(im)
    return out


def build_elite_icon(size=28, off=False):
    """右上角「精英」切换图标：显示精英=金色王冠，屏蔽精英=同形加暗红斜杠。"""
    ss = 4
    S = size * ss
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    cx = cy = S / 2
    ring_r = S * 0.36
    ring_w = max(2, int(S * 0.075))
    d.ellipse((cx - ring_r, cy - ring_r, cx + ring_r, cy + ring_r), outline=OUTLINE, width=ring_w + 2 * ss)
    d.ellipse((cx - ring_r, cy - ring_r, cx + ring_r, cy + ring_r), outline=GOLD_LIGHT, width=ring_w)
    crown = [
        (S * 0.29, S * 0.64), (S * 0.24, S * 0.38), (S * 0.43, S * 0.52),
        (S * 0.50, S * 0.34), (S * 0.57, S * 0.52), (S * 0.76, S * 0.38),
        (S * 0.71, S * 0.64),
    ]
    d.polygon(crown, fill=GOLD, outline=OUTLINE)
    d.line([(S * 0.29, S * 0.64), (S * 0.71, S * 0.64)], fill=OUTLINE, width=max(2, int(S * 0.055)))
    for px, py in ((S * 0.24, S * 0.38), (S * 0.50, S * 0.34), (S * 0.76, S * 0.38)):
        r = S * 0.045
        d.ellipse((px - r, py - r, px + r, py + r), fill=GOLD_LIGHT)
    if off:
        # 暗红斜杠：屏蔽精英
        x0, y0 = S * 0.16, S * 0.16
        x1, y1 = S - S * 0.16, S - S * 0.16
        sw = max(3, int(S * 0.13))
        d.line([(x0, y0), (x1, y1)], fill=OUTLINE, width=sw + 2 * ss)
        d.line([(x0, y0), (x1, y1)], fill=(226, 74, 58, 255), width=sw)
    im = im.resize((size, size), Image.LANCZOS)
    alpha = im.split()[3]
    glow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    glow.paste(Image.new("RGBA", (size, size), (0, 0, 0, 140)), (0, 0), alpha)
    glow = glow.filter(ImageFilter.GaussianBlur(1.0))
    out = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    out.alpha_composite(glow, (0, 1))
    out.alpha_composite(im)
    return out


def build_monster_icon(size=28, off=False):
    """右上角「怪兽」切换图标：显示怪兽=三道爪痕，屏蔽怪兽=同形加暗红斜杠。"""
    ss = 4
    S = size * ss
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    cx = cy = S / 2
    ring_r = S * 0.36
    ring_w = max(2, int(S * 0.075))
    d.ellipse((cx - ring_r, cy - ring_r, cx + ring_r, cy + ring_r), outline=OUTLINE, width=ring_w + 2 * ss)
    d.ellipse((cx - ring_r, cy - ring_r, cx + ring_r, cy + ring_r), outline=GOLD_LIGHT, width=ring_w)
    claw_w = max(2, int(S * 0.06))
    for dx in (-S * 0.13, 0.0, S * 0.13):
        x0, y0 = cx + dx + S * 0.05, cy - S * 0.15
        x1, y1 = cx + dx - S * 0.05, cy + S * 0.15
        d.line([(x0, y0), (x1, y1)], fill=OUTLINE, width=claw_w + 2 * ss)
        d.line([(x0, y0), (x1, y1)], fill=GOLD, width=claw_w)
    if off:
        # 暗红斜杠：屏蔽怪兽
        x0, y0 = S * 0.16, S * 0.16
        x1, y1 = S - S * 0.16, S - S * 0.16
        sw = max(3, int(S * 0.13))
        d.line([(x0, y0), (x1, y1)], fill=OUTLINE, width=sw + 2 * ss)
        d.line([(x0, y0), (x1, y1)], fill=(226, 74, 58, 255), width=sw)
    im = im.resize((size, size), Image.LANCZOS)
    alpha = im.split()[3]
    glow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    glow.paste(Image.new("RGBA", (size, size), (0, 0, 0, 140)), (0, 0), alpha)
    glow = glow.filter(ImageFilter.GaussianBlur(1.0))
    out = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    out.alpha_composite(glow, (0, 1))
    out.alpha_composite(im)
    return out


def main():
    os.makedirs(SKIN_DIR, exist_ok=True)
    os.makedirs(DIST, exist_ok=True)

    btn = draw_sword(64)
    btn_path = os.path.join(SKIN_DIR, "warband_std_btn.png")
    btn.save(btn_path, "PNG", optimize=True)
    print("Wrote", btn_path, os.path.getsize(btn_path), "bytes")

    ui_pack = PackReader(GAME_DATA / "ui.pack")
    for short, dds_name in CLASS_ICON_DDS.items():
        dds = ui_pack.read(f"ui/common ui/unit_category_icons/{dds_name}.dds")
        icon = build_class_icon(dds)
        out = os.path.join(SKIN_DIR, f"warband_std_icon_{short}.png")
        icon.save(out, "PNG", optimize=True)
        print("Wrote", out, os.path.getsize(out), "bytes")
    ui_pack.close()

    bg = build_panel_bg(1500, 900)
    bg_path = os.path.join(SKIN_DIR, "warband_std_panel_bg.png")
    bg.save(bg_path, "PNG", optimize=True)
    print("Wrote", bg_path, os.path.getsize(bg_path), "bytes")

    arrow_path = os.path.join(SKIN_DIR, "warband_std_arrow.png")
    build_arrow().save(arrow_path, "PNG", optimize=True)
    print("Wrote", arrow_path, os.path.getsize(arrow_path), "bytes")

    lock_path = os.path.join(SKIN_DIR, "warband_std_lock.png")
    build_lock().save(lock_path, "PNG", optimize=True)
    print("Wrote", lock_path, os.path.getsize(lock_path), "bytes")

    for name, off in (("warband_std_group_on.png", False), ("warband_std_group_off.png", True)):
        gp = os.path.join(SKIN_DIR, name)
        build_group_icon(28, off).save(gp, "PNG", optimize=True)
        print("Wrote", gp, os.path.getsize(gp), "bytes")

    for name, off in (("warband_std_elite_on.png", False), ("warband_std_elite_off.png", True)):
        ep = os.path.join(SKIN_DIR, name)
        build_elite_icon(28, off).save(ep, "PNG", optimize=True)
        print("Wrote", ep, os.path.getsize(ep), "bytes")

    for name, off in (("warband_std_monster_on.png", False), ("warband_std_monster_off.png", True)):
        mp = os.path.join(SKIN_DIR, name)
        build_monster_icon(28, off).save(mp, "PNG", optimize=True)
        print("Wrote", mp, os.path.getsize(mp), "bytes")

    for name, sel in (("warband_std_tab.png", False), ("warband_std_tab_sel.png", True)):
        tp = os.path.join(SKIN_DIR, name)
        build_tab_frame(72, sel).save(tp, "PNG", optimize=True)
        print("Wrote", tp, os.path.getsize(tp), "bytes")

    lp = os.path.join(SKIN_DIR, "warband_std_line_h.png")
    build_line().save(lp, "PNG", optimize=True)
    print("Wrote", lp, os.path.getsize(lp), "bytes")

    track, thumb, left, right = build_scroll_skin()
    for name, im in (("warband_std_scroll_track.png", track), ("warband_std_scroll_thumb.png", thumb),
                     ("warband_std_scroll_left.png", left), ("warband_std_scroll_right.png", right)):
        sp = os.path.join(SKIN_DIR, name)
        im.save(sp, "PNG", optimize=True)
        print("Wrote", sp, os.path.getsize(sp), "bytes")

    for fname, rgba in (
        ("warband_std_line_blue.png", (62, 178, 218, 230)),
        ("warband_std_line_gray.png", (150, 150, 158, 96)),
    ):
        p = os.path.join(SKIN_DIR, fname)
        build_line(16, 16, rgba).save(p, "PNG", optimize=True)
        print("Wrote", p, os.path.getsize(p), "bytes")

    for fname, rgba in (
        ("warband_std_arrow_up_blue.png", (86, 204, 242, 248)),
        ("warband_std_arrow_up_gray.png", (166, 166, 174, 128)),
    ):
        p = os.path.join(SKIN_DIR, fname)
        build_arrow_up(12, 10, rgba).save(p, "PNG", optimize=True)
        print("Wrote", p, os.path.getsize(p), "bytes")

    size = 512
    cover = Image.new("RGBA", (size, size), (24, 20, 16, 255))
    rnd_img = Image.effect_noise((size, size), 18).convert("L")
    noise = Image.merge("RGBA", (rnd_img, rnd_img, rnd_img, Image.new("L", (size, size), 30)))
    cover.alpha_composite(noise)
    sword = draw_sword(340)
    cover.alpha_composite(sword, ((size - 340) // 2, 46))
    d = ImageDraw.Draw(cover)
    d.rectangle((14, 14, size - 15, size - 15), outline=(*GOLD_DIM, 220), width=3)
    d.rectangle((24, 24, size - 25, size - 25), outline=(*GOLD_DIM, 110), width=1)

    def font(path, px):
        try:
            return ImageFont.truetype(path, px)
        except OSError:
            return ImageFont.load_default()

    f_cn = font(FONT_CN, 52)
    f_en = font(FONT_EN, 22)

    def draw_center(text, y, f, fill):
        box = d.textbbox((0, 0), text, font=f)
        d.text(((size - (box[2] - box[0])) / 2, y), text, font=f, fill=fill)

    draw_center("战帮升级标准化", 338, f_cn, GOLD)
    draw_center("WARBAND UPGRADE STANDARDIZATION", 424, f_en, (240, 214, 160))

    cover_path = os.path.join(DIST, "warband_std.png")
    cover.convert("RGB").save(cover_path, "PNG", optimize=True)
    print("Wrote", cover_path, os.path.getsize(cover_path), "bytes")


if __name__ == "__main__":
    main()
