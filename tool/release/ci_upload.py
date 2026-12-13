#!/usr/bin/env python3
"""CI 将 Windows 安装包上传至官网仓 GitHub Release（标签 <app>-v<版本>）。

  python3 tool/release/ci_upload.py <app> <版本> <文件> [文件 ...]
"""
from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

TOOL_DIR = Path(__file__).resolve().parents[1]
if str(TOOL_DIR) not in sys.path:
    sys.path.insert(0, str(TOOL_DIR))

from paths import family_json_path  # noqa: E402

REPO = "shawcode1994/otter-family-site"


def main(argv: list[str]) -> None:
    if len(argv) < 3:
        sys.exit(__doc__)
    app, version, files = argv[0], argv[1].split("+")[0], argv[2:]
    fam_path = Path(family_json_path())
    name = app
    if fam_path.is_file():
        apps = json.loads(fam_path.read_text(encoding="utf-8")).get("apps") or {}
        name = (apps.get(app) or {}).get("name") or app
    tag = f"{app}-v{version}"
    for f in files:
        if not Path(f).is_file():
            sys.exit(f"找不到 {f}")
    if subprocess.run(["gh", "release", "view", tag, "--repo", REPO], capture_output=True).returncode != 0:
        cmd = [
            "gh",
            "release",
            "create",
            tag,
            *files,
            "--repo",
            REPO,
            "--title",
            f"{name} {version}",
            "--notes",
            f"{name} {version}（Windows 包由 CI 上传，macOS 包与说明由发布脚本补上）",
            "--latest=false",
        ]
    else:
        cmd = ["gh", "release", "upload", tag, *files, "--repo", REPO, "--clobber"]
    subprocess.run(cmd, check=True)
    print(f"已上传 {tag}：" + "、".join(Path(f).name for f in files))


if __name__ == "__main__":
    main(sys.argv[1:])
