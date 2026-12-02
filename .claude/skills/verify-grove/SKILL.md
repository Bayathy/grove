---
name: verify-grove
description: Grove（macOS のメニューバーアプリ Grove・Grove Capture・Grove Clip・Grove Note・Grove Switch）を DEBUG ビルドで実際に起動し、ハブとダッシュボード、クリップボード履歴、メモ、ウィンドウ切り替え、注釈エディタ、範囲選択オーバーレイ、画面録画の動作を証拠付きで確かめる。grove のコードを変えたあと、完了と言う前に使う。
---

# Grove の動作検証

Grove はメニューバー常駐の AppKit/SwiftUI アプリで、ターミナルから UI を直接操作する手段はない。DEBUG ビルドには環境変数で起動するセルフテストがあり、アプリ内部から実際のビューへマウスイベントを流してログと書き出し結果を残す。自動で確かめられるのはこの経路だけ。ホットキー、画面収録、マイクは OS の許可と人の操作が要るので、録画は人に操作してもらい、結果のファイルを調べる。

すべての操作は `verify.sh` から行う。リポジトリのルート（`grove/`）で実行する。

```bash
.claude/skills/verify-grove/verify.sh <build|doctor|hub|clip|note|switch|editor|overlay|recording-check|cleanup>
```

Claude Code の Bash sandbox 内では `swift build`（内部で sandbox-exec を使う）、GUI アプリの起動、`pgrep` が失敗する。`build`、`doctor`、各セルフテストは sandbox の外で実行する。

## Launch

1. `verify.sh build` で各アプリを debug 構成でビルドする。`build/Grove.app`、`build/Grove Capture.app`、`build/Grove Clip.app`、`build/Grove Note.app`、`build/Grove Switch.app` ができる。release ビルドにはセルフテストが入らない。
2. 各セルフテスト（`hub` `clip` `note` `switch` `editor` `overlay`）は実行ファイルを直接起動し、完了のログ行を待ってから自分で起動したプロセスだけを止める。サーバーのように起動したままにはしない。
3. 準備完了の合図はログ行。`hub-selftest: done`、`clipboard-selftest: done`、`note-selftest: done`、`switch-selftest: done`、`selftest: annotations=`、`overlay-selftest: result=` のいずれかが出れば、その機能は最後まで動いている。

データの隔離:

- Grove（ハブ）は固定の仮想データと一時的な UserDefaults スイートを使い、インストール済みアプリ・共有設定・ネットワークには触れない。

- Grove Clip は `GROVE_CLIP_CLIPBOARD_DIR` で履歴の保存先を証拠ディレクトリへ移し、専用のペーストボード `dev.local.groveclip.selftest` を使う。利用者のクリップボードと履歴には触れない。旧データ移行もこの変数があると飛ばす。
- Grove Note は `GROVE_NOTE_DIR` でメモの保存先を証拠ディレクトリへ移し、一時的な UserDefaults スイートを使う。利用者のメモやウィンドウ位置・前回開いたメモには触れない。
- Grove Switch は固定の仮想ウィンドウ一覧と一時的な UserDefaults スイートを使い、アクセシビリティ・画面収録の許可や実ウィンドウには触れない。
- Grove Capture には保存先の差し替えがない。デモ画像のファイルは本物のキャッシュ `~/Library/Caches/dev.local.grovecapture/Captures` に残る（3 日で消える）。
- 設定（UserDefaults）は両アプリともインストール済みのものと共有する（バンドル ID が同じ `dev.local.grovecapture` と `dev.local.groveclip`）。エディタの装飾は最後に使った設定から、Clip の記録の on/off も利用者の設定から読む。

## Doctor

```bash
.claude/skills/verify-grove/verify.sh doctor
```

確かめる内容: 両アプリのバイナリがあり DEBUG ビルドであること、`Sources` が各バイナリより新しくないこと、Grove Capture にマイクの entitlement があること、Grove Clip の記録設定がオフになっていないこと、前回の検証で起動したプロセスが残っていないこと。動いている Grove のプロセスも一覧で出す。`/Applications` のインストール済みの Grove が動いているのは正常。

警告が一つでもあれば `doctor: N warning(s)` で終了コード 1 になる。`doctor: ok` が出るまで直してから進む。

## Drive

機能ごとの手順は [features/README.md](features/README.md) の地図に従う。

| コマンド | 機能 | 所要 |
| --- | --- | --- |
| `verify.sh hub` | ハブのダッシュボード描画（権限・衝突・更新表示）とメニュー構成 | 約 1 秒 |
| `verify.sh clip` | クリップボード履歴の取り込みとパネル表示 | 約 11 秒 |
| `verify.sh note` | メモの入力・Markdown 装飾・切り替え・デバウンス保存・スナップショット | 約 2 秒 |
| `verify.sh switch` | ウィンドウスイッチャーの選択遷移とカード描画・スナップショット | 約 1 秒 |
| `verify.sh editor` | 注釈エディタの描画と書き出し | 約 3 秒 |
| `verify.sh overlay` | 範囲選択オーバーレイ | 約 4 秒 |
| `verify.sh recording-check` | 人が録画した最新ファイルの音声トラック | 即時 |

`clip` と `overlay` は画面にパネルやオーバーレイを数秒出す。利用者が画面を使っているときは一言断ってから走らせる。

## Evidence

各実行は `build/verify/<日時>-<コマンド>/` に証拠を残す。`build/` は `.gitignore` 済み。

- ログ: `<コマンド>.log`。完了の行と、そこに出る値（取り込んだ種類、注釈の一覧など）が証拠になる
- 副作用: `hub` は `hub-dashboard.png`、`clip` は `clipboard/history.json` と `clipboard/images/`、`note` は `notes/*.md` と `note-panel.png`、`switch` は `switch-panel.png`、`editor` は `editor-export.png`、`recording-check` は録画ファイルのコピーと `afinfo.txt`
- 画像は Read で開いて目で確かめる。ログの値と画像の中身が合っていることまで見る

証明の基準:

- セルフテストはツール選択などをモデルの値で直接切り替えるが、描画と入力処理は実際のビューに合成マウスイベントを流している。ツールバーのボタンやホットキーを押した経路は確かめていないので、報告ではそう書く
- ホットキー、実画面のキャプチャ、録画、マイクを変えた場合は、セルフテストでは証明にならない。[画面録画](features/screen-recording.md) の手順で人に操作してもらう

## Cleanup

```bash
.claude/skills/verify-grove/verify.sh cleanup
```

`build/verify/pids` に記録した PID のうち、コマンドがこのリポジトリの `build/Grove` を指すものだけを止める。PID が別のプロセスに再利用されていても止めない。プロセス名で kill しない（インストール済みの Grove を巻き込む）。セルフテストが失敗やタイムアウトで終わった場合も、そのプロセスは止めてから終了する。証拠の `build/verify/` は消さない。

## Helpers

- `verify.sh`: 上のサブコマンドをすべて持つ。テスト画像 `build/verify/fixture.png` はアプリアイコンから `sips` で作り、以降は使い回す
