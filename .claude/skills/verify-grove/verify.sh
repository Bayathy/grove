#!/usr/bin/env bash
# Grove の DEBUG セルフテストを起動し、ログと書き出し結果を証拠ディレクトリに残す。
# 使い方: .claude/skills/verify-grove/verify.sh <build|doctor|hub|clip|note|switch|editor|overlay|recording-check|cleanup>
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$ROOT"

HUB_BIN="build/Grove.app/Contents/MacOS/Grove"
CAPTURE_BIN="build/Grove Capture.app/Contents/MacOS/GroveCapture"
CLIP_BIN="build/Grove Clip.app/Contents/MacOS/GroveClip"
NOTE_BIN="build/Grove Note.app/Contents/MacOS/GroveNote"
SWITCH_BIN="build/Grove Switch.app/Contents/MacOS/GroveSwitch"
VERIFY_DIR="build/verify"
RUN_DIR="$VERIFY_DIR/$(date +%Y%m%d-%H%M%S)-${1:-none}"
PID_FILE="$VERIFY_DIR/pids"

die() { echo "verify: $*" >&2; exit 1; }

fixture() {
    local out="$VERIFY_DIR/fixture.png"
    [[ -f "$out" ]] || sips -s format png -z 900 1440 "build/Grove Capture.app/Contents/Resources/AppIcon.icns" --out "$out" >/dev/null
    echo "$ROOT/$out"
}

# この検証で起動したプロセスかを確かめてから止め、pids から外す。PID の再利用で無関係なプロセスを止めない。
stop() {
    local pid="$1"
    ps -p "$pid" -o command= 2>/dev/null | grep "$ROOT/build/Grove" >/dev/null && kill "$pid" 2>/dev/null && echo "stopped $pid"
    [[ -f "$PID_FILE" ]] && sed -i '' "/^$pid\$/d" "$PID_FILE"
    return 0
}

# 引数: ログ名, 完了を示す正規表現, 待つ秒数, 実行ファイル。環境変数は呼び出し側で渡す。
launch() {
    local log="$RUN_DIR/$1.log" pattern="$2" timeout="$3" bin="$ROOT/$4"
    "$bin" >"$log" 2>&1 &
    local pid=$!
    disown "$pid"
    echo "$pid" >>"$PID_FILE"
    local waited=0
    while ! grep -qE "$pattern" "$log"; do
        kill -0 "$pid" 2>/dev/null || { cat "$log"; stop "$pid"; die "$1 exited before '$pattern'"; }
        (( waited++ < timeout * 2 )) || { cat "$log"; stop "$pid"; die "$1 timed out waiting for '$pattern'"; }
        sleep 0.5
    done
    stop "$pid" >/dev/null
    cat "$log"
}

case "${1:-}" in
    build)
        ./scripts/build-app.sh all debug
        ;;
    doctor)
        warnings=0
        warn() { echo "warn: $*"; warnings=$((warnings + 1)); }
        for bin in "$HUB_BIN" "$CAPTURE_BIN" "$CLIP_BIN" "$NOTE_BIN" "$SWITCH_BIN"; do
            [[ -x "$bin" ]] || die "missing $bin; run: $0 build"
            grep -aq "selftest" "$bin" || die "$bin is a release build; run: $0 build"
            newer="$(find Sources Package.swift -newer "$bin" -type f | head -1)"
            [[ -z "$newer" ]] || warn "$newer is newer than $bin; run: $0 build"
        done
        codesign -d --entitlements - "build/Grove Capture.app" 2>/dev/null | grep audio-input >/dev/null \
            || warn "Grove Capture lacks com.apple.security.device.audio-input"
        [[ "$(defaults read dev.local.groveclip clipboardRecording 2>/dev/null || true)" != "0" ]] \
            || warn "clipboard recording is off in Grove Clip settings (shared with the installed app); clip self-test will record nothing"
        echo "running instances (installed copies are fine):"
        pgrep -lf "Grove\.app/Contents/MacOS/Grove|GroveCapture|GroveClip|GroveNote|GroveSwitch" || echo "  none"
        # 全アプリ共有スイートが読めるかと、各ツールの状態エントリ（status.<bundleID> と updatedAt）を確認する。
        shared_status_lines=""
        if shared_err="$(defaults read dev.local.grove.shared 2>&1 >/dev/null)"; then
            echo "shared suite (dev.local.grove.shared): readable"
            shared_status_lines="$(defaults export dev.local.grove.shared - 2>/dev/null | python3 -c '
import datetime, json, plistlib, sys
raw_plist = sys.stdin.buffer.read()
data = plistlib.loads(raw_plist) if raw_plist else {}
apple_epoch = datetime.datetime(2001, 1, 1, tzinfo=datetime.timezone.utc)
for key in sorted(k for k in data if k.startswith("status.")):
    raw = data[key]
    updated = "invalid"
    try:
        obj = json.loads(raw) if isinstance(raw, str) else {}
        ts = obj.get("updatedAt")
        if isinstance(ts, (int, float)):
            dt = (apple_epoch + datetime.timedelta(seconds=ts)).astimezone()
            updated = dt.isoformat(timespec="seconds")
    except Exception:
        pass
    print(f"  {key} updatedAt={updated}")
' || true)"
            if [[ -n "$shared_status_lines" ]]; then
                echo "$shared_status_lines"
            else
                echo "  none"
            fi
        else
            echo "shared suite (dev.local.grove.shared): warn: not readable ($shared_err)"
        fi
        # ツール本体が起動中なのに status.<bundleID> がまだ書かれていない場合は警告だけ出し、doctor 自体は落とさない。
        while IFS=$'\t' read -r product name bundle_id _ _ || [[ -n "$product" ]]; do
            [[ -z "$product" || "$product" == \#* || "$bundle_id" == "dev.local.grove" ]] && continue
            if pgrep -x "$product" >/dev/null 2>&1; then
                if ! grep -Fq "  status.$bundle_id " <<<"$shared_status_lines"; then
                    echo "warn: running $name has no status.$bundle_id entry in dev.local.grove.shared"
                fi
            fi
        done < apps.tsv
        if [[ -s "$PID_FILE" ]]; then
            while read -r pid; do
                ps -p "$pid" -o command= 2>/dev/null | grep "$ROOT/build/Grove" >/dev/null && warn "verify process $pid still running; run: $0 cleanup"
            done <"$PID_FILE"
        fi
        (( warnings == 0 )) || die "doctor: $warnings warning(s)"
        echo "doctor: ok"
        ;;
    hub)
        mkdir -p "$RUN_DIR"
        GROVE_HUB_SELFTEST="$ROOT/$RUN_DIR" \
            launch hub "hub-selftest: done" 20 "$HUB_BIN"
        [[ -s "$RUN_DIR/hub-dashboard.png" ]] || die "hub snapshot missing"
        echo "evidence: $RUN_DIR"
        ;;
    clip)
        mkdir -p "$RUN_DIR"
        GROVE_CLIP_CLIPBOARD_DIR="$ROOT/$RUN_DIR/clipboard" GROVE_CLIP_SELFTEST="$(fixture)" \
            launch clip "clipboard-selftest: done" 20 "$CLIP_BIN"
        echo "evidence: $RUN_DIR"
        ;;
    note)
        mkdir -p "$RUN_DIR"
        GROVE_NOTE_DIR="$ROOT/$RUN_DIR/notes" GROVE_NOTE_SELFTEST="$ROOT/$RUN_DIR" \
            launch note "note-selftest: done" 20 "$NOTE_BIN"
        [[ -s "$RUN_DIR/note-panel.png" ]] || die "note snapshot missing"
        echo "evidence: $RUN_DIR"
        ;;
    switch)
        mkdir -p "$RUN_DIR"
        GROVE_SWITCH_SELFTEST="$ROOT/$RUN_DIR" \
            launch switch "switch-selftest: done" 20 "$SWITCH_BIN"
        [[ -s "$RUN_DIR/switch-panel.png" ]] || die "switch snapshot missing"
        echo "evidence: $RUN_DIR"
        ;;
    editor)
        mkdir -p "$RUN_DIR"
        GROVE_CAPTURE_DEMO_IMAGE="$(fixture)" GROVE_CAPTURE_DEMO_EDITOR=1 \
            GROVE_CAPTURE_SELFTEST_OUT="$ROOT/$RUN_DIR/editor-export.png" \
            launch editor "selftest: (annotations|canvas not found)" 20 "$CAPTURE_BIN"
        [[ -s "$RUN_DIR/editor-export.png" ]] || die "editor export missing"
        echo "evidence: $RUN_DIR"
        ;;
    overlay)
        mkdir -p "$RUN_DIR"
        GROVE_CAPTURE_OVERLAY_SELFTEST="$(fixture)" \
            launch overlay "overlay-selftest: result=" 15 "$CAPTURE_BIN"
        echo "evidence: $RUN_DIR"
        ;;
    recording-check)
        # 人が録画した直後に使う。最新の録画ファイルを証拠に写し、音声トラックの有無を出す。
        cache="$HOME/Library/Caches/dev.local.grovecapture/Captures"
        latest="$(ls -t "$cache"/*Recording*.mp4 2>/dev/null | head -1 || true)"
        [[ -n "$latest" ]] || die "no recording in $cache"
        mkdir -p "$RUN_DIR"
        cp "$latest" "$RUN_DIR/"
        echo "recording: $latest ($(stat -f '%Sm' "$latest"))"
        if afinfo "$latest" >"$RUN_DIR/afinfo.txt" 2>&1; then
            grep -E "Data format|estimated duration" "$RUN_DIR/afinfo.txt"
            echo "audio: present"
        else
            echo "audio: none"
        fi
        echo "evidence: $RUN_DIR"
        ;;
    cleanup)
        if [[ -f "$PID_FILE" ]]; then
            for pid in $(cat "$PID_FILE"); do stop "$pid"; done
        fi
        rm -f "$PID_FILE"
        echo "cleanup: done (evidence kept in $VERIFY_DIR)"
        ;;
    *)
        echo "usage: $0 <build|doctor|hub|clip|note|switch|editor|overlay|recording-check|cleanup>" >&2
        exit 64
        ;;
esac
