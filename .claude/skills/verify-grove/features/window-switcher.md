# ウィンドウ切り替え

Grove Switch は ⌥Tab を押したまま Tab や矢印キーで最近使った順のウィンドウカードを選び、⌥ を離した瞬間に選択中のウィンドウ（同じアプリの別ウィンドウを含む）へ切り替える。最小化・非表示のウィンドウも薄く表示され、開いたまま W で閉じる・M で最小化・Q でアプリ終了ができる。

## Sub-features

- `switch-event-tap`: `CGEventTap` でトリガー（既定 ⌥Tab）を検出し、表示中は Tab / ⇧Tab / 矢印 / Esc / Enter / W / M / Q を横取りし、トリガー修飾キーの解放で確定する
- `switch-mru-enum`: `CGWindowListCopyWindowInfo` と AX（`_AXUIElementGetWindow`）で最小化・非表示を含むウィンドウを集め、`NSWorkspace` / `AXObserver` の通知による MRU 順で並べる
- `switch-thumbnails`: パネルをアイコンと題名で即座に出し、ScreenCaptureKit（`SCScreenshotManager`）で小さなサムネイルを並列取得して届いたものから差し替える
- `switch-permissions`: アクセシビリティまたは画面収録が未許可のときは、不足している許可名とシステム設定を開くボタンだけをパネルに出す
- `switch-settings-url`: トリガーキー変更、現在のスペースのみ、除外アプリ、ログイン時起動の設定と、`grove-switch://action/switchWindows` によるスティッキー起動

## How to get to it (user POV)

### 権限の確認（初回のみ）

1. `build/Grove Switch.app`（または `/Applications/Grove Switch.app`）を起動する
2. 許可が足りない状態でメニューバーから「ウィンドウを切り替える」を開くと、不足している許可（アクセシビリティ・画面収録）と「システム設定を開く」ボタンだけがパネルに出ることを確かめる
3. システム設定 › プライバシーとセキュリティ の「アクセシビリティ」と「画面収録とシステムオーディオ録音」で Grove Switch を許可する（画面収録の変更後は再起動が必要な場合がある）

### ⌥Tab と同一アプリ内のウィンドウ切り替え（実機確認）

1. 同じアプリ（例: Terminal や Safari）でウィンドウを 2 枚（A・B）開き、別のアプリ（例: Finder）のウィンドウ C も開く。A → B → C の順にクリックして MRU 順を作る
2. ⌥ を押したまま Tab を 1 回押す。ポインタのある画面の中央にパネルが即座に開き、先頭が C、初期選択が直前の B になっていることを確かめる
3. そのまま Tab をもう 1 回押して A を選び、⌥ を離す。パネルが閉じて同じアプリの別ウィンドウ A が前面・フォーカスになることを確かめる
4. もう一度 ⌥Tab を押して同じアプリの B が選ばれること、⌥ を離すと A から B へ切り替わることを確かめる
5. ⌥Tab で開いたまま ⇧Tab・矢印キー・マウスホバーで選択が移ること、Esc で切り替えず閉じること、最小化したウィンドウが薄く表示されて選べば元に戻ることを確かめる
6. ⌥Tab で開いたまま W でウィンドウを閉じる・M で最小化・Q でアプリ終了が効くことを確かめる
7. メニューバーの「ウィンドウを切り替える」または `open grove-switch://action/switchWindows` でスティッキーモードが開き、修飾キーを離しても開いたままで Enter / クリック / Esc で確定・取り消しできることを確かめる

## Driving it with verify.sh

Preconditions:

- `verify.sh doctor` が `doctor: ok` を返す

- **選択遷移とパネル表示時間.** `verify.sh switch` を実行する。固定の仮想ウィンドウ 6 枚（同一アプリ Terminal の 2 枚、最小化 Finder、非表示 Mail を含む）でパネルを開き、ログに `switch-open-ms=...` と `open`（index 1）→ `next`（index 2）→ `next`（index 3）→ `previous`（index 2）の各ステップ、最後に `switch-selftest: done` が出る。
- **スナップショット.** `build/verify/<日時>-switch/switch-panel.png` が書き出される。画像を Read で開き、カードグリッド、アプリアイコン、題名、サムネイル、最小化・非表示カードの薄表示、選択枠のハイライトを目視で確かめる。

## Gotchas

- セルフテスト（`GROVE_SWITCH_SELFTEST`）は権限や `CGEventTap`・実ウィンドウを使わず、固定データでリデューサとパネル描画だけを確かめる。⌥Tab の押下・解放、ScreenCaptureKit の実サムネイル、同じアプリの別ウィンドウへのフォーカス切り替えは上の手動手順で人に確かめてもらう
- 50 ms の表示予算は実機で ⌥Tab を押した際の標準出力ログ `switch-open-ms=` でも確認できる
- 再ビルドでアドホック署名に落ちた場合、macOS のアクセシビリティ・画面収録の許可がリセットされる。`./scripts/create-signing-cert.sh` の自己署名証明書を使うと更新後も許可が保たれる
