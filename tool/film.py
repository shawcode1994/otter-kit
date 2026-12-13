#!/usr/bin/env python3
"""片子素材拉取与成片入库（v2：硬链优先，输出至 otter-library/<app>/media/）。

  otter film pull <app>     otter-library → otter-films/<app>/shared
  otter film ingest <app>   otter-films/<app>/raw/ → otter-library/<app>/media/
"""
from __future__ import annotations

import json
import shutil
import subprocess
import sys
from pathlib import Path

from fs_util import link_or_copy, merge_tree_links
from paths import code_root, films_root, library_private, library_public, site_static_root


def pull(app: str) -> None:
    public = Path(library_public())
    private = Path(library_private())
    films = Path(films_root()) / app
    dest = films / "shared"
    brand = dest / "brand"
    expr = dest / "expr"
    brand.mkdir(parents=True, exist_ok=True)
    expr.mkdir(parents=True, exist_ok=True)

    # 品牌标准文件（硬链，不复制）
    for src, out_name in (
        (public / app / "icon.png", "icon.png"),
        (public / app / "logo_badge.png", "logo_badge.png"),
        (public / "common" / "otter_black.png", "otter_black.png"),
        (public / "common" / "otter_white.png", "otter_white.png"),
        (public / "common" / "logo_otter.png", "logo_otter.png"),
    ):
        if src.is_file():
            link_or_copy(src, brand / out_name)

    # 表情 270 静帧（硬链）
    still270 = public / "expr" / "still" / "270"
    if still270.is_dir():
        merge_tree_links(still270, expr)

    # gsap
    gsap = Path(site_static_root()) / "shared" / "vendor" / "gsap.min.js"
    if gsap.is_file():
        link_or_copy(gsap, brand / "gsap.min.js")

    # 主立绘：private/ip/main/{full,half}.png
    ip_dir = private / "ip" / "main"
    for kind, out_name in (("full", "ip_full.png"), ("half", "ip_half.png")):
        src = ip_dir / f"{kind}.png"
        if not src.is_file():
            src = private / "ip" / out_name
        if src.is_file():
            link_or_copy(src, brand / out_name)

    icon = brand / "icon.png"
    if icon.is_file():
        link_or_copy(icon, brand / "family.png")

    still_link = dest / "still"
    if still_link.is_symlink() or still_link.exists():
        if still_link.is_dir() and not still_link.is_symlink():
            shutil.rmtree(still_link)
        else:
            still_link.unlink(missing_ok=True)
    still_link.symlink_to("expr")
    print(f"shared ← otter-library public/private ({app}, hardlink)")


def _app_cfg(app: str) -> tuple[Path, dict]:
    root = Path(code_root()) / app
    cfg_path = root / "otter.json"
    if not cfg_path.is_file():
        sys.exit(f"找不到 {cfg_path}")
    cfg = json.loads(cfg_path.read_text(encoding="utf-8"))
    if cfg.get("id") != app:
        sys.exit(f"otter.json id={cfg.get('id')} 与 {app} 不一致")
    return root, cfg


def _resolve_raw(factory: Path, rel: str) -> Path:
    direct = factory / rel
    if direct.is_file():
        return direct
    in_raw = factory / "raw" / rel
    return in_raw if in_raw.is_file() else direct


def ingest(app: str) -> None:
    _, cfg = _app_cfg(app)
    site = cfg.get("site") or {}
    promo = site.get("promo") or {}
    art = site.get("art") or {}
    factory = Path(films_root()) / app
    dest = Path(library_public()) / app / "media"
    dest.mkdir(parents=True, exist_ok=True)

    video_rel = promo.get("video")
    if video_rel:
        video = _resolve_raw(factory, video_rel)
        if not video.is_file():
            sys.exit(f"找不到成片：{video}")
        out_mp4 = dest / "promo.mp4"
        subprocess.run(
            [
                "ffmpeg",
                "-loglevel",
                "error",
                "-y",
                "-i",
                str(video),
                "-vf",
                "scale=in_range=full:out_range=tv,format=yuv420p",
                "-c:v",
                "libx264",
                "-preset",
                "slow",
                "-crf",
                "18",
                "-pix_fmt",
                "yuv420p",
                "-color_range",
                "tv",
                "-c:a",
                "aac",
                "-b:a",
                "192k",
                "-movflags",
                "+faststart",
                str(out_mp4),
            ],
            check=True,
        )
        print(f"media/promo.mp4 ← {video.name}")

    def link_key(key: str, dst_name: str) -> None:
        rel = art.get(key) or promo.get(key)
        if not rel:
            return
        src = _resolve_raw(factory, rel)
        if not src.is_file():
            sys.exit(f"找不到 {key}：{src}")
        link_or_copy(src, dest / dst_name)
        print(f"media/{dst_name} ← {src.name} (hardlink)")

    link_key("poster", "poster.jpg")
    link_key("og", "og.jpg")
    sub = art.get("subtitle") or promo.get("subtitle")
    if sub:
        src = _resolve_raw(factory, sub)
        if src.is_file():
            link_or_copy(src, dest / "promo.zh.vtt")
            print(f"media/promo.zh.vtt ← {src.name} (hardlink)")

    print(f"本地真相 ← {dest}（上云：otter lib publish）")


def main(argv: list[str]) -> None:
    if not argv or argv[0] in ("-h", "--help", "help"):
        print(__doc__)
        sys.exit(0 if argv else 1)
    cmd, *rest = argv
    if cmd == "pull":
        if not rest:
            sys.exit("用法：otter film pull <app>")
        pull(rest[0])
    elif cmd == "ingest":
        if not rest:
            sys.exit("用法：otter film ingest <app>")
        ingest(rest[0])
    else:
        sys.exit(f"未知：film {cmd}（pull|ingest）")


if __name__ == "__main__":
    main(sys.argv[1:])
