#!/usr/bin/env bash
# apps.tsv に載っているアプリをまとめたインストーラ build/Grove-<version>.pkg を作る。
# インストール画面でアプリを選べる。BetterSS を置き換える capture / clip を入れるときは
# BetterSS を終了し、両方入れるときだけ BetterSS.app を削除する（Distribution.xml に固定で残す）。
set -euo pipefail

cd "$(dirname "$0")/.."
VERSION="$(tr -d '[:space:]' < VERSION)"
if [[ -z "$VERSION" ]]; then
    echo "error: VERSION is empty" >&2
    exit 1
fi
WORK="build/installer"
OUT="build/Grove-$VERSION.pkg"

# apps.tsv が空なら build-app.sh がここで止める。
./scripts/build-app.sh all release

rm -rf "$WORK"
mkdir -p "$WORK"

# XML の属性・テキストに安全に埋め込めるよう特殊文字をエスケープする。
xml_escape() {
    printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g'
}

# JavaScript の単一引用符リテラルに安全に埋め込めるよう特殊文字をエスケープする。
js_escape() {
    printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e "s/'/\\\\'/g"
}

# 引数: スクリプトのディレクトリ名。共通処理を同じディレクトリに置いてから使う。
scripts_dir() {
    local dir="$WORK/scripts/$1"
    mkdir -p "$dir"
    cp installer/scripts/"$1"/* installer/scripts/quit-helper.sh "$dir/"
    echo "$dir"
}

# 引数: インストーラ短縮名, Bundle ID, 実行ファイル名, 表示名
# 入れ替える前に動いているアプリを終了し、入れたあとに起動するスクリプトを作る。
app_scripts_dir() {
    local short_name="$1" bundle_id="$2" product="$3" name="$4"
    local dir="$WORK/scripts/$short_name"
    mkdir -p "$dir"
    cp installer/scripts/quit-helper.sh "$dir/"
    cat > "$dir/preinstall" <<EOF
#!/bin/sh
# 入れ替える前に、動いている $name を終了する。
. "\$(dirname "\$0")/quit-helper.sh"
quit_app "$bundle_id" "$product"
exit 0
EOF
    cat > "$dir/postinstall" <<EOF
#!/bin/sh
# インストールしたユーザーのログインセッションで $name を起動する。
. "\$(dirname "\$0")/quit-helper.sh"
open_app "\$3/Applications/$name.app"
exit 0
EOF
    chmod +x "$dir/preinstall" "$dir/postinstall"
    echo "$dir"
}

# 引数: 実行ファイル名, 表示名, Bundle ID, インストーラ短縮名
component() {
    local product="$1" name="$2" bundle_id="$3" short_name="$4"
    local root="$WORK/root-$product"
    local sdir
    mkdir -p "$root"
    cp -R "build/$name.app" "$root/"
    # 既定では同じ Bundle ID の .app が別の場所にあると、そちらを上書きしにいく（build/ の中など）。
    # またローカルビルドなどで /Applications 側の CFBundleVersion が大きいと更新が飛ばされるため、
    # 再配置とバージョン比較を両方切って常に /Applications へ上書きする。
    pkgbuild --analyze --root "$root" "$WORK/$product.plist" >/dev/null
    plutil -replace 0.BundleIsRelocatable -bool NO "$WORK/$product.plist"
    plutil -replace 0.BundleIsVersionChecked -bool NO "$WORK/$product.plist"
    sdir="$(app_scripts_dir "$short_name" "$bundle_id" "$product" "$name")"
    pkgbuild --quiet --root "$root" --component-plist "$WORK/$product.plist" \
        --identifier "$bundle_id.pkg" \
        --version "$VERSION" --install-location /Applications \
        --scripts "$sdir" "$WORK/$product.pkg"
}

app_outline=""
app_choices=""
app_pkg_refs=""
app_js_paths=""
esc_version="$(xml_escape "$VERSION")"

while IFS=$'\t' read -r product name bundle_id short_name description || [[ -n "$product" ]]; do
    [[ -z "$product" || "$product" == \#* ]] && continue
    component "$product" "$name" "$bundle_id" "$short_name"

    esc_product="$(xml_escape "$product")"
    esc_name="$(xml_escape "$name")"
    esc_bundle="$(xml_escape "$bundle_id")"
    esc_short="$(xml_escape "$short_name")"
    esc_desc="$(xml_escape "$description")"
    js_app_path="$(js_escape "/Applications/$name.app")"
    esc_start_selected="$(xml_escape "shouldSelectApp('$js_app_path')")"

    app_outline+="        <line choice=\"$esc_short\"/>"$'\n'
    app_choices+="    <choice id=\"$esc_short\" title=\"$esc_name\" description=\"$esc_desc\" start_selected=\"$esc_start_selected\">"$'\n'
    app_choices+="        <pkg-ref id=\"$esc_bundle.pkg\"/>"$'\n'
    app_choices+="    </choice>"$'\n'
    app_pkg_refs+="    <pkg-ref id=\"$esc_bundle.pkg\" version=\"$esc_version\">$esc_product.pkg</pkg-ref>"$'\n'
    if [[ -n "$app_js_paths" ]]; then
        app_js_paths+=","$'\n'
    fi
    app_js_paths+="            '$js_app_path'"
done < apps.tsv

# /Applications に導入済みのアプリだけ初期選択し、1 つも入っていない新規インストール時は全アプリを選ぶ。
app_script="    <script><![CDATA["$'\n'
app_script+="        var groveAppPaths = ["$'\n'
app_script+="$app_js_paths"$'\n'
app_script+="        ];"$'\n'
app_script+=$'\n'
app_script+="        function hasAnyInstalledGroveApp() {"$'\n'
app_script+="            for (var i = 0; i < groveAppPaths.length; i++) {"$'\n'
app_script+="                if (system.files.fileExistsAtPath(groveAppPaths[i])) {"$'\n'
app_script+="                    return true;"$'\n'
app_script+="                }"$'\n'
app_script+="            }"$'\n'
app_script+="            return false;"$'\n'
app_script+="        }"$'\n'
app_script+=$'\n'
app_script+="        function shouldSelectApp(path) {"$'\n'
app_script+="            if (system.files.fileExistsAtPath(path)) {"$'\n'
app_script+="                return true;"$'\n'
app_script+="            }"$'\n'
app_script+="            return !hasAnyInstalledGroveApp();"$'\n'
app_script+="        }"$'\n'
app_script+="    ]]></script>"$'\n'

for step in quit-betterss remove-betterss; do
    step_scripts="$(scripts_dir "$step")"
    pkgbuild --quiet --nopayload --scripts "$step_scripts" \
        --identifier "dev.local.grove.$step" --version "$VERSION" "$WORK/$step.pkg"
done

# テンプレートのプレースホルダを apps.tsv から組み立てた要素と VERSION で置き換える。
while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in
        "@APP_OUTLINE@") printf '%s' "$app_outline" ;;
        "@APP_CHOICES@") printf '%s' "$app_choices" ;;
        "@APP_PKG_REFS@") printf '%s' "$app_pkg_refs" ;;
        "@APP_SCRIPT@") printf '%s' "$app_script" ;;
        *) printf '%s\n' "${line//@VERSION@/$esc_version}" ;;
    esac
done < installer/Distribution.xml > "$WORK/Distribution.xml"

productbuild --quiet --distribution "$WORK/Distribution.xml" --package-path "$WORK" "$OUT"
echo "built: $OUT"
