#!/usr/bin/env python3
"""记下官网素材是从「哪一版 App 提交」出的：写入 build.json，随媒体入 otter-library/<app>/media/。

  python3 tool/site/stamp.py <app> <part> <App 仓库路径> <输出目录> [键=值 ...]
"""
from __future__ import annotations

import json
import re
import subprocess
import sys
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

TOOL_DIR = Path(__file__).resolve().parents[1]
if str(TOOL_DIR) not in sys.path:
    sys.path.insert(0, str(TOOL_DIR))

from fs_util import load_family  # noqa: E402

PARTS = ("demo", "shots", "art", "promo")


def git(repo: Path, *args: str) -> str:
    return subprocess.run(["git", "-C", str(repo), *args], capture_output=True, text=True).stdout.strip()


def app_version_build(repo: Path) -> tuple[str, str]:
    for pub in (repo / "pubspec.yaml", repo / "app" / "pubspec.yaml"):
        if pub.is_file():
            m = re.search(r"^version:\s*([^\s+#]+)\+?(\d+)?", pub.read_text(encoding="utf-8"), re.M)
            if m:
                return m.group(1), (m.group(2) or "")
    return "", ""


def remote(app: str) -> dict:
    fam = load_family()["family"]
    media_tpl = fam.get("media") or "https://otter.oss-cn-beijing.aliyuncs.com/library/{app}/media/"
    media = media_tpl.replace("{app}", app)
    if not media.endswith("/"):
        media += "/"
    try:
        with urllib.request.urlopen(media + "build.json", timeout=10) as r:
            return json.loads(r.read())
    except Exception:
        return {"app": app, "parts": {}}


def load_base(app: str, out: Path) -> dict:
    if out.is_file():
        try:
            data = json.loads(out.read_text(encoding="utf-8"))
            if isinstance(data.get("parts"), dict):
                data.setdefault("app", app)
                return data
        except Exception:
            pass
    return remote(app)


def main() -> None:
    if len(sys.argv) < 5 or sys.argv[2] not in PARTS:
        sys.exit(__doc__)
    app, part, repo, out = (
        sys.argv[1],
        sys.argv[2],
        Path(sys.argv[3]).resolve(),
        Path(sys.argv[4]) / "build.json",
    )
    data = load_base(app, out)
    ver, app_build = app_version_build(repo)
    entry = {
        "version": ver,
        "appBuild": app_build,
        "commit": git(repo, "rev-parse", "--short", "HEAD"),
        "branch": git(repo, "rev-parse", "--abbrev-ref", "HEAD"),
        "dirty": bool(git(repo, "status", "--porcelain", "--untracked-files=no")),
        "at": datetime.now(timezone.utc).astimezone().isoformat(timespec="seconds"),
    }
    if not entry["appBuild"]:
        entry.pop("appBuild")
    for kv in sys.argv[5:]:
        k, _, v = kv.partition("=")
        if k == "build":
            k = "appBuild"
        entry[k] = v
    data["parts"][part] = entry
    data["parts"] = {k: data["parts"][k] for k in PARTS if k in data["parts"]}
    out.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    flag = "（有未提交改动）" if entry["dirty"] else ""
    vb = f"v{entry['version']}" + (f"+{entry['appBuild']}" if entry.get("appBuild") else "")
    print(f"==> build.json  {part} ← {entry['branch']}@{entry['commit']} app {vb}{flag}")


if __name__ == "__main__":
    main()
