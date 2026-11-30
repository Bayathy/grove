# pre/postinstall から読み込む共通処理。スクリプトは root で動くので、アプリの操作はログインユーザーとして行う。

console_user() {
    user=$(stat -f %Su /dev/console)
    if [ -z "$user" ] || [ "$user" = "root" ]; then
        return 1
    fi
    echo "$user"
}

# 引数: Bundle ID, 実行ファイル名
# 通常の終了を頼み（保存待ちの履歴や録画を書き出させるため）、5 秒待っても残っていれば止める。
quit_app() {
    bundle_id="$1"
    process="$2"
    pgrep -x "$process" >/dev/null 2>&1 || return 0
    if user=$(console_user); then
        uid=$(id -u "$user")
        launchctl asuser "$uid" sudo -u "$user" osascript -e "tell application id \"$bundle_id\" to quit" >/dev/null 2>&1 || true
    fi
    for _ in 1 2 3 4 5; do
        pgrep -x "$process" >/dev/null 2>&1 || return 0
        sleep 1
    done
    pkill -x "$process" 2>/dev/null || true
}

# 引数: .app のパス
open_app() {
    user=$(console_user) || return 0
    uid=$(id -u "$user")
    launchctl asuser "$uid" sudo -u "$user" open "$1" || true
}
