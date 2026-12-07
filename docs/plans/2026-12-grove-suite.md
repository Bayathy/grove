# Grove に Switch・Note・ダッシュボードとリリース体制を足す計画

## 変わること

Grove に三つのアプリと、配布の仕組みが加わる。

| 追加するもの | 役割 |
| --- | --- |
| Grove Switch | ⌥Tab を押したまま Tab で、ウィンドウのサムネイルから切り替える。アプリ単位ではなくウィンドウ単位 |
| Grove Note | ホットキーで最前面に出る小さなメモ。Markdown をその場で整形し、複数のメモを検索して切り替える |
| Grove（ダッシュボード） | 各ツールの起動状態、許可、ショートカットを一画面で見て変える。更新の確認と導入もここから |
| リリース体制 | タグを push すると CI が検証・ビルドし、GitHub Releases に .pkg を置く |

## 決定事項

2026-12-03 に決めたこと。

| 項目 | 決定 | 計画への影響 |
| --- | --- | --- |
| 実装の担当 | Gemini（`agy`、`gemini-4-neon-xhigh`）。設計とレビューは Claude | 単位ごとに Gemini へ渡し、Claude が差分と検証結果を確かめてから次へ進む |
| 署名 | 自己署名の証明書 | 証明書を作るスクリプトを置き、ローカルと CI で同じ証明書を使う。更新しても許可は保たれる。他人の Mac では初回にシステム設定の「このまま開く」が要る |
| バンドル ID | `dev.local.*` のまま | 移行処理は書かない。新しいアプリも `dev.local.grove<名前>` にする |
| ダッシュボード | メニューバーを Grove に集約 | Grove が動いている間、各ツールは自分のアイコンを隠す。Grove のメニューから各ツールの操作を呼ぶ |

アプリを一つ足すたびに `Package.swift`、`build-app.sh`、`build-installer.sh`、`Distribution.xml`、`installer/scripts/` の五か所を手で書き足している。三つ足す前に、アプリの一覧を一か所にまとめる。

ショートカットは各アプリが自分の UserDefaults に保存していて、Grove のアプリ同士の衝突を検出できない。全アプリが読み書きする保存先へ移す。

## 着地順と依存関係

```mermaid
flowchart LR
  A[土台: アプリ一覧と版の一元化] --> B[リリース]
  A --> C[共有設定]
  A --> N[Grove Note]
  A --> S[Grove Switch]
  C --> D[ダッシュボード]
  B --> D
  C -.衝突検出に参加.-> N
  C -.衝突検出に参加.-> S
```

| 単位 | 待つもの | 触るファイル |
| --- | --- | --- |
| 土台 | なし | `scripts/`、`installer/`、`Resources/*/Info.plist`、`VERSION`、`.github/workflows/ci.yml` |
| リリース | 土台 | `.github/workflows/release.yml`、`scripts/`、README |
| 共有設定 | 土台 | `Sources/GroveKit/`、`Tests/GroveKitTests/` |
| Grove Note | 土台 | `Sources/GroveNote/`、`Resources/GroveNote/`、`Package.swift`、アプリ一覧 |
| Grove Switch | 土台 | `Sources/GroveSwitch/`、`Resources/GroveSwitch/`、`Package.swift`、アプリ一覧 |
| ダッシュボード | リリース、共有設定 | `Sources/Grove/`、`Resources/Grove/`、`Package.swift`、アプリ一覧、各アプリの `MenuBarExtra` |

Note と Switch は土台のあと並行に進められる。共有設定より先に着地した場合は、共有設定の単位で両アプリも新しい保存先へ移す。

操作が変わる単位（Note、Switch、ダッシュボード）は、マージ前に操作して確かめてもらう。

## 土台: アプリ一覧と版の一元化

- [ ] 依存: なし
- [ ] `apps.tsv`（実行ファイル名、表示名、バンドル ID、インストーラの説明）を置き、`build-app.sh` と `build-installer.sh` はこの表を回す
- [ ] `Distribution.xml` の choice と pkg-ref を表から生成する。BetterSS の終了・削除の choice は固定のまま残す
- [ ] 版はリポジトリ直下の `VERSION` 一つにする。`build-app.sh` が各 Info.plist の `CFBundleShortVersionString` に書き込み、`CFBundleVersion` には `git rev-list --count HEAD` を入れる
- [ ] Swift 側にも同じ一覧を `GroveKit.GroveTool` として持ち、`apps.tsv` と一致するかを確かめるテストを置く（ダッシュボードが使う）
- [ ] `.github/workflows/ci.yml`: push と PR で `swift test` と `build-installer.sh` を macOS ランナーで走らせる
- [ ] 結果: アプリを足す作業が `apps.tsv` に一行、`Package.swift` に一ターゲット、`Resources/<名前>/` の三点で済む
- [ ] 単体: `swift test` が通る
- [ ] 実物: 生成した pkg を `pkgutil --expand` で展開し、choice と pkg-ref が変更前の 0.2.0 と同じであることを diff で確かめる。インストール画面のカスタマイズに Capture と Clip が出る
- [ ] 性能: なし

## リリース

- [ ] 依存: 土台
- [ ] `scripts/create-signing-cert.sh`: 自己署名のコード署名用証明書「Grove Self-Signed」をログインキーチェーンに作る。信頼設定は付けない（codesign は未信頼の自己署名証明書でも署名でき、許可はリーフ証明書のハッシュで保たれることを 2026-12-03 に確かめた）。すでにあれば何もしない。CI 用に .p12 を書き出す手順も出力する
- [ ] `build-app.sh` は `GROVE_SIGN_IDENTITY` がなければ「Grove Self-Signed」を探して使い、見つからなければアドホックで続けて警告を出す
- [ ] `v*` タグの push で `release.yml` が動く。タグと `VERSION` が違えば失敗させる
- [ ] CI は Secrets の .p12 を一時キーチェーンに読み込んで同じ証明書で署名する。Secrets がなければアドホックで続け、リリースノートにそう書く。公証はしない
- [ ] GitHub Release に `Grove-<版>.pkg` と SHA-256 を置く。ノートは前のタグからのコミット件名で作る
- [ ] 結果: `git tag v0.3.0 && git push --tags` だけで、ダウンロードできる pkg が Release に並ぶ
- [ ] 単体: なし（スクリプトは `shellcheck` を通す）
- [ ] 実物: ローカルで二回ビルドし、`codesign -d -r-` の designated requirement が二回とも同じ証明書を指す。試しのタグ（`v0.2.1-rc.1`、プレリリース扱い）で Release が作られ、ダウンロードした pkg を入れて両アプリが起動する
- [ ] 性能: なし

## 共有設定

- [ ] 依存: 土台
- [ ] 全アプリが読み書きする UserDefaults のスイート `<ID の接頭辞>.shared` を GroveKit に置く。サンドボックスのないアプリなので App Group の entitlement は要らない（`group.` で始まる名前にすると macOS 15 以降で確認ダイアログが出るので使わない）
- [ ] ショートカットの保存先をこのスイートへ移し、キーを `hotKey.<バンドル ID>.<操作 ID>` にする。既存の値は初回起動で移す
- [ ] `HotKeyCenter.conflict` はスイート全体を見て、別アプリの操作との衝突も返す。設定画面は衝突相手のアプリ名を出す
- [ ] ショートカットの操作の定義（ID、表示名、既定のキー）を各アプリから `GroveKit.GroveTool` の一覧へ移す。ダッシュボードがほかのアプリの操作を知るため
- [ ] ショートカットは ⌃ か ⌥、または ⌘⇧ の両方を含む組み合わせを受け付ける（⌘ だけ・⇧ だけは不可）
- [ ] `com.apple.symbolichotkeys` から macOS のスクリーンショット用ショートカット（ID 28/29/30/31/184）の有効状態を読み取り、重なる場合は OS 側が優先される注記とシステム設定を開くボタンを出す（設定自体は書き換えない）。有効なあいだは記録欄にキーが届かないため、Capture の設定とダッシュボードに「macOS のスクリーンショット」の有効・無効と設定を開くボタンを出す
- [ ] 各アプリは URL スキーム `grove-<名前>://action/<操作 ID>` で操作を受け付ける。呼ぶ側は `NSWorkspace.OpenConfiguration.activates = false` で開く（Clip のように前面アプリを保ったまま動く操作があるため）。アプリが止まっていれば OS が起動する
- [ ] 各アプリは起動時と許可の変化時に、自分の状態（版、許可の有無、登録に失敗したキー）をスイートへ書く。変化は `DistributedNotificationCenter` で知らせる
- [ ] 結果: Capture の設定で ⌃⌥V を押すと「Grove Clip のクリップボード履歴と重なっています」と出て受け付けない
- [ ] 単体: 移行と、アプリをまたぐ衝突検出のテスト（一時スイートを使う）。`com.apple.symbolichotkeys` の解析と、記録欄の注記の優先順位のテスト
- [ ] 実物: 二つのアプリを起動し、片方でキーを変えるともう片方の設定画面の衝突表示が変わる。verify-grove の doctor にスイートの確認を足す
- [ ] 性能: なし

## Grove Note

Raycast Notes の操作感を目標にする。

- [ ] 依存: 土台
- [ ] データ: `Note { id: UUID, body: String, updatedAt: Date }`。題名は本文の一行目から作る。保存は `~/Library/Application Support/Grove Note/Notes/<id>.md` の一ファイル一メモで、索引は持たない（ファイルが正）。書き込みは 300ms まとめてから原子的に置き換える
- [ ] ウィンドウ: Clip と同じ非アクティブ化パネル。⌃⌥N で出し入れし、出している間は前面に浮く。位置と大きさ、最後に開いたメモを覚える。ピン留めを外すとほかのウィンドウの後ろへ回れる
- [ ] 編集: NSTextView（TextKit 2）で、見出し、強調、リスト、チェックボックス、コード、リンクを記号を残したまま装飾する。`- [ ]` はクリックで切り替える。リストの中で Enter を押すと次の行頭記号を補う。日本語入力の変換中は装飾を当て直さない
- [ ] 操作: ⌘N 新規、⌘P でメモを検索して切り替え、⌘⌫ で削除（取り消し可）、⌘[ ⌘] で前後のメモ
- [ ] Capture と Clip から「Note に送る」（画像はメモの隣のフォルダへ置いて Markdown のリンクで挿入）は、ここでは作らない。Note が使われてから決める
- [ ] 結果: どのアプリの上でも ⌃⌥N で今日のメモが出て、打ってすぐ ⌃⌥N で消え、元のアプリに入力が戻る
- [ ] 単体: 題名の取り出し、Markdown の装飾範囲の計算、保存のまとめと原子的な置き換え
- [ ] 実物: DEBUG のセルフテスト（`GROVE_NOTE_SELFTEST`）で、パネル表示、入力、装飾、保存ファイルの中身を証拠に残す。verify-grove に `note` を足す。日本語入力の確定前後は人に操作してもらう
- [ ] 性能: ホットキーからパネル表示まで。メモ 1,000 件で 100ms 以内を合格とする。ログの時刻差で測る

## Grove Switch

AltTab の操作感を目標にする。

- [ ] 依存: 土台
- [ ] 試作で先に確かめる（本実装の前に捨てる前提で作る）
  - [ ] ⌥ を離したことを取りこぼさないか。CGEventTap と、パネルのローカル監視の二案を比べる
  - [ ] ScreenCaptureKit で 20 ウィンドウのサムネイルを取る時間
  - [ ] AX の要素から CGWindowID を得る私的 API `_AXUIElementGetWindow` が macOS 27 で動くか
- [ ] データ: `WindowEntry { windowID: CGWindowID, pid: pid_t, appName, title, isMinimized, isHidden, lastActivated: Date }`。並びは最近使った順で、アプリの切り替えとフォーカスしたウィンドウの変化を AX の通知で追って保つ
- [ ] 操作: ⌥Tab で開いて次を選び、Tab と ⇧Tab と矢印で移り、⌥ を離すと切り替える。Esc で取り消し。マウスのホバーとクリックも効く。開いている間、W でウィンドウを閉じ、M で最小化、Q でアプリを終了
- [ ] 表示: まずアイコンと題名で即座に出し、サムネイルは取れたものから差し込む。最小化・非表示のウィンドウも出す（薄く表示）
- [ ] 許可: アクセシビリティと画面収録。未許可のときは、足りない許可とシステム設定を開くボタンだけをパネルに出す
- [ ] 設定: トリガーのキー、全 Space か今の Space だけか、表示しないアプリ
- [ ] 結果: ⌥Tab を押したまま Tab 二回で、二つ前に使ったウィンドウ（別アプリでも同じアプリの別ウィンドウでも）が前面に来る
- [ ] 単体: 最近使った順の並べ替え、除外の判定、キー入力からの選択位置の遷移
- [ ] 実物: ホットキーと許可が要るため、セルフテストは並びと描画まで。⌥Tab の切り替えは人に操作してもらい、手順を `features/window-switcher.md` に書く
- [ ] 性能: ⌥Tab からパネル表示まで。ウィンドウ 30 枚で 50ms 以内（サムネイルを除く）。開いていない状態で CPU 使用率が 1% 未満

## ダッシュボード

- [ ] 依存: リリース、共有設定
- [ ] 画面: 各ツールの行に、導入の有無、版、起動中か、許可の状態。ログイン時の起動はツールごとには持たず、Grove 自身のログイン起動と「起動時にツールも起動する」で代える（ほかのアプリのログイン項目は SMAppService から読めないため）。行から起動・終了・設定を開く
- [ ] ショートカット: 全ツールの操作を一つの表に並べ、ここで変えられる。アプリをまたぐ衝突は赤で出す。変更は共有設定へ書き、対象アプリは通知を受けて登録し直す
- [ ] 更新: GitHub Releases の最新版と比べ、新しければ pkg を落としてインストーラを開く。入っていないツールもここから入れる
- [ ] メニューバーの集約: Grove のアイコン一つのメニューに、ツールごとの見出しと操作（ショートカットの表記付き）を並べ、URL スキームで呼ぶ。各ツールは Grove の起動と終了を `NSWorkspace` の通知で知り、Grove が動いている間は `MenuBarExtra(isInserted:)` で自分のアイコンを隠す。Grove を終了すれば各ツールのアイコンが戻る
- [ ] 例外: Capture の録画中は、停止を一押しでできるよう Capture のアイコン（停止アイコンのみ。文字入りのラベルはメニューバーの再レイアウトが止まらなくなるため使わない）を出す
- [ ] ダッシュボードのウィンドウは Grove のメニューの「ダッシュボード…」から開く
- [ ] 結果: Grove を開くと四つのツールの状態が一画面で分かり、キーの衝突をそこで直せる
- [ ] 単体: 版の比較、Release の応答の読み取り（固定の JSON から）
- [ ] 実物: Grove を起動すると Capture と Clip のアイコンが消え、終了すると戻る。Grove のメニューからクリップボード履歴を開き、前面アプリへ貼り付けられる。Clip を止める・起動すると表示が 1 秒以内に変わる。ダッシュボードでキーを変えると Clip のメニューの表記が変わる。古い版を入れた状態で更新を押し、新しい版が入る
- [ ] 性能: なし

## 未確定のまま残るもの

- Switch の ⌥ 離しの検出方式と、私的 API が使えるかは試作まで分からない
- 自己署名なので、他人の Mac では初回にシステム設定の「このまま開く」が要る
- Note の Markdown 装飾は、日本語入力との組み合わせを人の操作でしか確かめられない
