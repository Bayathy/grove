# メモ

Grove Note は任意のアプリの上にフローティングパネルとして現れ、Markdown を記号を残したままライブ装飾しながら複数のメモを書ける。もう一度ホットキーまたは Esc を押すとパネルが閉じ、元のアプリへそのまま入力が戻る。

## Sub-features

- `note-panel`: 非アクティブ化パネルを前面に浮かせ、位置・大きさと前回開いたメモを覚える（ピン留め解除時は通常レベルへ落とす）
- `note-markdown`: TextKit 2 の `NSTextView` で見出し・太字・斜体・インラインコード・コードブロック・リンク・リスト・チェックボックス・引用を記号を残したまま装飾する
- `note-list-checkbox`: `[ ]`/`[x]` のクリック切り替えと、リスト行での Enter による行頭記号の継続・空項目での解除
- `note-switch-search`: ⌘N 新規作成、⌘P 検索・切り替えオーバーレイ、⌘[ / ⌘] 更新順の前後移動、⌘⌫ 削除と直後の ⌘Z 復元
- `note-persist`: `<dir>/<uuid>.md` の 1 ファイル 1 メモを 300ms デバウンスで原子的に保存する

## How to get to it (user POV)

- ⌃⌥N（設定で変更可）でフローティングパネルを開閉する
- メニューバーの Grove Note のメニューから「メモを開く」または「新規メモ」を選ぶ
- 入力中に Esc でパネルを閉じる

## Driving it with verify.sh

Preconditions:

- `verify.sh doctor` が `doctor: ok` を返す

- **TextKit 2 と装飾・チェックボックス.** `verify.sh note` を実行する。ログに `note-selftest: openMs=... textKit2=true checkboxToggled=true switchedBack=true noteCount=2` と `note-selftest: runs=[...]` が出力され、見出し・太字・斜体・インラインコード・コードブロック・リンク・リスト・チェックボックス・引用の各種類が検出され、チェックボックスのクリック反転も通っている。
- **切り替えとデバウンス保存.** 1 件目に Markdown サンプルを入力し、2 件目を作成・入力してから 1 件目へ切り戻す。300ms デバウンス後に `build/verify/<日時>-note/notes/` 配下に 2 件の `<uuid>.md` が書き出され、ログの `files=[...]` に出る。
- **スナップショット.** `build/verify/<日時>-note/note-panel.png` が書き出され、ログに `note-selftest: done` が出る。画像を Read で開き、記号を残したライブ装飾とパネルのレイアウトを目視で確かめる。

## Gotchas

- セルフテストはホットキーを登録しない。⌃⌥N での開閉や前面アプリへのフォーカス復帰は人の操作で確かめる
- 日本語 IME の変換中（未確定文字列がある間）に装飾を当て直さず、確定後に反映される動作は人の操作で確かめる
- リスト行の Enter 補完、⌘P 検索オーバーレイ、⌘⌫→⌘Z の取り消しは単体テストと手動操作で確かめる（セルフテストでは NSTextView の `insertText`、チェックボックスのクリック反転、メモ切り替え・デバウンス保存・描画までを通す）
- `GROVE_NOTE_DIR` を付けずに起動すると本物の保存先 `~/Library/Application Support/Grove Note/Notes` を使う。手動でセルフテストを走らせるときも必ず一時ディレクトリを指定する
