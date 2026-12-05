# Tastile 共通 UX 設計 — Mac 先行

Status: 正本・改訂要求確定 / デザイン受入 NOT_RUN（2026-12-05 owner 差戻し）。旧候補の機能・pointer 証跡は保持するが合格ではない。[再受入契約](macos-design-acceptance.md) が必須。
Created: 2026-12-03
Owners: tastile-root（cross-client product / UX 判断）、各 client repo（platform 表現）
関連: [common-visual.md](common-visual.md)（視覚 token・素材・形状・密度・モーションの正本）、[root#141](https://github.com/tastile/tastile-root/issues/141)（リリース計画 v0.4）、[root#155](https://github.com/tastile/tastile-root/issues/155)（実行正本）、`tastile-core/docs/product/product.yaml`、`tastile-core/v1/14-read-model-and-endpoint.md` §1-1
適用した design Skills: `rebuildup/design-skills` の `interaction-state`（state graph）、`apple-hig`（platform adaptation）、`design-discipline`（意味の再構成）、`motion-system`（遷移表現）、`visual-hierarchy`（優先順位配分）。`rebuildup/aude-skills` v0.15.3 の `design-refinement` / `system-quality` / `quality-gate` を手順として適用。

## 1. 目的と範囲

Tastile の価値は「入力→予定化→実行→遅延時の再調整→継続」をユーザーが意識せず回せることにある。現行 Desktop（Windows）は tray + toast + 強制 dialog の escalation でこれを実現しているが、client ごとに UI 判断が分散し、Mac / Web への展開で再発明が起きる。

本書は **client に依存しない UX の正本** を定め、Mac を最初の実装対象として設計を実証する。Windows Desktop は正式リリースの主力であり、本書の state model と操作契約を既存実装へ写像する。Web は常駐サーフェスを持てないため、同じ state model の別 presentation として定義する。

適用範囲:

- 常駐サーフェス（Island）の存在意義、状態、遷移、操作
- 主要操作と Core command の対応
- 通知・エスカレーションの共通 policy
- オフライン・競合・stale 表示の共通 semantics
- platform 別 presentation の写像規則

適用範囲外:

- domain 計算・schedule 判断（Core が正本。client は thin client）
- 色・余白・font 等の個別 visual token（各 repo の design system が所有）
- Web の画面 IA 全体（別途 web 側 design 文書）

## 2. 設計原則

`product.yaml` の principles を UX 判断へ翻訳したもの。client 実装はこれを invariant として守る。

1. **Facts over screen state** — 画面に見える状態は Core の read model / command 結果から導く。ローカル UI state を復元根拠にしない。端末は「最後に知っている事実 + その鮮度」を表示する。
2. **Effective is Core** — 予定・残り時間・遅延・再配置の計算を client で再実装しない。表示値は API が返す投影をそのまま使う。
3. **System solves, user chooses** — 崩れた予定の再配置候補は system が出し、置き換え判断は user が行う。client は判断材料（候補・理由・影響）を同じ構造で提示する。
4. **Execution by agreement** — 実行開始・中断・完了は user の明示操作。drift（予定とのずれ）は failure ではなく fact として表示し、Decision / prompt へ戻す。
5. **Observable state graph** — UI は screenshot の集合ではなく、観測可能な state と合法な transition の graph として設計する（`interaction-state` Skill）。
6. **One authority per conflict** — 同時に成立しない presentation state の裁定者は 1 つ（§4.3）。

## 3. 常駐サーフェス「Island」

### 3.1 定義

Island は「現在の実行状態と次の一手」を常時提示し、必要時だけ展開して操作を受け付ける常駐サーフェスである。Dynamic Island の体験を参考にするが、ハードウェアの模倣ではなく **ambient → attentive → operative** の 3 段階の attention 制御を製品概念として採用する。

| 段階 | 意味 | ユーザーの認知負荷 |
| --- | --- | --- |
| ambient（常駐） | 現在状態の最小表示。作業を中断しない | ほぼゼロ（視界の端） |
| attentive（注意） | 状態変化・期限接近・prompt 発生を通知 | 低（一瞥で把握） |
| operative（操作） | 展開して主要操作を実行 | 中（明示的に開く） |

原則:

- Island は **表示と入口** であり、domain 状態の正本ではない。開いている/閉じているで予定・実行・履歴は変化しない。
- 展開はユーザーの明示操作（click、または §4.5 の連続的な pointer intent）または system の escalate 判定でのみ起きる。通過するだけの pointer・誤操作・勝手な modal 占有はしない（ただし §6 の intervention policy は例外として定義する）。
- Island が閉じていても OS 通知と本体アプリ（window）が状態を引き継ぐ。Island は体験の一部であり、唯一の窓口ではない。

### 3.2 Platform presentation

| Platform | 常駐サーフェス | 展開表現 | 状態の補助面 |
| --- | --- | --- | --- |
| macOS | ハードウェアノッチ搭載 display では **ノッチ一体型 capsule**（画面上端・ノッチ中央に flush した borderless panel）。ノッチ非搭載 display では Menu bar extra（NSStatusItem） | capsule の bottom edge を伸ばす morph（compact pill → expanded card）。card mode は status item 直下の panel | 通知センター、Dock icon なし（accessory app）、本体 window |
| Windows | System tray icon（既存 `TrayIconService`） | tray click で flyout / quick panel | Toast、既存 InterventionWindow、本体 window |
| Web | なし（ブラウザ制約） | dashboard の active card + 通知 permission | PWA 通知（将来）、メール等は対象外 |
| Android（後続） | Notification / quick settings tile | shade expanded | 既存 foreground service 方針に従う |

macOS の Island panel は Dynamic Island 同様 **compact と expanded が同じ view hierarchy の density 違い** であることを目指す。別画面への遷移ではなく、同一内容の morph として実装する（`motion-system`：状態変化に意味のある continuity を持たせる）。

### 3.3 ノッチ一体型 surface（macOS、2026-12-03 改訂）

ノッチ搭載 MacBook では、Island を **ハードウェアノッチに物理的に一体化した capsule** として実装する。menu bar extra は操作入口として残すが、常駐表現の主役はノッチ側へ移す。

- **検出**: `NSScreen.auxiliaryTopLeftArea`/`auxiliaryTopRightArea` + `safeAreaInsets.top` でノッチ矩形を取得する。外部 display・iMac・Mac mini では検出されず、status-item anchored card mode へ fallback する。
- **形状遷移**: panel の top edge は常に画面上端・ノッチ中央に固定し、**bottom edge だけが伸びる**。compact はノッチ幅 + 小さな対称 margin の pill（top corners は直角 = 画面端に flush、bottom のみ rounded）、expanded は同じ anchor から下へ広がる card。frame morph は §4.5 と common-visual §7 の即応・非対称・連続 retarget 契約で連続化し、内容は 1 つの view hierarchy の density 違いとする。
- **ネイティブ素材**: ノッチ面は bezel と同じ黒の capsule + hairline stroke（物理ノッチが不透明黒であるため、素材としても黒が正しい）。card mode は `.ultraThinMaterial` を維持する。WebView は使わない — すべて SwiftUI/AppKit の native rendering。
- **dead zone**: content は常にノッチ深さ（`safeAreaInsets.top`）より下に配置し、カメラ cutout の上に描画しない。
- **ambient 既定**: ノッチモードでは compact pill が常駐（Dynamic Island と同じ ambient presence）。hidden はユーザーの明示 dismiss のみ。card mode は従来通り click で出現。
- **操作**: status item click / capsule click で compact ⇄ expanded を巡回（click は pin を伴う明示 intent）。pointer 進入に即応して compact → expanded peek へ連続的に変形し、通過・離脱には即座に逆方向へ反応する。pin 留め中は離脱しても開いたまま。Esc・外側 click・deactivate は常に compact へ戻す。非活性 panel（`.nonactivatingPanel`）で focus を奪わない。pointer 契約の詳細は §4.3–§4.5。
- **制約**: 表示中の画面移動・ノッチ有無の動的変化は初期実装の対象外（起動時検出）。スリープ復帰後の再 anchor は実利用で確認する。

## 4. 状態モデル

### 4.1 二層構造

UI state を 2 層に分離する。混ぜない。

- **Domain phase**: Core の事実から導かれる実行状態。client は計算せず、API の投影（`/v1/active-tile`、`/v1/timeline/today`、`/v1/prompts/pending`、`/v1/sync`）を解釈して導出する。
- **Presentation state**: Island / window / dialog の開閉・密度。domain phase に影響しない。

### 4.2 Domain phase（観測可能状態）

| Phase | 観測条件（Core read model） | compact 表示 | 代表操作 |
| --- | --- | --- | --- |
| `signedOut` | 有効な session / api token なし | 「Tastile」+ sign-in 促し | sign in |
| `idle` | active execution なし、pending prompt なし、次の placement が未来 | 次の予定 or 「予定なし」 | 予定を見る、tile を開始 |
| `scheduledSoon` | 次の placement の開始が近い（閾値は設定、初期 15 分） | 「まもなく: <title> < countdown>」 | 開始を早める/確認 |
| `working` | active execution あり（pause なし） | `<title>` + 経過時間 + 状態色 | pause / finish / 完了 |
| `paused` | active execution あり（paused segment） | `<title>` + 一時停止中 | resume / finish |
| `needsDecision` | `/v1/prompts/pending` が非空 | prompt 件数 + 最優先 title | prompt を開いて resolve |
| `planConflict` | timeline item の `resolution.state` が BLOCKED/violations あり、または sync が `CONFLICT`/`STALE_REVISION` を返した | 「要確認」バッジ | conflict 詳細 → reflow/手動調整 |
| `degraded` | 最終 sync 成功から閾値超過（初期 2 分）または `/v1/health` 不良 | 「同期が古い」表示 + 最終更新時刻 | 再接続、read-only 継続 |

phase の優先順位（複数同時成立時の compact 表現）:

```
needsDecision > planConflict > working/paused > scheduledSoon > idle
```

ただし `degraded` は他 phase に **重畳表示** する（鮮度は独立した次元）。`signedOut` は全てに優先。

導出規則:

- `working`/`paused` は active execution の status から導く。break tile の実行も独立 phase を持たず `working`/`paused` に含め、title と表示ラベル（「休憩」等）で区別する。Core が break を特別扱いしない原則に従い、client も「休憩モード」という独自状態を作らない。
- `scheduledSoon` の閾値と `degraded` の閾値は user 設定可能。初期値は product 判断として上記を採用し、実利用で調整する。
- phase は **観測値** であり命令ではない。`working` 表示中に実は finish 済み、ということは sync lag で起き得る。その場合 command は `CONFLICT`/`STALE_REVISION` を返し、client は conflict として surface する（§7）。

### 4.3 Presentation state

Island の presentation は有限状態機械とする（`interaction-state` Skill の state table 方式）。pointer 操作の具体契約は §4.5 に定める。

```
hidden ──(click / hotkey / escalate)──▶ compact
compact ──(click)────────────────────▶ expanded (pinned)
compact ──(hover enter / continuous intent)──▶ expanded (peek)
expanded (peek) ──(pointer leave)────▶ compact
expanded (peek) ──(click / pin)──────▶ expanded (pinned)
expanded (pinned) ──(unpin)──────────▶ expanded (peek)
expanded ──(outside click / Esc / focus loss)─▶ compact
compact ──(panel close / app quit)───▶ hidden
```

- `hidden`: status item のみ（menu bar icon）。アイコンクリックで `compact`。
- `compact`: status item 近傍に最小パネル（phase icon + 1 行テキスト）。Dynamic Island の compact 相当。
- `expanded`: 同パネルが morph して詳細 + 操作群を表示。高さアニメーションで compact → expanded の continuity を保つ。`peek`（hover で開いた一時状態）と `pinned`（明示操作で留めた状態）は exit 挙動が user-observable に異なるため区別する。

遷移規則:

- `expanded` は同時に 1 つだけ。別 window（timeline 等）を開く場合は Island を `compact` に戻す（modal 競合の単一 authority = `IslandController`）。
- `compact`/`expanded` の切替は presentation のみ。command の enqueue / cancel は起きない。
- `pinned` は presentation state ではなく expanded の latch として扱う。pin 中は pointer 離脱で閉じない。pin 解除は peek に戻し pointer 外なら収納する。外側 click・Esc・deactivate は常に `compact` へ戻し pin を clear する（明示 dismiss は pin より優先）。
- compact ⇄ expanded の frame morph は単一の animation transaction とし、遷移途中の逆方向 event は **retarget** する。state は event 時点で即時確定し、animation completion を state authority にしない（`interaction-state` / `motion-system`）。
- パネル外 click、Esc、アプリ deactivate で `expanded → compact`。macOS の convention に従いパネルは `.nonactivatingPanel` とし、focus を奪わない。

### 4.4 Transition legality と event

| Event | 有効 state | 遷移 / 動作 |
| --- | --- | --- |
| status item click / capsule tap | hidden/compact/expanded | hidden→compact、compact→expanded pinned、expanded peek→pinned、expanded pinned→compact（toggle ではなく意図的な巡回） |
| pointer enter（Island surface） | compact | 即時可視反応を開始し、連続 intent で expanded peek へ（§4.5）。通過・exit は反転 |
| pointer enter（Island surface） | expanded peek | 現在の表示位置・速度から展開へ retarget（遷移反転） |
| pointer exit | expanded peek | 即時に収納方向へ反応し compact へ。pinned では無視 |
| pin / unpin | expanded | peek⇄pinned の latch 反転。presentation は維持 |
| hotkey（グローバル、将来） | 全て | hidden/compact→expanded pinned |
| Esc / outside click | expanded | → compact（pin clear） |
| app deactivate | expanded | → compact（pin clear、nonactivating panel の convention） |
| sync event（SSE / poll） | 全て | domain phase を再導出。presentation は維持 |
| prompt pending 0→1+ | 全て | `needsDecision` を compact 表示へ反映。intervention policy（§6）の escalate 判定へ |
| command 送信 | operative 操作時 | pending 表示 → result で確定 or conflict surface |
| connectivity 断 | 全て | `degraded` 重畳。queued command は保持 |

### 4.5 Pointer interaction contract

[Mac 再受入契約 M1–M5](macos-design-acceptance.md#m--反応とモーション必須) を必須とする。

| 規則 | 契約 |
| --- | --- |
| hover 展開 | enter で次の描画フレームを目標に意味のある小さな可視変化を開始し、連続的に peek へ移行。固定 dwell による無反応禁止 |
| 離脱収納 | peek の surface 全体から離れた時点で収納方向へ即応。固定 grace による無反応禁止。pinned は維持 |
| pin 留め | 明示操作で peek ⇄ pinned。pointer 離脱では閉じず、明示 dismiss が優先 |
| 誤展開防止 | 通過は小変位のまま反転し操作を奪わない。軌跡・hysteresis・進行量・hit region を用いる。明示 dismiss 後は exit → re-enter まで再展開抑止 |
| 遷移反転 | 表示中の位置と速度から連続 retarget。domain/state authority は animation 完了に依存しない |
| drag / scroll | drag 中の誤展開を抑制し、終了時に pointer を再評価 |

sub-element 間移動では exit しない。AppKit/SwiftUI の native pointer tracking を利用。shape/content/material/hit region を同期し、未表示部分は hit-test しない。Reduce Motion 等を維持。タイミングと曲線は比較検証から決定する。操作記録は実 frame を含み、state dump のみで代替しない。詳細の受入は再受入契約 M1–M5。domain/command semantics を変えない。

## 5. 情報階層と visual 表現

`visual-hierarchy` Skill に従い、compact / expanded で見せるものを優先順位で切る。

### 5.1 Compact（最小表示）

現在/次の活動・時間・状態を最小面積の視覚表現で示す。時間経過や状態は形状・色・アイコン・数値を適切に組み合わせ、1 行テキストの羅列を既定にしない。長い固有名や正確な数値は必要な場合に表示。詳細一覧は出さない。

### 5.2 Expanded

時間・状態を主とする視覚構成、現在の実行と直接操作、近接予定の時間関係、判断要求の影響、同期鮮度、pin、詳細面への入口を優先度に応じて構成する。固定の縦積み順序を強制しない。候補を比較し、同一事実を重複する文字で示さない。compact との morph と情報の連続性を維持する。具体的受入は [再受入契約 V1–V6](macos-design-acceptance.md)。

### 5.3 色と状態表現

- 状態色は「意味」を持つ最小限に留める: working=系統色、break=別色、attention（needsDecision/planConflict)=warning、degraded=neutral の stale 表現。
- 色覚多様性・Increase Contrast・Reduce Transparency を考慮し、色 + icon + text の冗長符号化を必須とする（`accessibility-audit` の観点を設計段階で織り込む）。
- macOS では `.nonactivatingPanel` + `NSVisualEffectView` 相当の material を chrome に限定し、content 面へ全面的な blur を敷かない（`apple-hig`：material は機能的 layer）。

## 6. 通知・エスカレーション policy

Desktop の現行 escalation（toast → unavoidable dialog）を共通 policy として抽象化する。client 固有の dialog 実装は platform に委ねる。

| Level | 条件 | 表現 | ユーザー操作 |
| --- | --- | --- | --- |
| L0 ambient | 常時 | Island compact | 一瞥 |
| L1 notify | prompt pending、予定開始接近、execution 長時間（設定値、desktop 既定 15 分） | OS 通知（macOS: UNUserNotificationCenter / Windows: toast） | 通知から Island expanded または本体へ |
| L2 attend | prompt 未解決が継続、planConflict 検出、break 終了 | Island expanded を促す表示（点滅や badge。自動展開はしない）+ 通知再送（上限付き） | Island で resolve |
| L3 intervene | 長時間放置かつ予定が崩れ続ける場合 | platform の強制 UI（Windows: 既存 InterventionWindow / macOS: 通知 + expanded 強調。全画面強制は Mac では初期採用しない） | 明示 action のみ |

原則:

- escalation は **prompt / 期限 / drift という Core の事実** に基づく。timer は表示の補助であり、判定の正本は server の prompt inbox と timeline。
- L3 の「避けられない dialog」は Windows の既存契約を維持する。Mac では同じ semantics を notification + Island で実現し、全画面占有は accessibility 上の問題が確認されるまで採用しない（要検証事項として記録）。
- 通知の頻度・文言は user 設定。既定値は Desktop 現行値を継承する。

## 7. 主要操作と command 対応

操作は Core command API に 1:1 で対応させる。client 独自の「完了」「スキップ」概念を作らない。

| UI 操作 | Core command | 備考 |
| --- | --- | --- |
| タイル/予定を開始 | `POST /v1/tiles/{id}/start` → execution start | desktop と同じ StartTile→StartExecution 系に対応する v1 command を使用 |
| 実行を一時停止 | `POST /v1/executions/{id}/pause` | `observedAt` を送る |
| 再開 | `POST /v1/executions/{id}/resume` | 同上 |
| 実行を終了 | `POST /v1/executions/{id}/finish` | 同上 |
| タイル完了 | `POST /v1/tiles/{id}/complete` | completion semantics は v1/13 に従う |
| 延期 | `POST /v1/tiles/{id}/defer` | |
| prompt への回答 | `POST /v1/prompts/{id}/resolve` | PromptResolution の数値定数を使う |
| 休憩を取る/終える | break tile の start/finish（Core は break を特別扱いしない） | UI ラベルのみ「休憩」 |
| 予定の再調整 | `POST /v1/source-tiles/{id}/reflow` (+ preview) | system 提示の候補を user が承認 |

Command 共通規約（v1/14 §1-1 を UX へ翻訳）:

- すべての command に `idempotencyKey`（UUIDv7）と `observedAt`（端末時計の操作発生時刻）を付ける。
- offline 中の command はローカルに永続記録し、再接続後に **enqueue 順で replay** する。
- `expectedRevision` 不一致・状態機械違反は `STALE_REVISION` / `CONFLICT` / `BLOCKED` として **明示的に surface** する。「確定しました」と偽らない。conflict UI は「サーバー側が先に変わった」ことを示し、最新状態の再取得 → ユーザー再操作を促す。
- replay 中・送信中は対象 object に pending 表現を出す。二重送信を UI が防ぐ（button disable + idempotencyKey）。
- LWW・履歴削除・自動 rebase は行わない。

## 8. 同期と鮮度

- 正本の変更通知は `GET /v1/sync/stream`（SSE）。切断・欠落時は `GET /v1/sync`（cursor 差分）→ 失効時は `GET /v1/sync/snapshot` で復旧（v1/14 §6）。
- SSE が使えない環境では適応的 polling に fallback する（#141 アプリケーション契約）。Island のタイマー表示・予定通知は **通信なしで成立** する範囲を維持する（確定済み予定の revision・有効期限・重複防止・変更時取消・切断時の古さ表示）。
- `degraded` phase は「最後に同期成功した時刻」を必ず表示する。鮮度不明のまま断定的な表示をしない。

## 9. Platform 写像（Mac 先行の詳細）

### 9.1 macOS（tastile-mac）

- **ノッチ搭載 display**: §3.3 のノッチ一体型 capsule を常駐サーフェスとする。compact pill は起動時から ambient 表示。`NSStatusItem` は操作入口（click で compact ⇄ expanded 巡回、right-click menu）として残し、アイコンは phase を反映する。pointer 操作は §4.5 の contract に従う（即応展開・離脱収納・pin・誤展開防止・連続反転）。
- **ノッチ非搭載 display**: `NSStatusItem` を常駐サーフェスとし、click で status item 直下の `IslandPanel`（borderless NSPanel、`.nonactivatingPanel`）を compact → expanded で morph 表示。
- いずれも SwiftUI で内容を実装し、AppKit で window 挙動を制御する。WebView は使用しない。
- グローバル hotkey は初期実装の対象外（権限・競合の検証後に追加）。
- Dock icon は出さない（`.accessory` activation policy）。
- 設定は `UserDefaults` + Keychain（session token）。API base URL は sign-in panel の「サーバー設定」から変更可能（変更時は旧 server の session を破棄）。
- auth は desktop と同じ system browser PKCE を最終形とするが、初期実装は email/password sign-in（development の `/v1/auth/signin`）+ api token 入力をサポートし、PKCE は web auth contract 確定後に接続する。

### 9.2 Windows（tastile-desktop）への写像

- Island state model（§4）はそのまま共有する。`InterventionEngine` の work/break_end/idle を domain phase へ対応付け、toast/intervention の escalation を §6 の L0–L3 へ写像する。
- tray compact = 現在の tray icon + tooltip 的な最小情報、flyout = expanded 相当。既存の `TilesWindow`/`ExecuteWindow` は「本体アプリ」側の詳細面として位置づけを明確化する。
- 実装順序: Mac の再受入契約 M1–M5/V1–V6 を満たし owner が参照実装を受入 → desktop の tray flyout を同じ model で再構成（既存機能の回帰を避けるため段階的）。

### 9.3 Web（tastile-web）への写像

- 常駐サーフェスなし。dashboard 上部に Island 相当の「現在カード」（compact の情報量）を置き、展開は既存の詳細 view へ。
- 通知は Notification API（permission 制御）。prompt pending は badge で表現。
- command semantics（§7）は API 共通なのでそのまま適用。

## 10. 検証計画

以下の機能検証に加え [Mac 再受入契約](macos-design-acceptance.md) の比較・収束・owner 受入を必須とする。旧検証済み項目をデザイン合格へ流用しない。

設計の正本化は実装と実利用で証明する。以下を品質証拠とする。

1. **State machine test**: §4.2/§4.3 の phase 導出と presentation 遷移を unit test で固定（合法/不合法 transition、優先順位、degraded 重畳）。
2. **実 API E2E**: ローカル Core API + 実 PostgreSQL に対し、signup → tile 作成 → execution start/pause/resume/finish → prompt resolve を Island UI から実行し、各 phase の実画像を取得する。
3. **実画像**: compact / expanded / needsDecision / degraded / signedOut の各状態の screenshot を evidence として残す。
4. **実利用**: 日常の 1 セッション分の操作（開始・中断・再開・完了・prompt 応答）を実際に行い、詰まった点・不要な遷移を記録して設計へ反映する。
5. **Pointer interaction**: §4.5 の hover 展開・離脱収納・pin・誤展開防止・遷移反転を実ポインター操作で検証し、画面録画を証跡とする。API 成功を UX 完成の根拠にしない。
6. **Windows/Web 展開**: Mac デザイン再受入後、本書の写像表に従い desktop tray / web dashboard へ段階適用し、各 repo の issue で追跡する。

## 11. 未決定事項（decision frontier）

現時点で user 判断を要する consequential な未決定はない。以下は実装・実利用で決める reversible な局所判断として agent が決める。

- `scheduledSoon` / `degraded` の閾値初期値 → 実利用で調整（設定可能にする）。
- macOS の L3 intervention を全画面強制にするか → 実利用と accessibility 検証後に決定。
- 即応モーション・intent 判定の token → 再受入契約 M1–M5 の比較実測から確定する。
- global hotkey → 初期実装対象外、後続 issue。
- PKCE auth の接続時期 → tastile-web の desktop-auth-contract に合わせる。
