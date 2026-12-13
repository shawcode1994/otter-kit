#!/usr/bin/env python3
"""将 otter-site/site/ 与 family.json 同步至阿里云 OSS 官网桶 ottersite（v2）。

同时把 family.json 同步一份至 oss://otter/library/family.json，确保双源严格一致。

  python3 tool/sync_site.py [--dry] [--full] [--delete-stale]
"""
from __future__ import annotations

import argparse
import hashlib
import mimetypes
import os
import sys
from pathlib import Path

TOOL_DIR = Path(__file__).resolve().parent
if str(TOOL_DIR) not in sys.path:
    sys.path.insert(0, str(TOOL_DIR))

import oss_store  # noqa: E402
from fs_util import load_family  # noqa: E402
from paths import family_json_path, site_root, site_static_root  # noqa: E402

SITE_BUCKET = "ottersite"
SITE_URL = "https://otter.appshaw.cn/"
MAX_FILE_BYTES = 2 * 1024 * 1024  # 2 MB 安全门禁
SKIP_NAMES = {".DS_Store", ".git", ".gitignore", "__pycache__"}
SKIP_DIR_PARTS = {"node_modules", "__pycache__", ".git"}
FORBIDDEN_PATH_TOKENS = ("/qa/", "/media/", "demo/assets/otter/expr/", "demo/assets/")


def deployable_apps(fam: dict) -> list[str]:
    """根据 family.json 动态发现部署到主站桶的 App 目录。"""
    out: list[str] = []
    for app_id, meta in (fam.get("apps") or {}).items():
        if not isinstance(meta, dict):
            continue
        flag = meta.get("deploySite")
        if flag is False:
            continue
        if flag is True or str(meta.get("site") or "").startswith(SITE_URL):
            out.append(app_id)
    return out


def iter_files() -> list[tuple[str, Path]]:
    repo_root = Path(site_root())
    static_root = Path(site_static_root())
    fam_path = Path(family_json_path())
    if not fam_path.is_file():
        raise SystemExit(f"缺少 {fam_path}")
    if not static_root.is_dir():
        raise SystemExit(f"缺少静态站点目录：{static_root}")

    fam = load_family(fam_path)
    apps = deployable_apps(fam)
    out: list[tuple[str, Path]] = [("family.json", fam_path)]

    tops = ["index.html", "shared", *apps]
    for top in tops:
        p = static_root / top
        if not p.exists():
            continue
        if p.is_file():
            out.append((top, p))
            continue
        for f in sorted(p.rglob("*")):
            if not f.is_file():
                continue
            if f.name in SKIP_NAMES or f.name.startswith("."):
                continue
            rel_parts = f.relative_to(static_root).parts
            if any(part in SKIP_DIR_PARTS for part in rel_parts):
                continue
            out.append((f.relative_to(static_root).as_posix(), f))

    # 去重并按 key 排序
    seen: dict[str, Path] = {}
    for k, p in out:
        seen[k] = p
    return sorted(seen.items())


def enforce_gates(files: list[tuple[str, Path]]) -> None:
    """上传前安全门禁：单文件 ≤ 2 MB，且禁止 /qa/、/media/、demo/assets/。"""
    violations: list[str] = []
    for key, path in files:
        size = path.stat().st_size
        if size > MAX_FILE_BYTES:
            violations.append(f"超大文件 (>2MB): {key} ({size / 1024 / 1024:.2f} MB)")
        probe = f"/{key}"
        for tok in FORBIDDEN_PATH_TOKENS:
            if tok in probe:
                violations.append(f"非法路径段 ({tok}): {key}")
                break
    if violations:
        raise SystemExit("sync_site 安全门禁未通过：\n  - " + "\n  - ".join(violations))


def site_bucket():
    c = oss_store._cfg()
    name = os.environ.get("OSS_SITE_BUCKET") or c.get("site_bucket") or SITE_BUCKET
    return oss_store.bucket(name_override=name)


def content_type(key: str) -> str:
    mimetypes.add_type("application/javascript", ".js")
    mimetypes.add_type("text/css", ".css")
    mimetypes.add_type("image/svg+xml", ".svg")
    mimetypes.add_type("image/webp", ".webp")
    mimetypes.add_type("text/vtt", ".vtt")
    return mimetypes.guess_type(key)[0] or "application/octet-stream"


def cache_for(key: str) -> str:
    if key.endswith((".html", ".json")):
        return "public, max-age=60"
    if key.endswith((".js", ".css")):
        return "public, max-age=600"
    return "public, max-age=86400"


def upload(*, dry: bool, full: bool = False, delete_stale: bool = False) -> int:
    files = iter_files()
    enforce_gates(files)
    total_bytes = sum(p.stat().st_size for _, p in files)

    if dry:
        for key, path in files:
            print(f"{key}\t{path.stat().st_size}")
        print(
            f"# {len(files)} files ({total_bytes / 1024:.1f} KB, 0 >2MB) → oss://{SITE_BUCKET}/"
            + (" [--delete-stale]" if delete_stale else "")
        )
        print("# 正式上传时还会同步 family.json → oss://otter/library/family.json")
        return 0

    import oss2

    bkt = site_bucket()
    remote_etags: dict[str, str] = {}
    for obj in oss2.ObjectIterator(bkt):
        if not obj.key.endswith("/"):
            remote_etags[obj.key] = (obj.etag or "").strip('"').lower()

    wanted = {k for k, _ in files}
    uploaded = 0
    skipped = 0
    for key, path in files:
        data = path.read_bytes()
        md5 = hashlib.md5(data).hexdigest().lower()
        if not full and remote_etags.get(key) == md5:
            skipped += 1
            continue
        headers = {
            "Content-Type": content_type(key),
            "x-oss-object-acl": "public-read",
            "Cache-Control": cache_for(key),
        }
        bkt.put_object(key, data, headers=headers)
        uploaded += 1
        print(f"put {key}")

    stale = sorted(k for k in remote_etags if k not in wanted)
    deleted = 0
    if delete_stale and stale:
        for k in stale:
            bkt.delete_object(k)
            deleted += 1
            print(f"del {k}")

    # 同步 family.json 到资源桶 oss://otter/library/family.json
    lib_bkt = oss_store.bucket()
    fam_bytes = Path(family_json_path()).read_bytes()
    oss_store.put_bytes(lib_bkt, "library/family.json", fam_bytes, public=True, cache="no-cache")
    print("put oss://otter/library/family.json")

    print(
        f"# uploaded {uploaded} (skipped {skipped}, deleted {deleted}, stale_left {0 if delete_stale else len(stale)})"
        f" → oss://{bkt.bucket_name}/"
    )
    print(f"# site {SITE_URL}")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--dry", "--dry-run", dest="dry", action="store_true", help="仅检查门禁并列出上传清单")
    ap.add_argument("--full", action="store_true", help="强制全量覆盖上传")
    ap.add_argument("--delete-stale", action="store_true", help="删除官网桶中的孤儿对象")
    args = ap.parse_args()
    return upload(dry=args.dry, full=args.full, delete_stale=args.delete_stale)


if __name__ == "__main__":
    sys.exit(main())
