"""水獭家族本地路径约定（v2 独立 otter-kit 布局）。

支持通过环境变量覆盖任意兄弟仓库路径：
  OTTER_KIT       默认本工具所在仓根目录（otter-kit）
  OTTER_SITE      默认 ../otter-site（兼容 FAMILY_SITE）
  OTTER_LIBRARY   默认 ../otter-library
  OTTER_FILMS     默认 ../otter-films
  OTTER_LINK_SITE 默认 ../otter-link-site

otter-library 与 OSS 同构（无 latest/、无 catalog/）：
  otter-library/{common,expr,otter-*}/  ↔  library/{same}/
  otter-library/private/                ↔  library/private/
"""
from __future__ import annotations

import os
from pathlib import Path

_KIT_DEFAULT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

APPS = (
    "otter-git",
    "otter-tools",
    "otter-gametime",
    "otter-link",
    "otter-days",
)
PUBLIC_TOPS = frozenset({"expr", "common", *APPS})


def kit_root() -> str:
    env = os.environ.get("OTTER_KIT")
    return os.path.abspath(env) if env else _KIT_DEFAULT


def code_root() -> str:
    return os.path.dirname(kit_root())


def site_root() -> str:
    env = os.environ.get("OTTER_SITE") or os.environ.get("FAMILY_SITE")
    if env:
        return os.path.abspath(env)
    return os.path.join(code_root(), "otter-site")


def family_site() -> str:
    """别名：返回 otter-site 仓库根目录。"""
    return site_root()


def site_static_root() -> str:
    """返回 otter-site/site 静态网页根目录。"""
    return os.path.join(site_root(), "site")


def family_json_path() -> str:
    return os.path.join(site_root(), "family.json")


def library_root() -> str:
    env = os.environ.get("OTTER_LIBRARY")
    if env:
        return os.path.abspath(env)
    return os.path.join(code_root(), "otter-library")


def library_public() -> str:
    """公开交付根 = otter-library 根（与 private 同级）。"""
    return library_root()


def library_private() -> str:
    return os.path.join(library_root(), "private")


def films_root() -> str:
    env = os.environ.get("OTTER_FILMS")
    if env:
        return os.path.abspath(env)
    return os.path.join(code_root(), "otter-films")


def link_site_root() -> str:
    env = os.environ.get("OTTER_LINK_SITE")
    if env:
        return os.path.abspath(env)
    return os.path.join(code_root(), "otter-link-site")


def hub_root() -> str:
    """工具仓根目录（等价于 kit_root）。"""
    return kit_root()


def as_path(value: str) -> Path:
    return Path(value)
