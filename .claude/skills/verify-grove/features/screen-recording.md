# 画面録画

Grove Capture は範囲かウィンドウを選び、3 秒のカウントダウン後に MP4 で録画する。設定でカーソル表示、クリック強調、マイク、システム音声を切り替えられる。マイクが拒否されていても映像だけは録る。

## Sub-features

- `record-start-stop`: 録画を始めて止め、MP4 を残す
- `record-microphone`: マイクの音声を録画に入れる。初回は許可のダイアログが出る
- `record-system-audio`: システム音声を録画に入れる
- `record-gif`: 録画後に GIF へ変換する

## How to get to it (user POV)

- ⌃⌥R（設定で変更可）で開始し、もう一度押すかメニューバーの停止ボタンで止める
- 設定の「マイク音声」「システム音声」のトグル

## Driving it with verify.sh

Preconditions:

- `verify.sh doctor` が `doctor: ok` を返し、Grove Capture のマイク entitlement の警告が出ていない
- 録画するアプリ（インストール済みか `build/` のもの）に画面収録の許可がある。アドホック署名は再ビルドで変わるので、許可を付け直す必要がある
- この機能には自動の経路がない。人に次の操作を頼む

- **マイクの確認を頼む.** 人に、Grove Capture の設定で「マイク音声」をオン、「システム音声」をオフにし、⌃⌥R で数秒録画して話しかけてから止めてもらう。初回はマイクの許可ダイアログが出て、許可する。
- **ファイルを調べる.** 録画が終わったら `verify.sh recording-check` を実行する。`audio: present` と `Data format` の行が出る。システム音声をオフにしているので、この音声はマイクのもの。
- **音声なしの確認.** マイクをオフにして同じ手順で録ると `audio: none` が出る。
- **証拠.** `build/verify/<日時>-recording-check/` に録画のコピーと `afinfo.txt` が残る。

## Gotchas

- マイクとシステム音声を両方オンにすると、`audio: present` はどちらの音か区別できない。マイクを確かめるときはシステム音声をオフにする
- Hardened Runtime で署名しているので、`com.apple.security.device.audio-input` がないとダイアログも出ずにマイクが拒否され、映像だけの録画になる。`doctor` がこの entitlement を確かめる
- `recording-check` はキャッシュの最新の録画を見る。人が録ったものか、更新時刻を出力で確かめる
- GIF 変換は自動で確かめる手段がない
