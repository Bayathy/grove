#!/usr/bin/env bash
# Grove 用の自己署名コード署名証明書「Grove Self-Signed」をログインキーチェーンに作成し、
# CI で同じ証明書を使うための .p12 とパスワードを ~/.grove-signing/ へ書き出す。
# ローカルと CI で同一の証明書を使うことで、更新後も macOS のプライバシー許可（TCC）を保つ。
set -euo pipefail

CERT_NAME="Grove Self-Signed"
SIGNING_DIR="$HOME/.grove-signing"
P12_PATH="$SIGNING_DIR/grove-signing.p12"
PASS_PATH="$SIGNING_DIR/p12-password"

# ログインキーチェーンのパスを取得する（出力の前後空白と二重引用符を除く）。
LOGIN_KEYCHAIN="$(security login-keychain | sed -e 's/^[[:space:]]*"//' -e 's/"[[:space:]]*$//')"
if [[ -z "$LOGIN_KEYCHAIN" ]]; then
    echo "error: ログインキーチェーンを取得できませんでした" >&2
    exit 1
fi

# すでに証明書がある場合は何もせず終了する（冪等性）。
if security find-certificate -c "$CERT_NAME" "$LOGIN_KEYCHAIN" >/dev/null 2>&1; then
    echo "証明書 \"$CERT_NAME\" はすでにログインキーチェーンに存在します。"
    exit 0
fi

# 秘密鍵やパスワードが他ユーザーから読まれないよう、作成するファイルの権限を 600/700 に制限する。
umask 077

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR:-}"' EXIT

# macOS 標準の LibreSSL 3.3.x は -addext に対応していないため、設定ファイル経由で拡張を指定する。
cat > "$TMP_DIR/openssl.cnf" <<EOF
[ req ]
default_bits = 2048
distinguished_name = dn
x509_extensions = codesign_ext
prompt = no

[ dn ]
CN = $CERT_NAME

[ codesign_ext ]
basicConstraints = CA:FALSE
keyUsage = digitalSignature
extendedKeyUsage = codeSigning
EOF

# RSA 2048・有効期限 10 年の自己署名コード署名証明書を生成する。
openssl req -x509 \
    -newkey rsa:2048 \
    -nodes \
    -sha256 \
    -days 3650 \
    -keyout "$TMP_DIR/key.pem" \
    -out "$TMP_DIR/cert.pem" \
    -config "$TMP_DIR/openssl.cnf"

mkdir -p "$SIGNING_DIR"
chmod 700 "$SIGNING_DIR"

# 記号を含まないランダムパスワードを生成し、末尾改行なしで保存する（gh secret set へそのまま渡せる）。
p12_password="$(openssl rand -hex 24)"
printf '%s' "$p12_password" > "$PASS_PATH"
chmod 600 "$PASS_PATH"

# macOS の security import は古い PKCS#12 暗号化しか読めない。
# OpenSSL 3.x は既定で新方式を使うため -legacy を付け、LibreSSL では付けない。
openssl_version="$(openssl version)"
pkcs12_args=(
    -export
    -out "$P12_PATH"
    -inkey "$TMP_DIR/key.pem"
    -in "$TMP_DIR/cert.pem"
    -name "$CERT_NAME"
    -passout env:P12_PASSWORD
)
if [[ "$openssl_version" == OpenSSL\ 3.* ]]; then
    pkcs12_args+=(-legacy)
fi
P12_PASSWORD="$p12_password" openssl pkcs12 "${pkcs12_args[@]}"
chmod 600 "$P12_PATH"

# codesign がダイアログなしで秘密鍵を使えるよう -T を指定してログインキーチェーンへ取り込む。
# codesign は未信頼の自己署名証明書でも署名でき、TCC はリーフ証明書のハッシュで識別するため、
# 信頼設定（add-trusted-cert）は追加しない。
security import "$P12_PATH" \
    -k "$LOGIN_KEYCHAIN" \
    -P "$p12_password" \
    -f pkcs12 \
    -T /usr/bin/codesign

echo "証明書 \"$CERT_NAME\" をログインキーチェーンに取り込みました。"
echo ".p12 ファイル: $P12_PATH"
echo "パスワード:    $PASS_PATH"
echo ""
cat <<'EOF'
CI（GitHub Actions）でも同じ証明書で署名するには、次のコマンドで Secrets を登録してください:
  base64 -i ~/.grove-signing/grove-signing.p12 | tr -d '\n' | gh secret set GROVE_SIGNING_P12
  gh secret set GROVE_SIGNING_P12_PASSWORD < ~/.grove-signing/p12-password
EOF
