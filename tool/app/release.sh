#!/usr/bin/env bash
# 水獭家族 macOS App 共用发版：打包（默认公证）后交给 otter-kit/tool/release/release.py 上传。
#
# 用法：
#   ./tool/otter release                  # 编译 + 打包 + 上传（默认公证）
#   ./tool/otter release --skip-build     # 跳过编译，用已有 Release 产物
#   ./tool/otter release --no-notarize    # 不签名公证（仅自测）
#   ./tool/otter release --zip-only       # 只上传 ZIP
#   ./tool/otter release --use-dist       # 直接上传 dist 中本版本产物
set -euo pipefail

ROOT="$PWD"
HERE="$(cd "$(dirname "$0")" && pwd)"
KIT="$(cd "$HERE/../.." && pwd)"
RELEASE_PY="$KIT/tool/release/release.py"
PACKAGE_SH="$HERE/package.sh"
[[ -f "$ROOT/otter.json" && -f "$ROOT/pubspec.yaml" ]] || {
  echo "要在 App 根目录执行（需要 otter.json 与 pubspec.yaml）：$ROOT" >&2
  exit 1
}
APP="$(python3 -c 'import json; print(json.load(open("otter.json"))["id"])')"
FILE="$(python3 -c 'import json; print(json.load(open("otter.json"))["package"]["file"])')"
VERSION="$(awk '/^version:/ {print $2; exit}' pubspec.yaml | tr -d '"' | cut -d+ -f1)"
TAG="v${VERSION}"

NOTARIZE=1
ZIP_ONLY=0
USE_DIST=0
PACKAGE_ARGS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-build) PACKAGE_ARGS+=(--skip-build); shift ;;
    --no-notarize) NOTARIZE=0; shift ;;
    --zip-only) ZIP_ONLY=1; PACKAGE_ARGS+=(--zip-only); shift ;;
    --use-dist) USE_DIST=1; shift ;;
    --no-push-release|--no-push-main) shift ;;
    -h|--help)
      sed -n '2,9p' "$0"
      exit 0
      ;;
    *)
      echo "未知参数: $1" >&2
      exit 1
      ;;
  esac
done

if [[ "$NOTARIZE" -eq 1 ]]; then
  PACKAGE_ARGS+=(--notarize)
fi

need() {
  command -v "$1" >/dev/null 2>&1 || {
    echo "缺少命令: $1" >&2
    exit 1
  }
}

need gh
need flutter
need python3

if [[ "${OTTER_RELEASE_ANY_BRANCH:-0}" != "1" ]]; then
  BRANCH="$(git rev-parse --abbrev-ref HEAD)"
  [[ "$BRANCH" == "main" ]] || {
    echo "只能在 main 分支发布（当前 ${BRANCH}）。先 git checkout main" >&2
    exit 1
  }
  [[ -z "$(git status --porcelain)" ]] || {
    echo "工作区有未提交改动，先提交或还原" >&2
    exit 1
  }
  git fetch -q origin main
  [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || {
    echo "main 与 origin/main 不一致，先 git push origin main" >&2
    exit 1
  }
  [[ "$(git rev-parse -q --verify "refs/tags/$TAG^{commit}" || true)" == "$(git rev-parse HEAD)" ]] || {
    echo "当前提交没有 ${TAG} 标签。在 main 上 git tag ${TAG}" >&2
    exit 1
  }
fi

if ! gh auth status -h github.com >/dev/null 2>&1; then
  echo "未登录 GitHub。请先: gh auth login" >&2
  exit 1
fi

HOST_ARCH="$(uname -m)"
case "$HOST_ARCH" in
  arm64|ARM64) ARCH_LABEL="arm64" ;;
  x86_64) ARCH_LABEL="x86_64" ;;
  *) ARCH_LABEL="$HOST_ARCH" ;;
esac

STABLE_DMG="${FILE}-macos-${ARCH_LABEL}.dmg"
STABLE_ZIP="${FILE}-macos-${ARCH_LABEL}.zip"
STABLE_WIN="${FILE}-windows-x64.zip"
STABLE_WIN_SETUP="${FILE}-windows-x64-setup.exe"

if [[ "$USE_DIST" -eq 1 ]]; then
  echo "==> 使用 dist 现有产物 v${VERSION} → ${APP}-v${VERSION}"
else
  echo "==> 打包 v${VERSION} → ${APP}-v${VERSION}"
  bash "$PACKAGE_SH" "${PACKAGE_ARGS[@]}"
fi

DIST_DIR="$ROOT/dist"
latest() {
  local f best=""
  for f in "$DIST_DIR/$1.$2" "$DIST_DIR/$1"-[0-9]*."$2"; do
    [[ -f "$f" ]] || continue
    [[ -z "$best" || "$f" -nt "$best" ]] && best="$f"
  done
  echo "$best"
}
DMG_SRC="$(latest "${FILE}-${VERSION}-macos-${ARCH_LABEL}" dmg)"
ZIP_SRC="$(latest "${FILE}-${VERSION}-macos-${ARCH_LABEL}" zip)"
WIN_SRC="$(latest "${FILE}-${VERSION}-windows-x64" zip)"
WIN_SETUP_SRC="$(latest "${FILE}-${VERSION}-windows-x64-setup" exe)"

if [[ "$ZIP_ONLY" -eq 0 ]]; then
  [[ -n "$DMG_SRC" && -f "$DMG_SRC" ]] || {
    echo "找不到 DMG：$DIST_DIR/${FILE}-${VERSION}-macos-${ARCH_LABEL}[-时间].dmg" >&2
    exit 1
  }
fi
[[ -n "$ZIP_SRC" && -f "$ZIP_SRC" ]] || {
  echo "找不到 ZIP：$DIST_DIR/${FILE}-${VERSION}-macos-${ARCH_LABEL}[-时间].zip" >&2
  exit 1
}

STAGE_UPLOAD="$(mktemp -d)"
trap 'rm -rf "$STAGE_UPLOAD"' EXIT

UPLOAD_FILES=()
if [[ "$ZIP_ONLY" -eq 0 ]]; then
  cp "$DMG_SRC" "$STAGE_UPLOAD/$STABLE_DMG"
  UPLOAD_FILES+=("$STAGE_UPLOAD/$STABLE_DMG")
  echo "==> DMG  $DMG_SRC → $STABLE_DMG"
fi
cp "$ZIP_SRC" "$STAGE_UPLOAD/$STABLE_ZIP"
UPLOAD_FILES+=("$STAGE_UPLOAD/$STABLE_ZIP")
echo "==> ZIP  $ZIP_SRC → $STABLE_ZIP"
if [[ -n "$WIN_SRC" ]]; then
  cp "$WIN_SRC" "$STAGE_UPLOAD/$STABLE_WIN"
  UPLOAD_FILES+=("$STAGE_UPLOAD/$STABLE_WIN")
  echo "==> WIN  $WIN_SRC → $STABLE_WIN"
fi
if [[ -n "$WIN_SETUP_SRC" ]]; then
  cp "$WIN_SETUP_SRC" "$STAGE_UPLOAD/$STABLE_WIN_SETUP"
  UPLOAD_FILES+=("$STAGE_UPLOAD/$STABLE_WIN_SETUP")
  echo "==> WIN  $WIN_SETUP_SRC → $STABLE_WIN_SETUP"
fi

echo "==> 发布到 OSS + 官网仓 GitHub Release（${APP}-v${VERSION}）"
python3 "$RELEASE_PY" publish "$APP" "$VERSION" "${UPLOAD_FILES[@]}"

echo "==> 清理 dist 旧产物（保留本次上传的包）"
shopt -s nullglob
for f in "$DIST_DIR"/*.dmg "$DIST_DIR"/*.zip "$DIST_DIR"/*.exe; do
  keep=0
  [[ -n "$DMG_SRC" && "$f" == "$DMG_SRC" ]] && keep=1
  [[ -n "$ZIP_SRC" && "$f" == "$ZIP_SRC" ]] && keep=1
  [[ -n "$WIN_SRC" && "$f" == "$WIN_SRC" ]] && keep=1
  [[ -n "$WIN_SETUP_SRC" && "$f" == "$WIN_SETUP_SRC" ]] && keep=1
  if [[ "$keep" -eq 0 ]]; then
    echo "    删除 $(basename "$f")"
    rm -f "$f"
  fi
done
shopt -u nullglob
rm -rf "$DIST_DIR/stage-macos" "$DIST_DIR/dmg-root"

echo ""
echo "发布完成。两处是否齐全：./tool/otter status ${APP}"
