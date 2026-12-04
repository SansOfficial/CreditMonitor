#!/bin/bash
# 重新生成 Resources/AppIcon.icns（改了配色或刻度环样式后运行）
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -O -o "$work/make-icon" $(ls Sources/CreditMonitor/*.swift Sources/CreditMonitor/*/*.swift | grep -v '/main.swift$') scripts/icon/main.swift
mkdir "$work/AppIcon.iconset"
"$work/make-icon" "$work/AppIcon.iconset"
iconutil -c icns "$work/AppIcon.iconset" -o Resources/AppIcon.icns
cp "$work/AppIcon.iconset/icon_512x512@2x.png" Resources/AppIcon.png
echo "generated Resources/AppIcon.icns"
