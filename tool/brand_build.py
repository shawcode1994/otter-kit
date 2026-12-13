#!/usr/bin/env python3
"""v2 品牌构建：private/brand/{app}/ → otter-library/{common,<app>}/。

母版源（零遗留）：
  private/brand/silhouette.png
  private/brand/<app>/{icon.png,dart.png,anim.mp4[,badge.svg]}
  private/avatars/*.png

公开输出（不把平台图标树或 mark.png 写进 otter-library）：
  common/{otter_black,otter_white,logo_otter}.png
  <app>/icon.png          (1024px 圆角)
  <app>/logo_badge.png    (512px)
  <app>/splash/{sys.png,dart.png,anim.mp4}
  otter-gametime/data/avatars/*.webp

平台图标（macos/windows/ios/android）由 `tool/app/assets.py` 按需在 App 仓本地生成，
直接复用本模块导出的 `generate_*_icons` 函数。

  ./tool/otter lib brand [app ...]
"""
from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

from fs_util import link_or_copy, load_family
from paths import library_private, library_public

INK = (11, 10, 20)
WHITE = (255, 255, 255)
SPLASH_BG = (11, 10, 20)  # #0B0A14
RADIUS = 0.225

ICON_BADGE = {
    "otter-git": {"scale": 0.215, "anchor": (0.80, 0.195)},
    "otter-tools": {"scale": 0.215, "anchor": (0.80, 0.195)},
    "otter-gametime": {"scale": 0.20, "anchor": (0.80, 0.18)},
    "otter-link": {"scale": 0.21, "anchor": (0.80, 0.19)},
    "otter-days": {"scale": 0.205, "anchor": (0.80, 0.185)},
}

IOS_ICONS = [
    ("iphone", 20, (2, 3)),
    ("iphone", 29, (1, 2, 3)),
    ("iphone", 40, (2, 3)),
    ("iphone", 57, (1, 2)),
    ("iphone", 60, (2, 3)),
    ("ipad", 20, (1, 2)),
    ("ipad", 29, (1, 2)),
    ("ipad", 40, (1, 2)),
    ("ipad", 50, (1, 2)),
    ("ipad", 72, (1, 2)),
    ("ipad", 76, (1, 2)),
    ("ipad", 83.5, (2,)),
    ("ios-marketing", 1024, (1,)),
]
ANDROID_DENSITY = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}


def hex_rgb(h: str) -> tuple[int, int, int]:
    h = h.lstrip("#")
    return int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)


def app_colors(fam_data: dict | None = None) -> dict[str, tuple[tuple[int, int, int], tuple[int, int, int]]]:
    data = fam_data or load_family()
    out: dict[str, tuple[tuple[int, int, int], tuple[int, int, int]]] = {}
    for app, meta in (data.get("apps") or {}).items():
        cs = meta.get("colors")
        if cs and len(cs) >= 2:
            out[app] = (hex_rgb(cs[0]), hex_rgb(cs[1]))
    return out


def clear_transparent_rgb(im: Image.Image, thresh: int = 8) -> Image.Image:
    """透明像素 RGB 清零，避免圆角外残留白底冒出白四角。"""
    im = im.convert("RGBA")
    _, _, _, a = im.split()
    gone = a.point(lambda v: 255 if v <= thresh else 0)
    empty = Image.new("RGBA", im.size, (0, 0, 0, 0))
    return Image.composite(empty, im, gone)


def write_png(im: Image.Image, path: str | Path, size: int | None = None) -> None:
    p = Path(path)
    p.parent.mkdir(parents=True, exist_ok=True)
    out = im.resize((size, size), Image.LANCZOS) if size else im
    if out.mode == "RGBA" or "A" in out.getbands():
        out = clear_transparent_rgb(out.convert("RGBA"))
    out.save(p, optimize=True)


def write_json(data: dict, path: str | Path) -> None:
    p = Path(path)
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")


def rounded(im: Image.Image, radius: float) -> Image.Image:
    w, h = im.size
    mask = Image.new("L", (w * 4, h * 4), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, w * 4 - 1, h * 4 - 1), radius=radius * 4, fill=255
    )
    out = im.convert("RGBA")
    out.putalpha(mask.resize((w, h), Image.LANCZOS))
    return out


def ensure_rounded(im: Image.Image, radius_frac: float = RADIUS) -> Image.Image:
    """母版已是透明圆角则不再套一层，避免图标越缩越小。"""
    im = im.convert("RGBA")
    if im.getpixel((0, 0))[3] < 16:
        return clear_transparent_rgb(im)
    return clear_transparent_rgb(rounded(im, im.width * radius_frac))


def flatten_opaque(im: Image.Image, rgb: tuple[int, int, int]) -> Image.Image:
    """iOS Marketing 1024 禁止透明：圆角图铺到品牌色实底上。"""
    im = im.convert("RGBA")
    bg = Image.new("RGBA", im.size, rgb + (255,))
    return Image.alpha_composite(bg, im).convert("RGB")


def square(im: Image.Image, margin: float) -> Image.Image:
    """按 alpha 贴边裁切，再居中放进带 margin 的透明方图。"""
    bbox = im.getchannel("A").point(lambda v: 255 if v > 8 else 0).getbbox()
    if bbox:
        im = im.crop(bbox)
    side = round(max(im.size) * (1 + 2 * margin))
    out = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    out.alpha_composite(im, ((side - im.width) // 2, (side - im.height) // 2))
    return out


def _place_silhouette(
    canvas: Image.Image,
    silhouette: Image.Image,
    side: int,
    fill_ratio: float = 0.84,
    fill: tuple[int, int, int] = INK,
) -> None:
    sil = silhouette.convert("RGBA")
    bbox = sil.getchannel("A").point(lambda v: 255 if v > 8 else 0).getbbox()
    if not bbox:
        return
    sil = sil.crop(bbox)
    target = int(side * fill_ratio)
    sc = target / max(sil.size)
    nw, nh = max(1, round(sil.width * sc)), max(1, round(sil.height * sc))
    sil = sil.resize((nw, nh), Image.LANCZOS)
    layer = Image.new("RGBA", (nw, nh), fill + (0,))
    layer.putalpha(sil.getchannel("A"))
    ox = (side - nw) // 2
    oy = (side - nh) // 2 + int(side * 0.035)
    canvas.alpha_composite(layer, (ox, oy))


def _place_badge(
    canvas: Image.Image,
    badge_layer: Image.Image,
    side: int,
    app: str | None = None,
    fill: tuple[int, int, int] | None = None,
) -> None:
    bb = badge_layer.convert("RGBA")
    bbox = bb.getchannel("A").point(lambda v: 255 if v > 8 else 0).getbbox()
    if not bbox:
        return
    bb = bb.crop(bbox)
    if fill is not None:
        tinted = Image.new("RGBA", bb.size, fill + (0,))
        tinted.putalpha(bb.getchannel("A"))
        bb = tinted
    cfg = ICON_BADGE.get(app or "otter-git", ICON_BADGE["otter-git"])
    target = int(side * cfg["scale"])
    sc = target / max(bb.size)
    nw, nh = max(1, round(bb.width * sc)), max(1, round(bb.height * sc))
    bb = bb.resize((nw, nh), Image.LANCZOS)
    ax, ay = cfg["anchor"]
    cx, cy = int(side * ax), int(side * ay)
    canvas.alpha_composite(bb, (cx - nw // 2, cy - nh // 2))


def logo_silhouette_layer(silhouette: Image.Image, side: int = 512) -> Image.Image:
    canvas = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    _place_silhouette(canvas, silhouette, side, fill_ratio=0.8, fill=INK)
    return canvas


def logo_badge_plate(badge_layer: Image.Image, side: int = 512, app: str | None = None) -> Image.Image:
    canvas = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    _place_badge(canvas, badge_layer, side, app, fill=INK)
    return canvas


def _glyph_canvas(n: int):
    m = Image.new("L", (n, n), 0)
    return m, ImageDraw.Draw(m)


def _glyph_git(n: int) -> Image.Image:
    m, d = _glyph_canvas(n)
    w, r = n * 0.15, n * 0.15
    a, b, c = (n * 0.28, n * 0.18), (n * 0.28, n * 0.82), (n * 0.72, n * 0.30)
    d.line([a, b], fill=255, width=round(w))
    d.line([c, (c[0], n * 0.46), (n * 0.28, n * 0.66)], fill=255, width=round(w), joint="curve")
    for x, y in (a, b, c):
        d.ellipse((x - r, y - r, x + r, y + r), fill=255)
    return m


def _glyph_tools(n: int) -> Image.Image:
    m, d = _glyph_canvas(n)
    d.line([(n * 0.20, n * 0.80), (n * 0.55, n * 0.45)], fill=255, width=round(n * 0.21))
    r = n * 0.105
    d.ellipse((n * 0.20 - r, n * 0.80 - r, n * 0.20 + r, n * 0.80 + r), fill=255)
    hx, hy, hr = n * 0.64, n * 0.36, n * 0.29
    d.ellipse((hx - hr, hy - hr, hx + hr, hy + hr), fill=255)
    cx, cy, cr = n * 0.81, n * 0.19, n * 0.17
    d.ellipse((cx - cr, cy - cr, cx + cr, cy + cr), fill=0)
    return m


def _glyph_gametime(n: int) -> Image.Image:
    m, d = _glyph_canvas(n)
    d.rounded_rectangle((n * 0.06, n * 0.26, n * 0.94, n * 0.68), radius=n * 0.2, fill=255)
    d.ellipse((n * 0.06, n * 0.40, n * 0.40, n * 0.84), fill=255)
    d.ellipse((n * 0.60, n * 0.40, n * 0.94, n * 0.84), fill=255)
    px, py, arm, th = n * 0.29, n * 0.47, n * 0.10, n * 0.045
    d.rectangle((px - arm, py - th, px + arm, py + th), fill=0)
    d.rectangle((px - th, py - arm, px + th, py + arm), fill=0)
    br = n * 0.05
    for bx, by in ((n * 0.66, n * 0.43), (n * 0.76, n * 0.53)):
        d.ellipse((bx - br, by - br, bx + br, by + br), fill=0)
    return m


def _glyph_link(n: int) -> Image.Image:
    """水獭连接角标：双环相扣连接符。"""
    m, d = _glyph_canvas(n)
    stroke = max(4, round(n * 0.13))
    r = n * 0.22
    # 左下圆环与右上圆环
    c1 = (n * 0.34, n * 0.66)
    c2 = (n * 0.66, n * 0.34)
    for cx, cy in (c1, c2):
        d.ellipse((cx - r, cy - r, cx + r, cy + r), outline=255, width=stroke)
    # 中心连接杠
    d.line([(n * 0.42, n * 0.58), (n * 0.58, n * 0.42)], fill=255, width=stroke)
    return m


def _glyph_days(n: int) -> Image.Image:
    """水獭Days角标：极简日历卡。"""
    m, d = _glyph_canvas(n)
    d.rounded_rectangle((n * 0.14, n * 0.22, n * 0.86, n * 0.86), radius=n * 0.14, fill=255)
    # 顶部挂环
    ring_w = n * 0.11
    for rx in (n * 0.34, n * 0.66):
        d.rounded_rectangle(
            (rx - ring_w / 2, n * 0.10, rx + ring_w / 2, n * 0.32),
            radius=ring_w / 2,
            fill=255,
        )
    # 内镂空日期窗 + 圆点
    d.rounded_rectangle((n * 0.25, n * 0.42, n * 0.75, n * 0.75), radius=n * 0.06, fill=0)
    dr = n * 0.08
    d.ellipse((n * 0.50 - dr, n * 0.585 - dr, n * 0.50 + dr, n * 0.585 + dr), fill=255)
    return m


GLYPHS = {
    "otter-git": _glyph_git,
    "otter-tools": _glyph_tools,
    "otter-gametime": _glyph_gametime,
    "otter-link": _glyph_link,
    "otter-days": _glyph_days,
}


def vector_badge(app: str, size: int = 512) -> Image.Image:
    """矢量角标符号（无圆底），4 倍超采样缩回。"""
    fn = GLYPHS.get(app)
    if fn is None:
        raise SystemExit(f"缺少矢量角标 GLYPHS[{app}] 且未提供 badge.svg")
    mask = fn(size * 4).resize((size, size), Image.LANCZOS)
    out = Image.new("RGBA", (size, size), INK + (0,))
    out.putalpha(mask)
    bbox = mask.point(lambda v: 255 if v > 8 else 0).getbbox()
    return out.crop(bbox) if bbox else out


def rasterize_svg(svg_path: Path, size: int = 512) -> Image.Image | None:
    """优先使用 rsvg-convert 栅格化可选 badge.svg。"""
    rsvg = shutil.which("rsvg-convert")
    if rsvg:
        with tempfile.TemporaryDirectory() as tmp:
            out_png = Path(tmp) / "badge.png"
            subprocess.run(
                [rsvg, "-w", str(size), "-h", str(size), str(svg_path), "-o", str(out_png)],
                check=True,
            )
            im = Image.open(out_png).convert("RGBA")
            bbox = im.getchannel("A").point(lambda v: 255 if v > 8 else 0).getbbox()
            return im.crop(bbox) if bbox else im
    return None


def load_app_badge(
    app: str,
    *,
    size: int = 512,
    private_brand_dir: Path | None = None,
    logo_badge_path: Path | None = None,
) -> Image.Image:
    """按优先级加载角标：private/brand/<app>/badge.svg → logo_badge.png → 矢量内置 glyph。"""
    if private_brand_dir:
        svg = private_brand_dir / app / "badge.svg"
        if svg.is_file():
            im = rasterize_svg(svg, size=size)
            if im is not None:
                return im
    if logo_badge_path and logo_badge_path.is_file():
        im = Image.open(logo_badge_path).convert("RGBA")
        bbox = im.getchannel("A").point(lambda v: 255 if v > 8 else 0).getbbox()
        if bbox:
            return im.crop(bbox)
    return vector_badge(app, size=size)


def template_rgb(im: Image.Image) -> Image.Image:
    """菜单栏 / 托盘单色模板图（形状来自 alpha）。"""
    im = im.convert("RGBA")
    a = im.getchannel("A")
    bbox = a.point(lambda v: 255 if v > 8 else 0).getbbox()
    if not bbox:
        return im
    crop = im.crop(bbox)
    out = Image.new("RGBA", crop.size, (0, 0, 0, 255))
    out.putalpha(crop.getchannel("A"))
    return out


def status_bar_glyph(badge: Image.Image, px: int) -> Image.Image:
    """菜单栏 18pt 模板：仅角标符号，略加粗笔画，居中留白。"""
    im = template_rgb(badge)
    bbox = im.getchannel("A").point(lambda v: 255 if v > 8 else 0).getbbox()
    if not bbox:
        return Image.new("RGBA", (px, px), (0, 0, 0, 0))
    crop = im.crop(bbox)
    a = crop.getchannel("A").filter(ImageFilter.MaxFilter(3))
    bold = Image.new("RGBA", crop.size, INK + (0,))
    bold.putalpha(a)
    pad = max(2, round(px * 0.14))
    inner = px - 2 * pad
    cw, ch = bold.size
    sc = min(inner / cw, inner / ch)
    nw, nh = max(1, round(cw * sc)), max(1, round(ch * sc))
    small = bold.resize((nw, nh), Image.LANCZOS)
    canvas = Image.new("RGBA", (px, px), (0, 0, 0, 0))
    canvas.alpha_composite(small, ((px - nw) // 2, (px - nh) // 2))
    return canvas


# ── 按需在 App 仓本地生成平台图标（供 tool/app/assets.py 调用） ──────────────────

def generate_macos_icons(app_root: Path, hero: Image.Image, badge: Image.Image) -> None:
    hero_r = ensure_rounded(hero)
    icons = app_root / "macos/Runner/Assets.xcassets/AppIcon.appiconset"
    for n in (16, 32, 64, 128, 256, 512, 1024):
        write_png(hero_r, icons / f"app_icon_{n}.png", n)
    write_json(
        {
            "images": [
                {
                    "size": f"{pt}x{pt}",
                    "idiom": "mac",
                    "filename": f"app_icon_{pt * sc}.png",
                    "scale": f"{sc}x",
                }
                for pt in (16, 32, 128, 256, 512)
                for sc in (1, 2)
            ],
            "info": {"version": 1, "author": "xcode"},
        },
        icons / "Contents.json",
    )

    menubar = app_root / "macos/Runner/Assets.xcassets/MenuBarIcon.imageset"
    for sc in (1, 2):
        write_png(status_bar_glyph(badge, 18 * sc), menubar / f"menubar_{18 * sc}.png")
    write_json(
        {
            "images": [
                {"idiom": "mac", "filename": f"menubar_{18 * sc}.png", "scale": f"{sc}x"}
                for sc in (1, 2)
            ],
            "info": {"version": 1, "author": "xcode"},
            "properties": {"template-rendering-intent": "template"},
        },
        menubar / "Contents.json",
    )


def generate_windows_icons(
    app_root: Path,
    hero: Image.Image,
    badge: Image.Image,
    tray_rgb: tuple[int, int, int],
    *,
    include_tray: bool = False,
) -> None:
    hero_r = ensure_rounded(hero)
    ico_dst = app_root / "windows/runner/resources/app_icon.ico"
    ico_dst.parent.mkdir(parents=True, exist_ok=True)
    hero_r.resize((256, 256), Image.LANCZOS).save(
        ico_dst, sizes=[(n, n) for n in (16, 24, 32, 48, 64, 128, 256)]
    )
    if include_tray:
        status_tpl = status_bar_glyph(badge, 256)
        tray = Image.new("RGBA", status_tpl.size, tray_rgb + (0,))
        tray.putalpha(status_tpl.getchannel("A"))
        tray_dst = app_root / "assets/otter/tray/tray_icon.ico"
        tray_dst.parent.mkdir(parents=True, exist_ok=True)
        tray.save(tray_dst, sizes=[(n, n) for n in (16, 24, 32, 48, 64)])


def generate_ios_icons(
    app_root: Path, hero: Image.Image, edge_rgb: tuple[int, int, int]
) -> None:
    hero_r = ensure_rounded(hero)
    ios_store = flatten_opaque(hero_r, edge_rgb)
    icons = app_root / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
    images = []
    for idiom, pt, scales in IOS_ICONS:
        label = f"{pt:g}x{pt:g}"
        for sc in scales:
            name = f"Icon-App-{label}@{sc}x.png"
            px = round(pt * sc)
            src = ios_store if idiom == "ios-marketing" else hero_r
            write_png(src, icons / name, px)
            images.append(
                {"size": label, "idiom": idiom, "filename": name, "scale": f"{sc}x"}
            )
    write_json(
        {"images": images, "info": {"version": 1, "author": "xcode"}},
        icons / "Contents.json",
    )


def _merge_android_colors_xml(colors_xml: Path, ground: str) -> None:
    """合并更新 ic_launcher_background，不抹掉已有颜色定义。"""
    colors_xml.parent.mkdir(parents=True, exist_ok=True)
    entry = f'    <color name="ic_launcher_background">{ground}</color>'
    if colors_xml.is_file():
        text = colors_xml.read_text(encoding="utf-8")
        pat = re.compile(r'<color\s+name="ic_launcher_background">[^<]*</color>')
        if pat.search(text):
            new_text = pat.sub(entry.strip(), text)
        elif "</resources>" in text:
            new_text = text.replace("</resources>", f"{entry}\n</resources>", 1)
        else:
            new_text = (
                '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
                f"{entry}\n</resources>\n"
            )
        colors_xml.write_text(new_text, encoding="utf-8")
        return
    colors_xml.write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
        f"{entry}\n</resources>\n",
        encoding="utf-8",
    )


def generate_android_icons(
    app_root: Path, hero: Image.Image, edge_rgb: tuple[int, int, int]
) -> None:
    """合并写入 Android 图标资源，严禁 rmtree res/（保护 flutter_native_splash 文件）。"""
    hero_r = ensure_rounded(hero)
    res = app_root / "android/app/src/main/res"
    for name, k in ANDROID_DENSITY.items():
        write_png(hero_r, res / f"mipmap-{name}/ic_launcher.png", round(48 * k))
        write_png(hero_r, res / f"drawable-{name}/ic_launcher_foreground.png", round(108 * k))
    anydpi = res / "mipmap-anydpi-v26"
    anydpi.mkdir(parents=True, exist_ok=True)
    (anydpi / "ic_launcher.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '  <background android:drawable="@color/ic_launcher_background"/>\n'
        "  <foreground>\n"
        "      <inset\n"
        '          android:drawable="@drawable/ic_launcher_foreground"\n'
        '          android:inset="8%" />\n'
        "  </foreground>\n"
        "</adaptive-icon>\n",
        encoding="utf-8",
    )
    ground = "#%02X%02X%02X" % edge_rgb
    _merge_android_colors_xml(res / "values/colors.xml", ground)


# ── otter-library 公开品牌构建 ────────────────────────────────────────────────

def make_sys(icon: Image.Image, size: tuple[int, int]) -> Image.Image:
    """系统启动垫图：深底 + 居中 icon（42%）。"""
    canvas = Image.new("RGB", size, SPLASH_BG)
    side = int(min(size) * 0.42)
    glyph = icon.convert("RGBA").resize((side, side), Image.LANCZOS)
    canvas.paste(glyph, ((size[0] - side) // 2, (size[1] - side) // 2), glyph)
    return canvas


def write_splash(out: Path, src_dir: Path, icon: Image.Image) -> None:
    splash = out / "splash"
    splash.mkdir(parents=True, exist_ok=True)
    dart_src = src_dir / "dart.png"
    anim_src = src_dir / "anim.mp4"
    link_or_copy(dart_src, splash / "dart.png")
    if anim_src.is_file():
        link_or_copy(anim_src, splash / "anim.mp4")
    dart = Image.open(dart_src).convert("RGB")
    make_sys(icon, dart.size).save(splash / "sys.png", optimize=True)


def write_avatars(private_dir: Path, public_dir: Path) -> None:
    """private/avatars/*.png → otter-gametime/data/avatars/*.webp。"""
    src_dir = private_dir / "avatars"
    dst_dir = public_dir / "otter-gametime" / "data" / "avatars"
    if not src_dir.is_dir():
        return
    dst_dir.mkdir(parents=True, exist_ok=True)
    count = 0
    for item in sorted(src_dir.iterdir()):
        if not item.is_file() or not item.name.endswith(".png") or not item.name.startswith("avatar_"):
            continue
        im = Image.open(item).convert("RGBA")
        im.save(dst_dir / f"{item.stem}.webp", "WEBP", quality=90, method=6)
        count += 1
    for item in list(dst_dir.iterdir()):
        if item.name.endswith(".png") or item.name == "ROSTER.md":
            item.unlink()
    if count:
        print(f"avatars ({count}) → otter-gametime/data/avatars/*.webp")


def main(argv: list[str] | None = None) -> None:
    argv = list(sys.argv[1:] if argv is None else argv)
    public_dir = Path(library_public())
    private_dir = Path(library_private())
    brand_masters = private_dir / "brand"

    fam = load_family()
    apps_meta = fam.get("apps") or {}
    colors = app_colors(fam)

    sil_path = brand_masters / "silhouette.png"
    if not sil_path.is_file():
        raise SystemExit(f"缺少家族剪影母版：{sil_path}")
    black = clear_transparent_rgb(square(Image.open(sil_path).convert("RGBA"), 0.02))
    white = clear_transparent_rgb(
        Image.merge(
            "RGBA",
            (
                Image.new("L", black.size, 255),
                Image.new("L", black.size, 255),
                Image.new("L", black.size, 255),
                black.getchannel("A"),
            ),
        )
    )
    write_png(black, public_dir / "common/otter_black.png", 512)
    write_png(white, public_dir / "common/otter_white.png", 512)
    write_png(logo_silhouette_layer(black, 512), public_dir / "common/logo_otter.png")
    print("common/{otter_black,otter_white,logo_otter}.png ok")

    targets = argv or list(apps_meta.keys())
    for app in targets:
        if app not in apps_meta:
            raise SystemExit(f"family.json 未配置 apps.{app}")
        if app not in colors:
            raise SystemExit(f"family.json 缺少 apps.{app}.colors")
        src_dir = brand_masters / app
        icon_src = src_dir / "icon.png"
        dart_src = src_dir / "dart.png"
        if not icon_src.is_file() or not dart_src.is_file():
            if argv:
                raise SystemExit(f"缺少 private/brand/{app}/{{icon.png,dart.png}}")
            print(f"· 跳过 {app}（未发现完整母版 private/brand/{app}/）")
            continue

        out = public_dir / app
        badge = load_app_badge(app, private_brand_dir=brand_masters)
        hero = Image.open(icon_src).convert("RGBA")
        if hero.size != (1024, 1024):
            hero = hero.resize((1024, 1024), Image.LANCZOS)
        hero = ensure_rounded(hero)

        write_png(hero, out / "icon.png")
        write_png(logo_badge_plate(badge, 512, app=app), out / "logo_badge.png", 512)
        write_splash(out, src_dir, hero)
        print(f"{app} ok ← private/brand/{app}/ → {app}/{{icon.png,logo_badge.png,splash/}}")

    write_avatars(private_dir, public_dir)


if __name__ == "__main__":
    main()
