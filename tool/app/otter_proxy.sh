#!/usr/bin/env bash
# App 仓 ./tool/otter → 独立工具仓 otter-kit/tool/otter
set -euo pipefail
app="$(pwd)"
dir="${OTTER_KIT:-../otter-kit}"
if [[ ! -f "$dir/tool/otter" ]]; then
  echo "找不到 otter-kit/tool/otter（期望 $dir，或设置 OTTER_KIT 环境变量）" >&2
  exit 1
fi
export OTTER_KIT="$(cd "$dir" && pwd)"
cd "$app"
exec bash "$OTTER_KIT/tool/otter" "$@"
