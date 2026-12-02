# クリップボード履歴

Grove Clip はコピーされたテキスト、リンク、画像、ファイルを記録し、フローティングパネルから選んで貼り付けられるようにする。パスワードマネージャーが記録しない印を付けた内容は保存しない。

## Sub-features

- `clip-capture`: ペーストボードの変更を 0.5 秒のポーリングで拾い、履歴に加える
- `clip-kinds`: テキスト、リンク、画像、ファイルを種類ごとに判定する
- `clip-concealed`: `org.nspasteboard.ConcealedType` 付きの内容を保存しない
- `clip-dedupe`: 同じ内容のコピーは先頭へ移るだけで件数は増えない
- `clip-persist`: 履歴を `history.json` と画像ファイルに書き出す
- `clip-panel`: パネルを前面アプリを切り替えずに表示する

## How to get to it (user POV)

- 任意のアプリでコピーする
- ⌃⌥V（設定で変更可）でパネルを開く
- メニューバーの Grove Clip のメニューから開く

## Driving it with verify.sh

Preconditions:

- `verify.sh doctor` が `doctor: ok` を返す（Grove Clip の記録設定がオンであることも含む）

- **取り込みと種類.** `verify.sh clip` を実行する。ログに `clipboard-selftest: kinds=["link", "text", "image", "files", "text"] count=5` が出る。入力は SQL 文、URL、画像ファイル、PNG データ、パスワード、メモ、URL の再コピーの 7 回。
- **パスワードの除外.** 同じログ行に `concealedSkipped=true` が出る。
- **重複.** 7 回コピーして `count=5` で、先頭が `link`（最後に再コピーした URL）になっている。
- **保存.** `build/verify/<日時>-clip/clipboard/history.json` に 5 件あり、`clipboard/images/` に画像と `.thumb.png` がある。`history.json` に `secret-password` が含まれないことを grep で確かめる。
- **パネル.** ログに `clipboard-selftest: done` が出るまでの 5 秒間、パネルが画面に出ている。パネルの見た目を変えた場合は、この間に人に見てもらうか、スクリーンショットを頼む。

## Gotchas

- セルフテストはホットキーを登録しない。⌃⌥V の動作は確かめていない
- Enter での自動貼り付けにはアクセシビリティの許可が要り、セルフテストでは確かめられない
- `GROVE_CLIP_CLIPBOARD_DIR` を付けずに起動すると、本物の履歴に書き込み、旧データの移行も走る。手で起動するときも必ず付ける
- 取り込みは 0.5 秒のポーリングに 0.25 秒の tolerance が付いていて、間隔は最大 0.75 秒まで延びる。それより短い間隔で書き込むと取りこぼすことがある。セルフテストは 0.7 秒間隔
- 記録の on/off はインストール済みの Grove Clip と共有する設定から読む。オフだと取り込みは 0 件になる。`doctor` がこれを警告する
