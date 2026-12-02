# 注釈エディタ

Grove Capture のエディタで、撮影した画像に背景や影を付け、矢印、矩形、マーカー、モザイク、番号バッジなどの注釈を描き、選択して動かし、画像として書き出す。

## Sub-features

- `editor-open`: 撮影した画像をエディタで開く
- `editor-draw`: 矢印、矩形、マーカー、モザイク、番号バッジを描く
- `editor-step-number`: 番号バッジが置いた順に 1、2 と増える
- `editor-select-move`: 選択ツールで注釈をつかんで動かす
- `editor-export`: 背景と注釈を合成した PNG を書き出す

## How to get to it (user POV)

- 撮影直後のクイックアクセスのカードで「編集」を押す
- メニューバーの Grove Capture から画像ファイルを開く
- エディタ内でツールバーか単キー（A 矢印、R 矩形、H マーカー、B モザイク、N 番号、V 選択）でツールを選ぶ

## Driving it with verify.sh

Preconditions:

- `verify.sh doctor` が `doctor: ok` を返す
- 画面収録の許可は要らない（テスト画像を撮影済みの画像として読み込む）

- **開いて描く.** `verify.sh editor` を実行する。ログに `selftest: annotations=["arrow", "rectangle", "highlight", "pixelate", "step", "step"]` が出る。
- **選択と移動.** 同じログ行に `selected=true` が出る。
- **書き出し.** `build/verify/<日時>-editor/editor-export.png` を Read で開く。赤い矢印、青い矩形、黄色のマーカー、モザイク、赤い番号バッジ 1 と 2 が見える。装飾が既定値なら、グラデーションの背景と、角丸と影の付いた画像も見える。
- **描画の変更.** 注釈の見た目を変えた場合は、変更前の書き出しを残しておき、変更後と並べて比べる。

## Gotchas

- ツールの切り替えはモデルの値を直接変えている。ツールバーのボタンと単キーの経路は確かめていない
- デモ画像のファイルは本物の撮影キャッシュ `~/Library/Caches/dev.local.grovecapture/Captures` に残る。3 日で消える。インストール済みの Grove Capture の履歴はメモリ上にあるので、そこには出ない
- 背景、角丸、影は、インストール済みの Grove Capture と共有する設定の「最後に使った装飾」から取る。上の見た目は既定値のとき。違って見えたら `defaults read dev.local.grovecapture` で装飾の設定を確かめる
- `canvas not found` が出たら、エディタのウィンドウ構成が変わってキャンバスを見つけられていない。セルフテスト側を直す
- 起動時にホットキーを登録するので、インストール済みの Grove Capture とキーが重なる。検証中にホットキーを押さない
