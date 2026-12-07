#!/usr/bin/env bash
# SwiftPM でビルドし、apps.tsv に載っているアプリの build/<アプリ名>.app を組み立てる。
# 使い方: ./scripts/build-app.sh [<short_name>|all] [release|debug]
# 画面収録などの許可はアプリのバンドル（と署名）に紐付くため、swift run ではなく .app から起動する。
set -euo pipefail

cd "$(dirname "$0")/.."
TARGET="${1:-all}"
CONFIG="${2:-release}"

# 版はリポジトリ直下の VERSION に一元化し、ビルド番号はコミット数から毎回入れる。
# ソース側の Info.plist は書き換えず、組み立てた build/*.app 側だけを更新する。
VERSION="$(tr -d '[:space:]' < VERSION)"
if [[ -z "$VERSION" ]]; then
    echo "error: VERSION is empty" >&2
    exit 1
fi
BUILD_NUMBER="$(git rev-list --count HEAD)"

# 署名 ID は環境変数で差し替えられる。未指定なら共有の自己署名証明書「Grove Self-Signed」を
# 使い、ローカルと CI で同じ署名を保って更新時の許可リセットを防ぐ。
# 証明書がまだなければアドホック署名に落とし、再ビルドのたびに許可がリセットされる旨を警告する。
DEFAULT_SIGN_IDENTITY="Grove Self-Signed"
if [[ -n "${GROVE_SIGN_IDENTITY:-}" ]]; then
    IDENTITY="$GROVE_SIGN_IDENTITY"
elif security find-certificate -c "$DEFAULT_SIGN_IDENTITY" >/dev/null 2>&1; then
    IDENTITY="$DEFAULT_SIGN_IDENTITY"
else
    IDENTITY="-"
    echo "warning: 証明書 \"$DEFAULT_SIGN_IDENTITY\" が見つからないためアドホック署名を使います。再ビルドするたびに画面収録・アクセシビリティの許可がリセットされます（./scripts/create-signing-cert.sh で作成できます）。" >&2
fi

# apps.tsv から対象アプリを集める。不正なターゲット名はビルド前に弾く。
products=()
names=()
valid_targets=()
while IFS=$'\t' read -r product name _ short_name _ || [[ -n "$product" ]]; do
    [[ -z "$product" || "$product" == \#* ]] && continue
    valid_targets+=("$short_name")
    if [[ "$TARGET" == "all" || "$TARGET" == "$short_name" ]]; then
        products+=("$product")
        names+=("$name")
    fi
done < apps.tsv

if [[ "${#valid_targets[@]}" -eq 0 ]]; then
    echo "error: no apps found in apps.tsv" >&2
    exit 1
fi

if [[ "${#products[@]}" -eq 0 ]]; then
    IFS='|'
    echo "usage: $0 [${valid_targets[*]}|all] [release|debug]" >&2
    exit 64
fi

build_args=(-c "$CONFIG" --arch arm64)
if [[ "$TARGET" != "all" ]]; then
    build_args+=(--product "${products[0]}")
fi
swift build "${build_args[@]}"
BIN_DIR="$(swift build -c "$CONFIG" --arch arm64 --show-bin-path)"

# 引数: 実行ファイル名, 表示名
assemble() {
    local product="$1" name="$2"
    local app="build/$name.app"
    rm -rf "$app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    cp "$BIN_DIR/$product" "$app/Contents/MacOS/$product"
    cp "Resources/$product/Info.plist" "$app/Contents/Info.plist"
    plutil -replace CFBundleShortVersionString -string "$VERSION" "$app/Contents/Info.plist"
    plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$app/Contents/Info.plist"
    cp "Resources/$product/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
    # Hardened Runtime ではマイクなどの利用に entitlement が要る。ファイルがあるアプリだけ付ける。
    local entitlements="Resources/$product/$product.entitlements"
    local sign_args=(--force --options runtime --sign "$IDENTITY")
    [[ -f "$entitlements" ]] && sign_args+=(--entitlements "$entitlements")
    codesign "${sign_args[@]}" "$app"
    echo "built: $app"
}

for i in "${!products[@]}"; do
    assemble "${products[$i]}" "${names[$i]}"
done
