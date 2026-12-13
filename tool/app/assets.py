#!/usr/bin/env python3
"""声明式 App 素材同步与平台图标本地生成（v2 零硬编码）。

从 otter-library（硬链优先）或 OSS 拉取进包素材，按 `otter.json` 声明执行：
  {
    "id": "otter-git",
    "platforms": ["macos", "windows"],
    "assets": {
      "brand": true,
      "expr": true,
      "common": ["vendors", "flags"],
      "extraTrees": [{"from": "otter-gametime/data/badges", "to": "assets/app/badges"}],
      "tray": true
    }
  }

用法：
  ./tool/otter assets [pull]            # 品牌 + still/270 + common + extraTrees + 平台图标
  ./tool/otter assets pull brand
  ./tool/otter assets pull expr [full]  # 默认仅 still/270；full 仅开发预览拉 anim/270
  ./tool/otter assets check
"""
from __future__ import annotations

import hashlib
import json
import os
import shutil
import sys
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

TOOL_DIR = Path(__file__).resolve().parents[1]
if str(TOOL_DIR) not in sys.path:
    sys.path.insert(0, str(TOOL_DIR))

from fs_util import link_or_copy, load_family, merge_tree_links  # noqa: E402
from paths import library_private, library_public  # noqa: E402

CACHE = Path(os.environ.get("OTTER_CACHE") or Path.home() / ".cache" / "otter-family")

LEGACY_EXPR_DIRS = (
    "still_270",
    "anim_270",
    "still_540",
    "anim_540",
    "still_1080",
    "anim_1080",
)


def local_library() -> Path | None:
    p = Path(library_public())
    if p.is_dir() and ((p / "common").is_dir() or (p / "expr").is_dir()):
        return p
    return None


def _family_data() -> dict:
    return load_family()


def library_base(fam: dict) -> str:
    base = fam.get("library") or fam.get("brand") or "https://otter.oss-cn-beijing.aliyuncs.com/library/"
    return base if base.endswith("/") else base + "/"


def fetch(url: str) -> bytes:
    for i in range(5):
        try:
            with urllib.request.urlopen(url, timeout=120) as r:
                return r.read()
        except OSError:
            if i == 4:
                raise
            time.sleep(3 * (i + 1))
    raise RuntimeError(f"下载失败：{url}")


def md5(path: Path) -> str:
    h = hashlib.md5()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def download_file(url: str, dest: Path, expect_md5: str | None = None) -> None:
    dest.parent.mkdir(parents=True, exist_ok=True)
    cache = CACHE / "library" / hashlib.sha1(url.encode()).hexdigest()[:16]
    cache.parent.mkdir(parents=True, exist_ok=True)
    if expect_md5 and cache.is_file() and md5(cache) == expect_md5:
        link_or_copy(cache, dest)
        return
    data = fetch(url)
    if expect_md5 and hashlib.md5(data).hexdigest() != expect_md5:
        raise SystemExit(f"下载校验失败：{url}")
    tmp = cache.with_suffix(".part")
    tmp.write_bytes(data)
    tmp.replace(cache)
    link_or_copy(cache, dest)


def _read_app_cfg(app_root: Path) -> dict:
    p = app_root / "otter.json"
    if not p.is_file():
        raise SystemExit(f"缺少 otter.json：{p}")
    return json.loads(p.read_text(encoding="utf-8"))


def _assets_cfg(cfg: dict) -> dict:
    raw = cfg.get("assets")
    return raw if isinstance(raw, dict) else {}


def _standard_brand_pairs(app_id: str) -> list[tuple[str, str]]:
    return [
        (f"{app_id}/icon.png", "assets/otter/brand/icon.png"),
        (f"{app_id}/logo_badge.png", "assets/otter/brand/logo_badge.png"),
        ("common/otter_black.png", "assets/otter/brand/otter_black.png"),
        ("common/otter_white.png", "assets/otter/brand/otter_white.png"),
        ("common/logo_otter.png", "assets/otter/brand/logo_otter.png"),
        (f"{app_id}/splash/sys.png", "assets/otter/brand/splash/sys.png"),
        (f"{app_id}/splash/dart.png", "assets/otter/brand/splash/dart.png"),
    ]


def _generate_platform_icons(app_root: Path, app_id: str, cfg: dict, fam_data: dict) -> None:
    from PIL import Image
    import brand_build

    app_meta = (fam_data.get("apps") or {}).get(app_id) or {}
    platforms = cfg.get("platforms") or app_meta.get("platforms") or []
    if not platforms:
        return

    icon_path = app_root / "assets/otter/brand/icon.png"
    local = local_library()
    if local and (local / app_id / "icon.png").is_file():
        icon_path = local / app_id / "icon.png"
    if not icon_path.is_file():
        print(f"  跳过平台图标：缺少 {icon_path}", file=sys.stderr)
        return

    badge_png = app_root / "assets/otter/brand/logo_badge.png"
    if local and (local / app_id / "logo_badge.png").is_file():
        badge_png = local / app_id / "logo_badge.png"

    colors = brand_build.app_colors(fam_data)
    edge_rgb = colors[app_id][0] if app_id in colors else (11, 10, 20)
    priv_brand = Path(library_private()) / "brand"

    hero = Image.open(icon_path).convert("RGBA")
    if hero.size != (1024, 1024):
        hero = hero.resize((1024, 1024), Image.LANCZOS)
    badge = brand_build.load_app_badge(
        app_id,
        private_brand_dir=priv_brand if priv_brand.is_dir() else None,
        logo_badge_path=badge_png if badge_png.is_file() else None,
    )
    include_tray = bool(_assets_cfg(cfg).get("tray", False))

    for plat in platforms:
        if plat == "macos" and (app_root / "macos").is_dir():
            brand_build.generate_macos_icons(app_root, hero, badge)
            print("  平台图标 → macos (AppIcon + MenuBarIcon)")
        elif plat == "windows" and (app_root / "windows").is_dir():
            brand_build.generate_windows_icons(
                app_root, hero, badge, edge_rgb, include_tray=include_tray
            )
            print("  平台图标 → windows" + (" (+ tray_icon.ico)" if include_tray else ""))
        elif plat == "ios" and (app_root / "ios").is_dir():
            brand_build.generate_ios_icons(app_root, hero, edge_rgb)
            print("  平台图标 → ios (AppIcon)")
        elif plat == "android" and (app_root / "android").is_dir():
            brand_build.generate_android_icons(app_root, hero, edge_rgb)
            print("  平台图标 → android (合并写入 res/)")


def expr(app_root: Path, pull: bool, bundle: bool = True) -> bool:
    cfg = _read_app_cfg(app_root)
    acfg = _assets_cfg(cfg)
    if acfg.get("expr") is False:
        return True

    fam = _family_data()["family"]
    dest = app_root / "assets/otter/expr"
    local = local_library()
    prefixes = ["still/270/"] if bundle else ["still/270/", "anim/270/"]
    label = "表情 → assets/otter/expr" + ("（进包 still/270）" if bundle else "（开发预览 still+anim/270）")

    wanted: dict[str, dict] = {}
    if local and (local / "expr").is_dir():
        for pref in prefixes:
            root = local / "expr" / pref.rstrip("/")
            if not root.is_dir():
                continue
            for f in root.glob("*.webp"):
                rel = f"{pref}{f.name}"
                wanted[rel] = {"md5": md5(f), "src": f}
    else:
        remote = fam.get("expr") or f"{library_base(fam)}expr/"
        if not remote.endswith("/"):
            remote += "/"
        man = json.loads(fetch(remote + "manifest.json"))
        for k, meta in (man.get("files") or {}).items():
            if any(k.startswith(p) for p in prefixes):
                wanted[k] = meta

    wrong = [
        n
        for n, m in wanted.items()
        if not (dest / n).is_file() or (m.get("md5") and md5(dest / n) != m["md5"])
    ]
    extra = []
    if dest.is_dir():
        for p in dest.rglob("*.webp"):
            rel = p.relative_to(dest).as_posix()
            if rel not in wanted:
                extra.append(rel)

    if not pull:
        if wrong or extra:
            print(f"{label}：缺或不一致 {len(wrong)}，多余 {len(extra)}；先 assets pull", file=sys.stderr)
            return False
        print(f"{label}：{len(wanted)} 一致")
        return True

    def get(name: str) -> None:
        meta = wanted[name]
        out = dest / name
        if "src" in meta:
            link_or_copy(meta["src"], out)
            return
        remote = fam.get("expr") or f"{library_base(fam)}expr/"
        if not remote.endswith("/"):
            remote += "/"
        download_file(remote + name, out, meta.get("md5"))

    with ThreadPoolExecutor(int(os.environ.get("JOBS", 8))) as pool:
        list(pool.map(get, wrong))
    for name in extra:
        (dest / name).unlink(missing_ok=True)
    for legacy in LEGACY_EXPR_DIRS:
        p = dest / legacy
        if p.is_dir():
            shutil.rmtree(p)
    if bundle:
        anim_dir = dest / "anim"
        if anim_dir.is_dir():
            shutil.rmtree(anim_dir)
            print("  已清工程内 anim/（不进包，运行时从 OSS 按需拉取）")
    print(f"{label}：更新 {len(wrong)}，删多余 {len(extra)}，共 {len(wanted)}")
    return True


def brand(app_root: Path, pull: bool) -> bool:
    cfg = _read_app_cfg(app_root)
    app_id = cfg["id"]
    acfg = _assets_cfg(cfg)
    want_brand = acfg.get("brand", True) is not False
    common_trees: list[str] = list(acfg.get("common") or [])
    extra_trees: list[dict] = list(acfg.get("extraTrees") or [])

    fam_data = _family_data()
    fam = fam_data["family"]
    base_url = library_base(fam)
    local = local_library()
    label = f"品牌与声明素材 → {app_root.name}"

    pairs = _standard_brand_pairs(app_id) if want_brand else []
    missing: list[str] = []
    for src, dst in pairs:
        if not (app_root / dst).is_file():
            missing.append(src)
    for name in common_trees:
        dest = app_root / "assets/otter/common" / name
        if not dest.is_dir() or not any(dest.rglob("*")):
            missing.append(f"common/{name}")
    for entry in extra_trees:
        to_p = app_root / entry["to"]
        if not to_p.exists() or (to_p.is_dir() and not any(to_p.rglob("*"))):
            missing.append(entry["from"])

    if not pull:
        if missing:
            print(f"{label}：缺 {len(missing)} 项（{', '.join(missing[:5])}）；先 assets pull", file=sys.stderr)
            return False
        print(f"{label}：齐全")
        return True

    for src, dst in pairs:
        dest = app_root / dst
        src_local = (local / src) if local else None
        if src_local and src_local.is_file():
            link_or_copy(src_local, dest)
            continue
        try:
            download_file(base_url + src, dest)
        except Exception as e:
            print(f"  跳过 {src}：{e}", file=sys.stderr)

    for name in common_trees:
        src_local = (local / "common" / name) if local else None
        dest = app_root / "assets/otter/common" / name
        if src_local and src_local.is_dir():
            n = merge_tree_links(src_local, dest)
            print(f"  common/{name} → assets/otter/common/{name} ({n} files)")
        else:
            print(f"  ⚠ 本地缺少 common/{name}", file=sys.stderr)

    for entry in extra_trees:
        src_rel = entry["from"].lstrip("/")
        dst_rel = entry["to"].lstrip("/")
        src_local = (local / src_rel) if local else None
        dest = app_root / dst_rel
        if src_local and src_local.is_dir():
            n = merge_tree_links(src_local, dest)
            print(f"  extraTree {src_rel} → {dst_rel} ({n} files)")
        elif src_local and src_local.is_file():
            link_or_copy(src_local, dest)
            print(f"  extraTree {src_rel} → {dst_rel}")
        else:
            print(f"  ⚠ 本地缺少 extraTree {src_rel}", file=sys.stderr)

    if want_brand:
        _generate_platform_icons(app_root, app_id, cfg, fam_data)

    print(f"{label}：已更新")
    return True


def main(argv: list[str]) -> None:
    args = [a for a in argv if not a.startswith("-")]
    pull = True
    if args and args[0] == "check":
        pull = False
        args = args[1:]
    elif args and args[0] == "pull":
        args = args[1:]

    app_root = Path.cwd()
    if args and Path(args[-1]).is_dir() and (Path(args[-1]) / "otter.json").is_file():
        app_root = Path(args[-1]).resolve()
        args = args[:-1]

    mode = args[0] if args else "all"
    want_full = "full" in args
    ok = True
    if mode in ("all", "brand", "bundle"):
        ok = brand(app_root, pull) and ok
    if mode in ("all", "expr", "bundle"):
        ok = expr(app_root, pull, bundle=not want_full) and ok
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main(sys.argv[1:])
