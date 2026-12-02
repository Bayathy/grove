# Grove の検証地図

Grove の利用者向けの動作を確かめるときの手順の元。アプリを動かす前にこの索引を読み、該当する機能のファイルを手順として使う。

## 前提

- `verify.sh build` で debug ビルドを作り、`verify.sh doctor` が警告なしで `doctor: ok` を返していること
- `build`、`doctor`、セルフテストは Claude Code の sandbox の外で実行する
- インストール済みの Grove（`/Applications`）は動いたままでよい。止めない

## 操作の約束

- 各手順は `verify.sh` のサブコマンドで起動し、完了のログ行で判定する。固定の sleep で待たない
- この検証で起動したプロセス以外には触れない
- 失敗したら `verify.sh cleanup` を実行してからやり直す

## 証明と未確認の報告

- ログの完了行と、副作用のファイル（履歴 JSON、書き出し PNG、録画ファイル）を両方示す
- 画像は開いて中身を確かめる
- セルフテストが通らない経路（ツールバー、メニュー、ホットキー、実画面）は確かめていないと書く。別の経路で通ったことを、その経路の確認として報告しない

## 機能ファイルの形

各ファイルは H1 の題と、利用者から見た動作の段落で始まり、次の四つの H2 をこの順で持つ。`Sub-features`、`How to get to it (user POV)`、`Driving it with verify.sh`、`Gotchas`。

## 機能

- [ハブとダッシュボード](./hub.md): Grove のメニューバー集約、ツール一覧と権限・ショートカット管理、アップデート確認と導入
- [クリップボード履歴](./clipboard-history.md): Grove Clip の取り込み、種類の判定、パスワードの除外、重複の扱い、パネル表示
- [メモ](./note.md): Grove Note のフローティングパネル、Markdown のライブ装飾、メモ切り替え、デバウンス保存
- [ウィンドウ切り替え](./window-switcher.md): Grove Switch の ⌥Tab スイッチャー、MRU 順・サムネイル表示、同一アプリ内のウィンドウ切り替え
- [注釈エディタ](./editor-annotations.md): Grove Capture のエディタでの注釈の描画、選択と移動、書き出し
- [範囲選択](./region-selection.md): 撮影前の範囲選択オーバーレイとキャンセル
- [画面録画](./screen-recording.md): 録画、マイクとシステム音声。人の操作が要る
