#!/bin/bash
# 构建 CreditMonitor.app。加 --install 会装到 /Applications 并重启。
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
APP=build/CreditMonitor.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/CreditMonitor "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
echo "built $APP"

if [ "${1:-}" = "--install" ]; then
    pkill -x CreditMonitor || true
    rm -rf /Applications/CreditMonitor.app
    cp -R "$APP" /Applications/
    open /Applications/CreditMonitor.app
    echo "installed /Applications/CreditMonitor.app"
fi
