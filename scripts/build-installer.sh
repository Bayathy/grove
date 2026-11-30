#!/usr/bin/env bash
# Grove Capture と Grove Clip をまとめたインストーラ build/Grove-<version>.pkg を作る。
# インストール画面でアプリを選べる。入れるアプリと BetterSS を終了し、両方入れるときは BetterSS.app を削除する。
set -euo pipefail

cd "$(dirname "$0")/.."
VERSION="$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/GroveCapture/Info.plist)"
WORK="build/installer"
OUT="build/Grove-$VERSION.pkg"

./scripts/build-app.sh all release

rm -rf "$WORK"
mkdir -p "$WORK"

# 引数: スクリプトのディレクトリ名。共通処理を同じディレクトリに置いてから使う
scripts_dir() {
    local dir="$WORK/scripts/$1"
    mkdir -p "$dir"
    cp installer/scripts/"$1"/* installer/scripts/quit-helper.sh "$dir/"
    echo "$dir"
}

# 引数: 実行ファイル名, 表示名, スクリプトのディレクトリ名
component() {
    local product="$1" name="$2" scripts="$3"
    local root="$WORK/root-$product"
    mkdir -p "$root"
    cp -R "build/$name.app" "$root/"
    # 既定では同じ Bundle ID の .app が別の場所にあると、そちらを上書きしにいく（build/ の中など）。
    # /Applications に必ず入るよう、再配置を切る。
    pkgbuild --analyze --root "$root" "$WORK/$product.plist" >/dev/null
    plutil -replace 0.BundleIsRelocatable -bool NO "$WORK/$product.plist"
    pkgbuild --quiet --root "$root" --component-plist "$WORK/$product.plist" \
        --identifier "$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "Resources/$product/Info.plist").pkg" \
        --version "$VERSION" --install-location /Applications \
        --scripts "$(scripts_dir "$scripts")" "$WORK/$product.pkg"
}

component GroveCapture "Grove Capture" capture
component GroveClip "Grove Clip" clip
for step in quit-betterss remove-betterss; do
    pkgbuild --quiet --nopayload --scripts "$(scripts_dir "$step")" \
        --identifier "dev.local.grove.$step" --version "$VERSION" "$WORK/$step.pkg"
done

sed "s/@VERSION@/$VERSION/g" installer/Distribution.xml > "$WORK/Distribution.xml"
productbuild --quiet --distribution "$WORK/Distribution.xml" --package-path "$WORK" "$OUT"
echo "built: $OUT"
