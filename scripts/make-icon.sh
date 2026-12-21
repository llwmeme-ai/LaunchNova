#!/usr/bin/env bash
set -euo pipefail

# 将 1024x1024 PNG 转换为 macOS AppIcon.icns
cd "$(dirname "$0")/.."

SRC="${1:-Resources/icon-1024.png}"
OUT="${2:-Resources/AppIcon.icns}"

if [ ! -f "$SRC" ]; then
    echo "错误：未找到源图标文件 $SRC" >&2
    exit 1
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

ICONSET="$TMP_DIR/AppIcon.iconset"
mkdir -p "$ICONSET"

sizes=(16 32 128 256 512)
for sz in "${sizes[@]}"; do
    sz2=$((sz * 2))
    sips -z "$sz" "$sz" "$SRC" --out "$ICONSET/icon_${sz}x${sz}.png" >/dev/null
    sips -z "$sz2" "$sz2" "$SRC" --out "$ICONSET/icon_${sz}x${sz}@2x.png" >/dev/null
done

iconutil -c icns "$ICONSET" -o "$OUT"
echo "已生成图标：$OUT"
