#!/usr/bin/env python3
"""OSS 唯一根 library/；本地 otter-library 与之严格扁平同构（v2 零遗留，无 catalog/、无 latest/）。

  otter-library/{common,expr,otter-*}/  ↔  library/{same}/
  otter-library/private/                ↔  library/private/

家族资源世代：
  libraryVersion  — 家族主版本（--version 对齐）
  libraryBuild    — 仅 OSS 素材树世代（--bump 递增）

  ./tool/otter lib publish [--dry-run] [--bump] [--version X.Y.Z] [--delete-stale]
  ./tool/otter lib pull [--keep VER]
"""
from __future__ import annotations

import hashlib
import json
import os
import sys
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
from typing import Iterable

import oss_store
from fs_util import load_family, save_family
from paths import (
    PUBLIC_TOPS,
    family_json_path,
    library_private,
    library_public,
    library_root,
)

FAMILY_JSON = family_json_path()
LIB = library_root()
PUBLIC = library_public()
PRIVATE = library_private()
BUCKET_BASE = oss_store.BUCKET_BASE
SKIP = {".DS_Store", "__pycache__"}
SKIP_DIRS = {
    "__pycache__",
    "_keep",
    "_refs",
    "_review",
    "qa",
    "private",
}

PUBLIC_TOP = set(PUBLIC_TOPS)
PRIVATE_TOP = {"brand", "ip", "avatars", "expr", "archive"}
PUBLIC_EXPR_SIZES = {"270", "540"}

PRIVATE_PREFIX = "library/private/"
KEEP_PREFIX = "library/keep/"
RELEASE_PREFIX = "library/release/"
LEGACY_PREFIXES = ("library/latest/", "library/catalog/")


def client_env():
    return oss_store.bucket(), {"OSS_BUCKET": "otter"}


def sha256_file(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for c in iter(lambda: f.read(1 << 20), b""):
            h.update(c)
    return h.hexdigest()


def put_object(client, bucket, key: str, data: bytes, *, public: bool, cache: str | None = None):
    oss_store.put_bytes(client, key, data, public=public, cache=cache)


def list_keys(client, bucket, prefix: str) -> list[str]:
    return oss_store.list_keys(client, prefix)


def is_public_expr_delivery(rel: str) -> bool:
    if rel == "expr/manifest.json":
        return True
    parts = rel.split("/")
    return (
        len(parts) >= 4
        and parts[0] == "expr"
        and parts[1] in ("still", "anim")
        and parts[2] in PUBLIC_EXPR_SIZES
    )


def walk_truth() -> Iterable[tuple[str, str, bool, str]]:
    """遍历本地 otter-library 公开顶栏与 private/。"""
    for top in sorted(PUBLIC_TOP):
        base = f"{PUBLIC}/{top}"
        if not os.path.isdir(base):
            continue
        for d, dirs, files in os.walk(base):
            dirs[:] = [
                x
                for x in dirs
                if x not in SKIP and x not in SKIP_DIRS and not os.path.islink(f"{d}/{x}")
            ]
            for name in files:
                if name in SKIP or name.startswith("."):
                    continue
                path = f"{d}/{name}"
                if os.path.islink(path):
                    continue
                under = os.path.relpath(path, base).replace("\\", "/")
                rel = f"{top}/{under}" if under != "." else top
                yield rel, path, True, "public"
    if os.path.isdir(PRIVATE):
        for d, dirs, files in os.walk(PRIVATE):
            dirs[:] = [
                x
                for x in dirs
                if x not in SKIP and x not in SKIP_DIRS and not os.path.islink(f"{d}/{x}")
            ]
            for name in files:
                if name in SKIP or name.startswith("."):
                    continue
                path = f"{d}/{name}"
                if os.path.islink(path):
                    continue
                rel = os.path.relpath(path, PRIVATE).replace("\\", "/")
                yield rel, path, False, "private"


def library_id(version: str, build: str | int | None) -> str:
    b = "" if build is None else str(build).strip()
    return f"{version}+{b}" if b else version


def parse_library_id(raw: str) -> tuple[str, str]:
    s = (raw or "").strip().lstrip("v")
    if "+" in s:
        ver, _, b = s.partition("+")
        return ver, b
    return s, ""


def bump_library_build(build: str | int | None) -> str:
    try:
        return str(int(str(build or "0").strip() or "0") + 1)
    except ValueError:
        return "1"


def load_current_json(client, bucket=None) -> dict | None:
    try:
        return json.loads(oss_store.get_bytes(client, "library/current.json"))
    except Exception:
        return None


def remote_index(client, bucket=None) -> dict[str, str]:
    out: dict[str, str] = {}
    for top in sorted(PUBLIC_TOP):
        for k in list_keys(client, bucket, f"library/{top}/"):
            out[k] = k
    for k in list_keys(client, bucket, PRIVATE_PREFIX):
        out[k] = k
    for legacy in LEGACY_PREFIXES:
        for k in list_keys(client, bucket, legacy):
            out[k] = k
    return out


def load_prev_files(client, bucket=None) -> dict[str, str]:
    cur = load_current_json(client, bucket) or {}
    out: dict[str, str] = {}
    for rel, meta in (cur.get("files") or {}).items():
        out[rel] = meta.get("sha256") if isinstance(meta, dict) else (meta or "")
    return out


def parse_publish_argv(argv: list[str]):
    dry = "--dry-run" in argv or "--dry" in argv
    bump = "--bump" in argv
    delete_stale = "--delete-stale" in argv
    keep_all = "--keep-all" in argv
    keep_none = "--keep-none" in argv
    notes, version, build, keeps = "", None, None, []
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--notes" and i + 1 < len(argv):
            notes, i = argv[i + 1], i + 2
            continue
        if a == "--version" and i + 1 < len(argv):
            raw = argv[i + 1].lstrip("v")
            ver, b = parse_library_id(raw)
            version = ver
            if b:
                build = b
            i += 2
            continue
        if a == "--build" and i + 1 < len(argv):
            build, i = argv[i + 1].lstrip("+"), i + 2
            continue
        if a == "--keep" and i + 1 < len(argv):
            keeps.append(argv[i + 1].lstrip("/"))
            i += 2
            continue
        i += 1
    return dry, bump, delete_stale, notes, version, build, keep_all, keep_none, keeps


def ask_keep(candidates: list[tuple[str, str]]) -> list[str]:
    if not candidates:
        return []
    if not sys.stdin.isatty():
        sys.exit("需确认 keep：传 --keep PATH / --keep-all / --keep-none")
    print("\n相对上一版公开树，保留到 keep/ 的有哪些？")
    for i, (rel, kind) in enumerate(candidates, 1):
        print(f"  [{i}] [{kind}] {rel}")
    raw = input("> ").strip().lower()
    if not raw or raw in ("none", "n", "0"):
        return []
    if raw in ("all", "a", "*"):
        return [rel for rel, _ in candidates]
    chosen = []
    for p in [x.strip() for x in raw.replace("，", ",").split(",") if x.strip()]:
        if p.isdigit() and 1 <= int(p) <= len(candidates):
            chosen.append(candidates[int(p) - 1][0])
        else:
            chosen.append(p.lstrip("/"))
    return chosen


def apply_family_urls(fam: dict, version: str, build: str) -> None:
    base = f"{BUCKET_BASE}/library/"
    site = "https://otter.appshaw.cn"
    fam["family"]["libraryVersion"] = version
    fam["family"]["libraryBuild"] = str(build)
    fam["family"]["library"] = base
    fam["family"]["brand"] = base
    fam["family"]["common"] = f"{base}common/"
    fam["family"]["expr"] = f"{base}expr/"
    fam["family"]["media"] = f"{base}{{app}}/media/"
    fam["family"]["data"] = f"{base}{{app}}/data/"
    fam["family"]["site"] = f"{site}/"
    fam["family"]["members"] = f"{site}/?from={{from}}#members"
    for dead in ("shots", "badges", "platform", "libraryManifest"):
        fam["family"].pop(dead, None)
    fam["family"]["config"] = [
        f"{BUCKET_BASE}/library/family.json",
        f"{site}/family.json",
    ]
    fam["family"]["releases"] = {
        "cn": f"{BUCKET_BASE}/library/release/{{app}}/v{{version}}/{{file}}",
        "global": "https://github.com/shawcode1994/otter-family-site/releases/download/{app}-v{version}/{file}",
        "page": "https://github.com/shawcode1994/otter-family-site/releases/tag/{app}-v{version}",
    }
    for app, meta in fam["apps"].items():
        meta["icon"] = f"{base}{app}/icon.png"


def resolve_library_generation(
    fam: dict, *, bump: bool, version: str | None, build: str | None
) -> tuple[str, str, str, str]:
    old_ver = fam["family"].get("libraryVersion") or "0.0.0"
    old_build = str(fam["family"].get("libraryBuild") or "").strip()
    old_id = library_id(old_ver, old_build) if old_build else old_ver

    new_ver = version or old_ver
    version_changed = bool(version) and version != old_ver

    if build is not None:
        new_build = str(build).strip()
    elif bump and version_changed:
        new_build = "1"
    elif bump:
        new_build = bump_library_build(old_build or "0")
    elif version_changed:
        new_build = "1"
    else:
        new_build = old_build or "0"

    return new_ver, new_build, old_id, library_id(new_ver, new_build)


def library_publish(argv: list[str]) -> None:
    dry, bump, delete_stale, notes, version, build, keep_all, keep_none, keeps = parse_publish_argv(argv)
    fam = load_family(FAMILY_JSON)
    version, build, old_id, new_id = resolve_library_generation(
        fam, bump=bump, version=version, build=build
    )
    if not os.path.isdir(LIB):
        sys.exit(f"缺少 {LIB}")

    client, env = client_env()
    bucket = env.get("OSS_BUCKET", "otter")
    print(
        f"==> publish library {new_id}  (libraryVersion={version}；"
        f"libraryBuild={build} 仅 OSS)  lib={LIB}"
    )

    uploads: dict[str, tuple[str, bool]] = {}
    files_meta: dict[str, dict] = {}
    shas: dict[str, str] = {}

    for rel, path, _is_pub_top, zone in walk_truth():
        sha = sha256_file(path)
        shas[path] = sha
        if zone == "private":
            key = f"{PRIVATE_PREFIX}{rel}"
            uploads[key] = (path, False)
            files_meta[f"private/{rel}"] = {"sha256": sha, "bytes": os.path.getsize(path), "zone": "private"}
        else:
            key = f"library/{rel}"
            uploads[key] = (path, True)
            files_meta[rel] = {"sha256": sha, "bytes": os.path.getsize(path), "zone": "public"}

    prev = load_prev_files(client, bucket)
    remote = remote_index(client, bucket)

    public_rels = {
        key[len("library/"):]: shas[path]
        for key, (path, pub) in uploads.items()
        if pub
    }

    candidates = []
    for rel, old_sha in sorted(prev.items()):
        if rel.startswith("private/"):
            continue
        top = rel.split("/", 1)[0]
        if top not in PUBLIC_TOP and not is_public_expr_delivery(rel):
            continue
        if rel not in public_rels:
            candidates.append((rel, "removed"))
        elif old_sha and public_rels.get(rel) and old_sha != public_rels[rel]:
            candidates.append((rel, "changed"))

    if keep_none:
        keep_rels = []
    elif keep_all:
        keep_rels = [r for r, _ in candidates]
    elif keeps:
        keep_rels = list(keeps)
    elif dry:
        keep_rels = []
        for rel, kind in candidates:
            print(f"  keep候选 [{kind}] {rel}")
    elif candidates:
        keep_rels = ask_keep(candidates)
    else:
        keep_rels = []

    todo = []
    for key, (path, pub) in uploads.items():
        rel_key = f"private/{key[len(PRIVATE_PREFIX):]}" if not pub else key[len("library/"):]
        prev_sha = prev.get(rel_key)
        if prev_sha == shas[path] and key in remote:
            continue
        todo.append((key, path, pub))

    wanted = set(uploads.keys())
    extras = sorted(k for k in remote.keys() if k not in wanted)

    print(
        f"  对象 {len(uploads)}，上传 {len(todo)}，过期 {len(extras)}"
        + ("（将删除）" if delete_stale else "（传 --delete-stale 可清理）")
        + f"，keep {len(keep_rels)}"
    )
    if dry:
        for key, _, pub in todo[:50]:
            print(f"  + {'pub' if pub else 'priv'} {key}")
        if delete_stale:
            for k in extras[:50]:
                print(f"  - stale {k}")
        return

    for rel in keep_rels:
        src = f"library/{rel}"
        try:
            data = oss_store.get_bytes(client, src)
            put_object(client, bucket, f"{KEEP_PREFIX}v{old_id}/{rel}", data, public=True)
        except Exception as e:
            print(f"  ! keep 失败 {rel}: {e}")

    def up(item):
        key, path, pub = item
        put_object(client, bucket, key, open(path, "rb").read(), public=pub)

    with ThreadPoolExecutor(int(os.environ.get("JOBS", 8))) as pool:
        list(pool.map(up, todo))
    if delete_stale and extras:
        with ThreadPoolExecutor(16) as pool:
            list(pool.map(lambda k: oss_store.delete(client, k), extras))
        print(f"  已删除过期对象 {len(extras)} 个")

    cur_meta = load_current_json(client, bucket) or {}
    keep_list = list(dict.fromkeys(list(cur_meta.get("keep") or []) + ([old_id] if keep_rels else [])))
    current = {
        "schema": 8,
        "version": version,
        "build": build,
        "id": new_id,
        "parent": old_id if old_id != new_id else cur_meta.get("parent"),
        "publishedAt": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "notes": notes,
        "public": f"{BUCKET_BASE}/library/",
        "private": f"{BUCKET_BASE}/library/private/",
        "keep": keep_list,
        "files": files_meta,
    }
    put_object(
        client,
        bucket,
        "library/current.json",
        json.dumps(current, ensure_ascii=False, indent=2).encode(),
        public=True,
        cache="no-cache",
    )

    manifest_path = f"{PUBLIC}/expr/manifest.json"
    if os.path.isfile(manifest_path):
        try:
            full = json.loads(open(manifest_path, encoding="utf-8").read())
            files = {
                k: v
                for k, v in (full.get("files") or {}).items()
                if "/270/" in k or "/540/" in k
            }
            slim = {**full, "files": files, "publicSizes": [270, 540]}
            put_object(
                client,
                bucket,
                "library/expr/manifest.json",
                json.dumps(slim, ensure_ascii=False, indent=1).encode(),
                public=True,
                cache="no-cache",
            )
        except Exception as e:
            print(f"  ! slim expr manifest: {e}")

    apply_family_urls(fam, version, build)
    save_family(fam, FAMILY_JSON)
    put_object(
        client,
        bucket,
        "library/family.json",
        open(FAMILY_JSON, "rb").read(),
        public=True,
        cache="no-cache",
    )
    print(f"已发布 library {new_id}")


def library_pull(argv: list[str]) -> None:
    client, _env = client_env()
    keep_ver = None
    i = 0
    while i < len(argv):
        if argv[i] == "--keep" and i + 1 < len(argv):
            keep_ver, i = argv[i + 1].lstrip("v"), i + 2
            continue
        i += 1
    if keep_ver:
        prefix = f"{KEEP_PREFIX}v{keep_ver}/"
        dest = f"{LIB}/_keep/v{keep_ver}"
        keys = list_keys(client, None, prefix)

        def get_keep(item):
            key, path = item
            os.makedirs(os.path.dirname(path), exist_ok=True)
            client.get_object_to_file(key, path)

        with ThreadPoolExecutor(8) as pool:
            list(pool.map(get_keep, [(k, f"{dest}/{k[len(prefix):]}") for k in keys]))
        print(f"keep → {dest}")
        return

    todo = []
    for top in sorted(PUBLIC_TOP):
        for k in list_keys(client, None, f"library/{top}/"):
            rel = k[len("library/"):]
            todo.append((k, f"{PUBLIC}/{rel}", False))
    for k in list_keys(client, None, PRIVATE_PREFIX):
        rel = k[len(PRIVATE_PREFIX):]
        todo.append((k, f"{PRIVATE}/{rel}", True))
    todo.sort(key=lambda x: (0 if x[2] else 1))

    def get(item):
        key, path, _ = item
        os.makedirs(os.path.dirname(path), exist_ok=True)
        client.get_object_to_file(key, path)

    with ThreadPoolExecutor(8) as pool:
        list(pool.map(get, todo))
    print(f"pull → {LIB} ({len(todo)})")


def wipe_legacy(argv: list[str]) -> None:
    dry = "--dry-run" in argv or "--dry" in argv
    client, _env = client_env()
    doomed = []
    for prefix in ("config/", "release/"):
        doomed.extend(list_keys(client, None, prefix))
    for k in list_keys(client, None, "library/"):
        if k in ("library/current.json", "library/family.json"):
            continue
        if k.startswith(PRIVATE_PREFIX) or k.startswith(KEEP_PREFIX) or k.startswith(RELEASE_PREFIX):
            continue
        if any(k.startswith(f"library/{t}/") or k == f"library/{t}" for t in PUBLIC_TOP):
            continue
        doomed.append(k)
    doomed = sorted(set(doomed))
    print(f"wipe-legacy {len(doomed)}" + (" dry-run" if dry else ""))
    if dry:
        for k in doomed[:40]:
            print(" ", k)
        return
    with ThreadPoolExecutor(16) as pool:
        list(pool.map(lambda k: oss_store.delete(client, k), doomed))


def push_config() -> None:
    client, _env = client_env()
    put_object(
        client,
        None,
        "library/family.json",
        open(FAMILY_JSON, "rb").read(),
        public=True,
        cache="no-cache",
    )
    print("library/family.json ok")


def main() -> None:
    argv = sys.argv[1:]
    if not argv or argv[0] in ("-h", "--help", "help"):
        print(__doc__)
        return
    if argv[0] == "library":
        sub, rest = (argv[1] if len(argv) > 1 else ""), argv[2:]
        if sub == "publish":
            return library_publish(rest)
        if sub == "pull":
            return library_pull(rest)
        if sub in ("wipe-legacy", "cleanup"):
            return wipe_legacy(rest)
        sys.exit("library：publish | pull | wipe-legacy")
    if argv[0] == "config":
        return push_config()
    sys.exit("library … 或 config")


if __name__ == "__main__":
    main()
