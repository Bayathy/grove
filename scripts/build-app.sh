#!/usr/bin/env bash
# SwiftPM でビルドし、build/BetterSS.app を組み立てる。
# 画面収録の許可はアプリのバンドル（と署名）に紐付くため、swift run ではなく .app から起動する。
set -euo pipefail

cd "$(dirname "$0")/.."
CONFIG="${1:-release}"

swift build -c "$CONFIG" --arch arm64
BIN="$(swift build -c "$CONFIG" --arch arm64 --show-bin-path)/BetterSS"

APP="build/BetterSS.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/BetterSS"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# 署名 ID は環境変数で差し替えられる。既定はアドホック署名。
# アドホック署名はビルドごとに署名が変わるため、再ビルド後は画面収録の許可を付け直す必要がある。
# 開発用証明書があれば BETTERSS_SIGN_IDENTITY="Apple Development: ..." を指定すると許可が保たれる。
IDENTITY="${BETTERSS_SIGN_IDENTITY:--}"
codesign --force --options runtime --sign "$IDENTITY" "$APP"

echo "built: $APP"
