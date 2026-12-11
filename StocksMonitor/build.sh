#!/bin/zsh
# Сборка Stocks Monitor.app. Использование: ./build.sh [--install]
#   --install  скопировать в /Applications и запустить
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Stocks Monitor.app"
echo "▸ Компиляция…"
swift build -c release

echo "▸ Сборка бандла…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/StocksMonitor "$APP/Contents/MacOS/"
cp Info.plist "$APP/Contents/"

if [[ ! -f build/AppIcon.icns ]]; then
  echo "▸ Иконка…"
  swift tools/make_icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/"

IDENTITY=$(security find-identity -v -p codesigning | grep "Apple Development" | head -1 | awk '{print $2}' || true)
echo "▸ Подпись (${IDENTITY:-ad-hoc})…"
codesign --force --options runtime --timestamp=none --sign "${IDENTITY:--}" "$APP"
codesign --verify "$APP" && echo "✓ Готово: $APP"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x StocksMonitor 2>/dev/null && sleep 1 || true
  rm -rf "/Applications/Stocks Monitor.app"
  cp -R "$APP" /Applications/
  open "/Applications/Stocks Monitor.app"
  echo "✓ Установлено в /Applications и запущено"
fi
