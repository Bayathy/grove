#!/usr/bin/env bash
# SwiftPM でビルドし、build/<アプリ名>.app を組み立てる。
# 使い方: ./scripts/build-app.sh [capture|clip|all] [release|debug]
# 画面収録などの許可はアプリのバンドル（と署名）に紐付くため、swift run ではなく .app から起動する。
set -euo pipefail

cd "$(dirname "$0")/.."
TARGET="${1:-all}"
CONFIG="${2:-release}"

# 署名 ID は環境変数で差し替えられる。既定はアドホック署名。
# アドホック署名はビルドごとに署名が変わるため、再ビルド後は許可を付け直す必要がある。
# 開発用証明書があれば GROVE_SIGN_IDENTITY="Apple Development: ..." を指定すると許可が保たれる。
IDENTITY="${GROVE_SIGN_IDENTITY:--}"

swift build -c "$CONFIG" --arch arm64
BIN_DIR="$(swift build -c "$CONFIG" --arch arm64 --show-bin-path)"

# 引数: 実行ファイル名, 表示名
assemble() {
    local product="$1" name="$2"
    local app="build/$name.app"
    rm -rf "$app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    cp "$BIN_DIR/$product" "$app/Contents/MacOS/$product"
    cp "Resources/$product/Info.plist" "$app/Contents/Info.plist"
    cp "Resources/$product/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
    # Hardened Runtime ではマイクなどの利用に entitlement が要る。ファイルがあるアプリだけ付ける。
    local entitlements="Resources/$product/$product.entitlements"
    local sign_args=(--force --options runtime --sign "$IDENTITY")
    [[ -f "$entitlements" ]] && sign_args+=(--entitlements "$entitlements")
    codesign "${sign_args[@]}" "$app"
    echo "built: $app"
}

case "$TARGET" in
    capture) assemble GroveCapture "Grove Capture" ;;
    clip) assemble GroveClip "Grove Clip" ;;
    all)
        assemble GroveCapture "Grove Capture"
        assemble GroveClip "Grove Clip"
        ;;
    *) echo "usage: $0 [capture|clip|all] [release|debug]" >&2; exit 64 ;;
esac
