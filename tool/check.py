#!/usr/bin/env python3
"""水獭家族 v2 契约检查：表情清单、otter_kit 契约、otter-site 卫生、otter-link 版本对齐、App 仓门禁。

  ./tool/otter check              # 家族级检查（kit + library + site + link-site）
  ./tool/otter check .            # 再查当前 App 仓（otter.json / assets / .gitignore / pubspec / lib）
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

TOOL_DIR = Path(__file__).resolve().parent
if str(TOOL_DIR) not in sys.path:
    sys.path.insert(0, str(TOOL_DIR))

from paths import (  # noqa: E402
    family_json_path,
    kit_root,
    library_private,
    library_public,
    link_site_root,
    site_root,
    site_static_root,
)

KIT = Path(kit_root())
KEYS_MD = KIT / "tool" / "expr_keys.md"
KIT_STORE = KIT / "lib" / "src" / "otter_expr_store.dart"
KIT_SPLASH = KIT / "lib" / "src" / "otter_splash_store.dart"
KIT_FAMILY = KIT / "lib" / "src" / "family_config.dart"

LEGACY_APP_TOKENS = (
    "still_270",
    "anim_270",
    "still_540",
    "anim_540",
    "expr/v3/",
    "config/family.json",
    "assets/brand/",
)
MAX_SITE_FILE_BYTES = 2 * 1024 * 1024


def keys_from_md() -> list[str]:
    text = KEYS_MD.read_text(encoding="utf-8")
    keys: list[str] = []
    for line in text.splitlines():
        m = re.match(r"^\|\s*([a-z][a-z0-9_]*)\s*\|", line)
        if not m:
            continue
        k = m.group(1)
        if k in ("key", "---"):
            continue
        keys.append(k)
    return keys


def count_webp(dir_path: Path) -> int:
    if not dir_path.is_dir():
        return -1
    return sum(1 for p in dir_path.glob("*.webp") if p.is_file())


def fail(msg: str, errors: list[str]) -> None:
    errors.append(msg)
    print(f"✗ {msg}")


def warn(msg: str) -> None:
    print(f"⚠ {msg}")


def ok(msg: str) -> None:
    print(f"✓ {msg}")


def check_kit(errors: list[str]) -> None:
    if KIT_STORE.is_file():
        store = KIT_STORE.read_text(encoding="utf-8")
        if "assets/otter/expr/still/270/" not in store:
            fail("otter_kit OtterExprStore 缺少 assets/otter/expr/still/270/", errors)
        if "anim/${size ?? animSize}/" not in store and "anim/$size/" not in store:
            fail("otter_kit OtterExprStore 缺少 anim/{270|540} 路径", errors)
        for bad in ("still_270", "anim_270", "expr/v3/"):
            if bad in store:
                fail(f"otter_kit OtterExprStore 残留遗留字符串：{bad}", errors)
        ok("otter_kit OtterExprStore v2 契约")
    else:
        fail(f"缺少 {KIT_STORE}", errors)

    if KIT_SPLASH.is_file():
        splash = KIT_SPLASH.read_text(encoding="utf-8")
        if "assets/otter/brand/splash/dart.png" not in splash:
            fail("otter_kit OtterSplashStore 缺少 assets/otter/brand/splash/dart.png", errors)
        if "splash/anim.mp4" not in splash:
            fail("otter_kit OtterSplashStore 缺少 splash/anim.mp4", errors)
        ok("otter_kit OtterSplashStore v2 契约")
    else:
        fail(f"缺少 {KIT_SPLASH}", errors)

    if KIT_FAMILY.is_file():
        fam = KIT_FAMILY.read_text(encoding="utf-8")
        if "library/family.json" not in fam:
            fail("otter_kit FamilyConfig.remotes 缺少 library/family.json", errors)
        if "config/family.json" in fam:
            fail("otter_kit FamilyConfig 残留 config/family.json", errors)
        ok("otter_kit FamilyConfig v2 契约")
    else:
        fail(f"缺少 {KIT_FAMILY}", errors)


def check_library(keys: list[str], errors: list[str]) -> None:
    n = len(keys)
    public = Path(library_public())
    private = Path(library_private())
    if not public.is_dir():
        print("· 跳过本地 otter-library（目录不存在）")
        return

    for kind in ("still", "anim"):
        d = public / "expr" / kind / "270"
        c = count_webp(d)
        if c < 0:
            fail(f"本地 library 缺 expr/{kind}/270", errors)
        elif c != n:
            fail(f"library expr/{kind}/270 有 {c} 张，清单 {n}", errors)
        else:
            ok(f"library expr/{kind}/270 = {c}")

    v2_src = private / "expr" / "source" / "still"
    if v2_src.is_dir():
        pngs = sum(1 for p in v2_src.glob("*.png") if p.is_file())
        if pngs != n:
            fail(f"private/expr/source/still 有 {pngs} 张 png，清单 {n}", errors)
        else:
            ok(f"private/expr/source/still = {pngs}")
    elif (private / "source" / "still").is_dir():
        warn("otter-library 尚未迁移至 v2 目录 private/expr/source/still（当前仍在旧 private/source/still）")


def check_site(errors: list[str]) -> None:
    sroot = Path(site_root())
    static = Path(site_static_root())
    if not sroot.is_dir():
        print("· 跳过 otter-site 检查（未找到目录）")
        return

    if (sroot / ".github" / "workflows" / "pages.yml").exists():
        fail("otter-site 仍存在旧工作流 .github/workflows/pages.yml", errors)
    else:
        ok("otter-site 已移除旧 pages.yml")

    if (sroot / ".github" / "workflows" / "deploy-site.yml").is_file():
        ok("otter-site 存在 deploy-site.yml")
    else:
        fail("otter-site 缺少 .github/workflows/deploy-site.yml", errors)

    if (sroot / "otter-link").exists() or (static / "otter-link").exists():
        fail("otter-site 仍存在多余目录 otter-link/", errors)
    else:
        ok("otter-site 无残留 otter-link/")

    if not static.is_dir():
        fail(f"otter-site 缺少静态目录 {static}", errors)
        return

    oversized: list[str] = []
    forbidden: list[str] = []
    for f in static.rglob("*"):
        if not f.is_file() or f.name == ".DS_Store":
            continue
        rel = f.relative_to(static).as_posix()
        size = f.stat().st_size
        if size > MAX_SITE_FILE_BYTES:
            oversized.append(f"{rel} ({size / 1024 / 1024:.2f} MB)")
        if "demo/assets/otter/" in rel or "media/qa/" in rel or "/qa/" in f"/{rel}":
            forbidden.append(rel)
    if oversized:
        fail("otter-site/site 存在超过 2 MB 文件：\n  - " + "\n  - ".join(oversized[:10]), errors)
    else:
        ok("otter-site/site 无 >2MB 文件")
    if forbidden:
        fail("otter-site/site 存在禁止目录（demo/assets/otter/ 或 media/qa/）：\n  - " + "\n  - ".join(forbidden[:10]), errors)
    else:
        ok("otter-site/site 无 demo/assets/otter/ 与 media/qa/")

    # 检查 otter-link-site/releases.json 与 family.json 版本一致
    fam_path = Path(family_json_path())
    link_rel = Path(link_site_root()) / "releases.json"
    if fam_path.is_file() and link_rel.is_file():
        fam = json.loads(fam_path.read_text(encoding="utf-8"))
        rel_data = json.loads(link_rel.read_text(encoding="utf-8"))
        fam_ver = ((fam.get("apps") or {}).get("otter-link") or {}).get("latest", "")
        rel_ver = rel_data.get("version", "")
        if fam_ver and rel_ver and fam_ver != rel_ver:
            fail(
                f"otter-link 版本不一致：family.json={fam_ver} vs otter-link-site/releases.json={rel_ver}",
                errors,
            )
        else:
            ok(f"otter-link 版本一致 ({fam_ver})")


def check_app(app_root: Path, keys: list[str], errors: list[str]) -> None:
    n = len(keys)
    otter = app_root / "otter.json"
    if not otter.is_file():
        fail(f"{app_root} 不是 App 根（缺少 otter.json）", errors)
        return
    try:
        cfg = json.loads(otter.read_text(encoding="utf-8"))
    except Exception as e:
        fail(f"otter.json 解析失败：{e}", errors)
        return
    app_id = cfg.get("id", "")
    if not app_id:
        fail("otter.json 缺少 id 字段", errors)
    else:
        ok(f"App {app_id} (otter.json 合法)")

    still = app_root / "assets" / "otter" / "expr" / "still" / "270"
    anim = app_root / "assets" / "otter" / "expr" / "anim"
    sc = count_webp(still)
    if sc < 0:
        fail("缺少 assets/otter/expr/still/270（请先执行 ./tool/otter assets）", errors)
    elif sc != n:
        fail(f"App still/270 有 {sc} 张，清单 {n}", errors)
    else:
        ok(f"App still/270 = {sc}")

    if anim.is_dir() and any(anim.rglob("*.webp")):
        fail("App 包内存在 assets/otter/expr/anim/（瘦包禁止内置 anim）", errors)
    else:
        ok("App 无包内 anim/")

    gitignore = app_root / ".gitignore"
    if gitignore.is_file():
        gi_lines = [ln.strip() for ln in gitignore.read_text(encoding="utf-8").splitlines()]
        if "/assets/otter/" in gi_lines or "assets/otter/" in gi_lines:
            ok(".gitignore 已忽略 /assets/otter/")
        else:
            fail(".gitignore 未包含 /assets/otter/", errors)
    else:
        fail("App 缺少 .gitignore", errors)

    pub = app_root / "pubspec.yaml"
    if pub.is_file():
        yaml = pub.read_text(encoding="utf-8")
        m_kit = re.search(r"(?m)^\s*otter_kit:\s*\n((?:[ \t]+.*\n)*)", yaml)
        if m_kit:
            block = m_kit.group(1)
            if re.search(r"(?m)^\s+path:\s*", block):
                fail("pubspec.yaml 中 otter_kit 禁止写死本地 path:（请用 git: + pubspec_overrides.yaml）", errors)
            else:
                ok("pubspec.yaml otter_kit 依赖规范（非硬编码 path:）")

    lib_dir = app_root / "lib"
    if lib_dir.is_dir():
        pat = re.compile("|".join(re.escape(x) for x in LEGACY_APP_TOKENS))
        hits: list[str] = []
        for p in lib_dir.rglob("*.dart"):
            if "assets.gen.dart" in p.name:
                continue
            text = p.read_text(encoding="utf-8", errors="ignore")
            if pat.search(text):
                hits.append(str(p.relative_to(app_root)))
        if hits:
            fail("lib/ 仍含遗留路径字符串：\n  - " + "\n  - ".join(hits[:20]), errors)
        else:
            ok("lib/ 无遗留路径字符串")


def main(argv: list[str]) -> int:
    errors: list[str] = []
    print("==> otter check (v2)")
    if not KEYS_MD.is_file():
        fail(f"缺少 {KEYS_MD}", errors)
        keys: list[str] = []
    else:
        keys = keys_from_md()
        if not keys:
            fail("expr_keys.md 未解析到任何 key", errors)
        else:
            ok(f"expr_keys.md → {len(keys)} keys")

    check_kit(errors)
    check_library(keys, errors)
    check_site(errors)

    if argv:
        app = Path(argv[0]).resolve()
        if app.is_file():
            app = app.parent
        check_app(app, keys, errors)
    elif (Path.cwd() / "otter.json").is_file():
        check_app(Path.cwd().resolve(), keys, errors)

    if errors:
        print(f"\n失败 {len(errors)} 项。")
        return 1
    print("\n全部通过")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
