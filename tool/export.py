#!/usr/bin/env python3
"""v2 表情导出：private/expr/source/{still,video} → private/expr/1080 + expr/{still,anim}/{540,270} + expr/manifest.json"""
from __future__ import annotations

import glob
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from paths import kit_root, library_private, library_public  # noqa: E402

PRIVATE = Path(library_private())
PUBLIC = Path(library_public())
RAW_STILL = PRIVATE / "expr" / "source" / "still"
RAW_VIDEO = PRIVATE / "expr" / "source" / "video"
PRIV_1080 = PRIVATE / "expr" / "1080"
PUB_EXPR = PUBLIC / "expr"
KEYS_MD = Path(kit_root()) / "tool" / "expr_keys.md"

SIZES = (1080, 540, 270)
PUBLIC_SIZES = (540, 270)
ANIM_FPS = 12


def _out_path(kind: str, size: int, key: str) -> Path:
    if size == 1080:
        return PRIV_1080 / kind / f"{key}.webp"
    return PUB_EXPR / kind / str(size) / f"{key}.webp"


def despill_white(im: Image.Image) -> Image.Image:
    """去除边缘半透明像素的白色贴纸描边。"""
    arr = np.asarray(im.convert("RGBA")).astype(np.float32)
    rgb = arr[..., :3]
    a = arr[..., 3:4] / 255.0
    whiteish = (rgb.min(2, keepdims=True) > 170) & (
        rgb.max(2, keepdims=True) - rgb.min(2, keepdims=True) < 30
    )
    edge = (a > 0.12) & (a < 0.98)
    mask = edge & whiteish
    safe = np.clip(a, 0.15, 1.0)
    orig = (rgb - (1 - a) * 255.0) / safe
    arr[..., :3] = np.where(mask, orig, rgb).clip(0, 255)
    return Image.fromarray(arr.astype(np.uint8), "RGBA")


def chroma_key(im: Image.Image) -> Image.Image:
    a = np.asarray(im.convert("RGB")).astype(np.int16)
    r, g, b = a[..., 0], a[..., 1], a[..., 2]
    dom = g - np.maximum(r, b)
    lo, hi = 25, 95
    bg = max(
        np.median(c)
        for c in (dom[:12, :12], dom[:12, -12:], dom[-12:, :12], dom[-12:, -12:])
    )
    if 30 < bg < hi:
        lo, hi = bg * 0.2, bg * 0.75
    alpha = np.clip(1 - (dom - lo) / (hi - lo), 0, 1)
    g = np.minimum(g, np.maximum(r, b) + 4)
    rgb = np.dstack([r, g, b]).clip(0, 255).astype(np.uint8)
    am = Image.fromarray((alpha * 255).astype(np.uint8))
    am = am.filter(ImageFilter.MinFilter(3)).filter(ImageFilter.GaussianBlur(0.6))
    am = am.point(lambda v: 0 if v < 8 else (255 if v > 247 else v))
    out = Image.fromarray(rgb).convert("RGBA")
    out.putalpha(am)
    return out


def fresh(dst: Path, src: Path) -> bool:
    return dst.is_file() and dst.stat().st_mtime >= src.stat().st_mtime


def export_still(key: str) -> None:
    src = RAW_STILL / f"{key}.png"
    if not src.is_file():
        return
    dsts = {s: _out_path("still", s, key) for s in SIZES}
    if all(fresh(d, src) for d in dsts.values()):
        return
    im = Image.open(src)
    if im.mode != "RGBA":
        im = chroma_key(im)
    im = despill_white(im)
    for s, d in dsts.items():
        d.parent.mkdir(parents=True, exist_ok=True)
        im.resize((s, s), Image.LANCZOS).save(d, quality=90, method=6)


def export_anim(key: str) -> None:
    src = RAW_VIDEO / f"{key}.mp4"
    if not src.is_file():
        return
    dsts = {s: _out_path("anim", s, key) for s in SIZES}
    if all(fresh(d, src) for d in dsts.values()):
        return
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run(
            [
                "ffmpeg",
                "-y",
                "-loglevel",
                "error",
                "-i",
                str(src),
                "-vf",
                f"fps={ANIM_FPS}",
                f"{tmp}/%03d.png",
            ],
            check=True,
        )
        frames = [
            despill_white(chroma_key(Image.open(f)))
            for f in sorted(glob.glob(f"{tmp}/*.png"))
        ]
    for s, d in dsts.items():
        d.parent.mkdir(parents=True, exist_ok=True)
        x = [f.resize((s, s), Image.LANCZOS) for f in frames]
        x[0].save(
            d,
            save_all=True,
            append_images=x[1:],
            duration=round(1000 / ANIM_FPS),
            loop=0,
            quality=70,
            alpha_quality=50,
            method=4,
            minimize_size=True,
        )


def export_key(k: str) -> str:
    export_still(k)
    export_anim(k)
    return k


def _labels_from_md() -> dict[str, str]:
    names: dict[str, str] = {}
    if not KEYS_MD.is_file():
        return names
    for line in KEYS_MD.read_text(encoding="utf-8").splitlines():
        m = re.match(r"^\|\s*([a-z][a-z0-9_]*)\s*\|\s*([^|]*)\|", line)
        if m and m.group(1) not in ("key", "---"):
            names[m.group(1)] = m.group(2).strip()
    return names


def write_manifest() -> None:
    names = _labels_from_md()
    files: dict[str, dict] = {}
    for kind in ("still", "anim"):
        for size in PUBLIC_SIZES:
            folder = PUB_EXPR / kind / str(size)
            if not folder.is_dir():
                continue
            for path in sorted(folder.glob("*.webp")):
                rel = f"{kind}/{size}/{path.name}"
                data = path.read_bytes()
                key = path.stem
                files[rel] = {
                    "key": key,
                    "zh": names.get(key, ""),
                    "bytes": len(data),
                    "md5": hashlib.md5(data).hexdigest(),
                    "sha256": hashlib.sha256(data).hexdigest(),
                }
    manifest = {
        "version": time.strftime("%Y%m%d%H%M"),
        "fps": ANIM_FPS,
        "sizes": list(PUBLIC_SIZES),
        "publicSizes": list(PUBLIC_SIZES),
        "files": files,
    }
    PUB_EXPR.mkdir(parents=True, exist_ok=True)
    (PUB_EXPR / "manifest.json").write_text(
        json.dumps(manifest, ensure_ascii=False, indent=1) + "\n", encoding="utf-8"
    )


def main() -> None:
    keys = sys.argv[1:] or sorted(p.stem for p in RAW_STILL.glob("*.png"))
    jobs = int(os.environ.get("JOBS", "4"))
    if jobs <= 1:
        for k in keys:
            print("ok", export_key(k), flush=True)
    else:
        from concurrent.futures import ProcessPoolExecutor

        with ProcessPoolExecutor(jobs) as ex:
            for k in ex.map(export_key, keys):
                print("ok", k, flush=True)
    write_manifest()
    print(f"done {len(keys)} keys → private/expr/1080 + expr/{{still,anim}}/{{270,540}}")


if __name__ == "__main__":
    main()
