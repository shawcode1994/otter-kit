"""文件系统与 family.json 公共辅助函数（硬链优先、无重复副本）。"""
from __future__ import annotations

import json
import os
import shutil
from datetime import datetime, timezone
from pathlib import Path

from paths import family_json_path


def link_or_copy(src: str | os.PathLike[str], dst: str | os.PathLike[str]) -> None:
    """优先硬链（同内容不占双份磁盘）；跨卷失败时回退 copy2。"""
    src_s = os.fspath(src)
    dst_s = os.fspath(dst)
    if os.path.abspath(src_s) == os.path.abspath(dst_s):
        return
    parent = os.path.dirname(dst_s)
    if parent:
        os.makedirs(parent, exist_ok=True)
    if os.path.lexists(dst_s):
        if not os.path.islink(dst_s) and os.path.exists(src_s):
            try:
                if os.path.samefile(src_s, dst_s):
                    return
            except OSError:
                pass
        os.unlink(dst_s)
    try:
        os.link(src_s, dst_s)
    except OSError:
        shutil.copy2(src_s, dst_s)


def merge_tree_links(src: str | os.PathLike[str], dst: str | os.PathLike[str]) -> int:
    """合并同步目录树（不 rmtree 目标目录），逐文件 link_or_copy。"""
    src_p = Path(src)
    dst_p = Path(dst)
    if not src_p.is_dir():
        return 0
    dst_p.mkdir(parents=True, exist_ok=True)
    count = 0
    for item in sorted(src_p.rglob("*")):
        if not item.is_file():
            continue
        if item.name == ".DS_Store" or item.name.startswith("."):
            continue
        rel = item.relative_to(src_p)
        link_or_copy(item, dst_p / rel)
        count += 1
    return count


def load_family(path: str | os.PathLike[str] | None = None) -> dict:
    target = Path(path) if path is not None else Path(family_json_path())
    return json.loads(target.read_text(encoding="utf-8"))


def save_family(data: dict, path: str | os.PathLike[str] | None = None) -> None:
    target = Path(path) if path is not None else Path(family_json_path())
    data["updated"] = datetime.now(timezone.utc).strftime("%Y-%m-%d")
    target.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
