#!/usr/bin/env python3
"""官网媒体生成与在线试用同步（v2 零硬编码、零大文件落仓）。

- 媒体输出（shots/、promo.mp4、promo.zh.vtt、poster.jpg、og.jpg、build.json）
  一律写本地 `otter-library/<app>/media/`，上云用 `otter lib publish`。
- 在线试用（demo/）同步至 `otter-site/site/<app>/demo/`，并把全部本地素材引用
  重写为 OSS v2 URL，绝不把 `assets/` 大文件带入 `otter-site`。

  ./tool/otter site demo|shots|art|promo|all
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

TOOL_DIR = Path(__file__).resolve().parents[1]
if str(TOOL_DIR) not in sys.path:
    sys.path.insert(0, str(TOOL_DIR))

from fs_util import link_or_copy, load_family  # noqa: E402
from paths import films_root, kit_root, library_public, site_static_root  # noqa: E402

KIT = Path(kit_root())
APP_ROOT = Path.cwd()
CFG = (
    json.loads((APP_ROOT / "otter.json").read_text(encoding="utf-8"))
    if (APP_ROOT / "otter.json").is_file()
    else None
)
if not CFG or "site" not in CFG:
    sys.exit(f"要在 App 根目录执行，且 otter.json 需包含 site 段：{APP_ROOT}")

APP = CFG["id"]
SITE = CFG["site"]
SITE_APP_DIR = Path(site_static_root()) / APP
FACTORY = Path(films_root()) / APP

_FAM = load_family()["family"]
_LIB_BASE = (_FAM.get("library") or _FAM.get("brand") or "https://otter.oss-cn-beijing.aliyuncs.com/library/").rstrip("/") + "/"
EXPR_URL = (_FAM.get("expr") or f"{_LIB_BASE}expr/").rstrip("/") + "/"
COMMON_URL = (_FAM.get("common") or f"{_LIB_BASE}common/").rstrip("/") + "/"
APP_BASE_URL = f"{_LIB_BASE}{APP}/"
APP_MEDIA_URL = (_FAM.get("media") or f"{_LIB_BASE}{{app}}/media/").replace("{app}", APP).rstrip("/") + "/"
APP_DATA_URL = (_FAM.get("data") or f"{_LIB_BASE}{{app}}/data/").replace("{app}", APP).rstrip("/") + "/"

_ver_m = re.search(
    r"^version:\s*([0-9.]+)(?:\+(\d+))?",
    (APP_ROOT / "pubspec.yaml").read_text(encoding="utf-8"),
    re.M,
)
VER = _ver_m.group(1) + (f"+{_ver_m.group(2)}" if _ver_m and _ver_m.group(2) else "") if _ver_m else "0.0.0"
MOCKUP = APP_ROOT / SITE["mockup"]

if not (SITE_APP_DIR / "index.html").is_file():
    sys.exit(f"找不到官网目录：{SITE_APP_DIR}")


def local_media_root() -> Path:
    return Path(library_public()) / APP / "media"


def run(*cmd) -> None:
    subprocess.run([str(c) for c in cmd], check=True)


def mirror_local(stage: str | Path) -> None:
    dest = local_media_root()
    dest.mkdir(parents=True, exist_ok=True)
    for src in Path(stage).rglob("*"):
        if not src.is_file() or src.name.startswith("."):
            continue
        rel = src.relative_to(stage)
        out = dest / rel
        out.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, out)
    print(f"本地真相 ← {dest}（上云：otter lib publish）")


def commit(stage: str | Path, part: str, *extra: str) -> None:
    run(sys.executable, KIT / "tool/site/stamp.py", APP, part, APP_ROOT, stage, *extra)
    mirror_local(stage)


def dir_size(path: Path) -> str:
    return subprocess.run(["du", "-sh", str(path)], capture_output=True, text=True).stdout.split()[0]


def _rewrite_demo_refs(text: str) -> str:
    """将原型内的本地 assets 路径统一重写为 OSS v2 URL。"""
    # 1. 表情包
    text = re.sub(r"(?:(?:\.\./)+)?assets/otter/expr/", EXPR_URL, text)
    # 2. 启动图
    text = re.sub(r"(?:(?:\.\./)+)?assets/otter/brand/splash/", f"{APP_BASE_URL}splash/", text)
    # 3. 公共品牌剪影
    text = re.sub(
        r"(?:(?:\.\./)+)?assets/otter/brand/(otter_black\.png|otter_white\.png|logo_otter\.png)",
        rf"{COMMON_URL}\1",
        text,
    )
    # 4. App 品牌图标与角标
    text = re.sub(
        r"(?:(?:\.\./)+)?assets/otter/brand/(icon\.png|logo_badge\.png)",
        rf"{APP_BASE_URL}\1",
        text,
    )
    # 5. 公共树（vendors / flags 等）
    text = re.sub(r"(?:(?:\.\./)+)?assets/otter/common/", COMMON_URL, text)
    # 6. App 业务数据与美术资源（assets/app/ → library/<app>/data/）
    text = re.sub(r"(?:(?:\.\./)+)?assets/app/", APP_DATA_URL, text)
    # 7. 本地 gsap 引用统一切至官网 shared/vendor
    text = re.sub(r"(?:(?:\.\./)+)?assets/gsap\.min\.js", "../../shared/vendor/gsap.min.js", text)
    # 8. 版本缓存戳
    text = re.sub(r'\?v=[0-9.+]+"', f'?v={VER}"', text)
    return text


def demo() -> None:
    dst = SITE_APP_DIR / "demo"
    shutil.rmtree(dst, ignore_errors=True)
    shutil.copytree(
        MOCKUP,
        dst,
        ignore=shutil.ignore_patterns("*.md", ".*", "assets", "tools"),
    )
    for f in sorted(dst.rglob("*")):
        if not f.is_file() or f.suffix not in (".html", ".js", ".css"):
            continue
        text = f.read_text(encoding="utf-8")
        new = _rewrite_demo_refs(text)
        if new != text:
            f.write_text(new, encoding="utf-8")

    # 校验无残留本地 assets 引用或非法 ../ 引用（仅允许 ../../shared/vendor/）
    bad: list[str] = []
    for f in sorted(dst.rglob("*")):
        if not f.is_file() or f.suffix not in (".html", ".js", ".css"):
            continue
        content = f.read_text(encoding="utf-8")
        for m in re.findall(r"assets/otter/[^\s\"'()]+|assets/app/[^\s\"'()]+", content):
            bad.append(f"{f.relative_to(dst)}: {m}")
        for m in re.findall(r"\.\./\S{0,50}", content):
            if "../../shared/vendor/" in m:
                continue
            bad.append(f"{f.relative_to(dst)}: {m}")
    if bad:
        sys.exit("在线试用仍残留本地资源路径：\n  " + "\n  ".join(bad[:30]))

    print(f"在线试用：{dst}（{dir_size(dst)}），媒体走 OSS v2")
    with tempfile.TemporaryDirectory() as stage:
        (Path(stage) / "demo").mkdir()
        commit(stage, "demo")


def shots() -> None:
    run(sys.executable, KIT / "tool/app/assets.py", "pull", APP_ROOT)
    with tempfile.TemporaryDirectory() as stage:
        run(
            "node",
            KIT / "tool/site/shots.mjs",
            MOCKUP / "index.html",
            APP_ROOT / SITE["shots"],
            Path(stage) / "shots",
        )
        commit(stage, "shots")


def _factory_file(key: str) -> Path | None:
    art_cfg = SITE.get("art") or {}
    promo_cfg = SITE.get("promo") or {}
    rel = art_cfg.get(key) or promo_cfg.get(key)
    if not rel:
        return None
    cand = FACTORY / rel
    if cand.is_file():
        return cand
    raw_cand = FACTORY / "raw" / rel
    return raw_cand if raw_cand.is_file() else cand


def art() -> None:
    og, poster, subtitle = _factory_file("og"), _factory_file("poster"), _factory_file("subtitle")
    missing = [n for n, p in (("og", og), ("poster", poster), ("subtitle", subtitle)) if not p or not p.is_file()]
    if missing:
        sys.exit(f"找不到素材（otter.json site.art / site.promo）：{', '.join(missing)}")
    with tempfile.TemporaryDirectory() as stage:
        link_or_copy(og, Path(stage) / "og.jpg")
        link_or_copy(poster, Path(stage) / "poster.jpg")
        link_or_copy(subtitle, Path(stage) / "promo.zh.vtt")
        print(f"素材图与字幕：{og.name} / {poster.name} / {subtitle.name} → otter-library/{APP}/media/")
        commit(stage, "art")


def promo(video: str | None = None, subtitle: str | None = None, poster: str | None = None) -> None:
    dflt = SITE.get("promo") or {}
    pick = lambda arg, key: Path(arg) if arg else _factory_file(key)
    v_path = pick(video, "video")
    if not v_path or not v_path.is_file():
        sys.exit(f"找不到成片：{v_path or '（otter.json 没配 site.promo.video）'}")
    with tempfile.TemporaryDirectory() as stage:
        run(
            "ffmpeg",
            "-loglevel",
            "error",
            "-y",
            "-i",
            v_path,
            "-c:v",
            "libx264",
            "-preset",
            "slow",
            "-crf",
            "18",
            "-pix_fmt",
            "yuv420p",
            "-c:a",
            "aac",
            "-b:a",
            "192k",
            "-movflags",
            "+faststart",
            Path(stage) / "promo.mp4",
        )
        commit(stage, "promo", f"source={v_path.name}")
    if subtitle or poster or dflt:
        art()


def main(argv: list[str]) -> None:
    cmd = argv[0] if argv else ""
    if cmd == "demo":
        demo()
    elif cmd == "shots":
        shots()
    elif cmd == "art":
        art()
    elif cmd == "promo":
        promo(*argv[1:4])
    elif cmd == "all":
        demo()
        shots()
        art()
        v_path = _factory_file("video")
        if v_path and v_path.is_file():
            promo()
        else:
            print("没有默认宣传片，跳过 promo")
    else:
        print(__doc__)
        sys.exit(1)


if __name__ == "__main__":
    main(sys.argv[1:])
