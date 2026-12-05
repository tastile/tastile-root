# macOS アプリ面の正本 — Island 以外の surface

Status: デザイン受入 NOT_RUN（2026-12-05 差戻し）。[Mac 再受入契約](macos-design-acceptance.md) が必須。以下の旧実装構成・wire 契約は baseline とし、視覚構成・操作導線を固定しない。
親正本: `common-ux.md`（state model・pointer contract・platform 写像）、`common-visual.md`（visual token）
適用 Skills: rebuildup/design-skills（interaction-state / motion-system / visual-hierarchy / apple-hig）

## 1. 目的と範囲

Mac#1/PR#2 の Island は機能実装済みだがデザイン受入未達。本書は残りの Mac surface — **メインウィンドウ（Timeline / タスク管理）と Quick Create** — の視覚設計・操作体系・データ契約を正本化し、Windows Desktop / Web の参照実装に必要な shared contract を再受入契約と整合させる。

参考画像（`tastile-ui-reference.png`）の役割は **visual language の基準**である。内容は AI quota 統計ダーク UI であり、Tastile の機能レイアウトを規定するものではない。抽出するのはノッチとの連続形状、素材階層、密度、数値の視認性。テキスト行とカードの模倣ではない。

## 2. Surface inventory

| Surface | 形態 | 役割 | 状態 |
| --- | --- | --- | --- |
| Island | NSPanel（notch capsule / status item card） | ambient 状態表示 + 主要操作 | 実装済み（Mac#1） |
| Main Window | NSWindow（`.accessory` app が開く通常 window） | Timeline 閲覧・タスク管理・Quick Create の入口 | 本書で正本化 |
| Quick Create | Main Window 内 sheet | タスク / 予定の最短作成 | 本書で正本化 |
| Prompt/toast | Island expanded 内 card | 判断要求 | Island に内包済み |

Dock icon は出さない（`.accessory`）。Main Window は status item menu・Island footer・global shortcut（将来）から開く。window を閉じても app は常駐する。

## 3. Main Window 構造（旧候補 baseline）

下記 toolbar/tab 構造は旧候補。採用構造は全 surface の時間表現・操作配置を比較して決定する。

単一 window、上部 toolbar + コンテンツの 2 領域。sidebar は持たない（surface が 2 つしかないため tab で十分）。

```
┌──────────────────────────────────────────────┐
│ ● Tastile   [タイムライン|タスク]    [+ 新規作成] │  toolbar (48px)
├──────────────────────────────────────────────┤
│                                              │
│   section content                             │
│                                              │
└──────────────────────────────────────────────┘
```

- window 最小サイズ 860×560、初期 980×640。resize 可能。
- background は Island と同じ canvas 系（common-visual §2）。titlebar は `.hiddenTitleBar` + toolbar で統一感を出す。
- 「+ 新規作成」は Quick Create sheet を開く。Island expanded footer の「アプリを開く」も同じ window を開く。

## 4. Timeline（タイムライン）

再受入 V3 を必須とし、予定と実績・未配置・重複/inside・空白・現在時刻を時間関係で理解できるようにする。下記の初期操作範囲は旧候補であり、編集導線の未実装を完成扱いしない。

### 4.1 表示

- 単日表示。header に `‹ 前日` `今日 YYYY/M/D` `翌日 ›` の date navigator。
- 時間軸: 左 gutter に時刻ラベル、右 track に時間グリッド線。既定表示範囲は 0:00–24:00、実コンテンツに合わせて scroll。
- placement block: `span.start/end` で位置決め、`visual.color` の塗り + title。BLOCKED（`resolution.state=2`）は attention border、EXECUTABLE（`role=0`）のみ操作可能、LABEL（`role=1`）は非操作の淡色表示。
- 現在時刻ライン（statusWorking 色、1px）。
- 予定がない日は empty state（「この日の予定はありません」+ 新規作成 button）。

### 4.2 操作

- block click → detail card（popover または右側 inspector）: title / 時刻範囲 / source 種別 / 違反情報。
- card 内操作（common-ux §7 の command に限定）:
  - EXECUTABLE かつ未開始 → `開始`（`POST /v1/placements/{id}/executions`）
  - active execution 中 → `一時停止` / `再開` / `終了`
  - tile lifecycle → `完了` / `翌日に延期`（`POST /v1/tiles/{id}/complete|defer`）
- BLOCKED placement → 既存 Island と同じ reflow 導線（`source_tile_id` がある場合のみ `再配置`）。
- 未来日の block には drag-resize / drag-move を **初期実装では提供しない**（placement 変更は changes API の複雑さがあるため、まず read + lifecycle command に限定。後続 issue で対応）。

### 4.3 データ

`GET /v1/timeline?start=<day 0:00 local>&end=<day+1 0:00>&include_blocked=true`。日付は端末 local → UTC 変換して送る。pull-to-refresh 相当は `再取得` button と window activate 時の再 fetch。

## 5. タスク（Tiles 管理）

再受入 V3 を必須とする。状態・期限・時間要求・繰返し・次の実行の関係を視覚化する構成を比較する。旧 row 表現を固定しない。

### 5.1 表示

`GET /v1/tiles?limit=200` の read model を lifecycle で 3 群に分ける（server の `derive_lifecycle`: 0=READY / 1=STARTED / 2=DONE）:

| 群 | lifecycle | 内容 |
| --- | --- | --- |
| 実行中 | 1 | open execution がある tile |
| Ready | 0 | 次に実行可能な tile（`projected_next_start_at` 昇順、null は末尾）|
| 完了 | 2 | done tile（折りたたみ、既定 closed）|

- 上部に search field（title / description の部分一致、client-side filter）。
- row: status dot（lifecycle 色）+ title + meta（次回開始 or 作業時間 `worked_minutes`）+ source badge（`source != null` は「自動」、null は「手動」）。
- color は `source.color` を優先、無ければ title hash で palette 割当（安定色）。

### 5.2 操作

- `開始`（READY かつ EXECUTABLE）: `POST /v1/tiles/{id}/start` — StartTilePayload `{tile_id, plan_id, source:0, source_ref:{}, baseline:{span:{now, now+30min}, inside:null}}`。開始後は placement が生成され Timeline に現れる。plan_id は create 応答の `aggregate_meta.plan_id` を tile 詳細から得る（`GET /v1/tiles/{id}/detail` または list の `plan_id` field — list response は `plan_id` を含む）。
- `完了`: `POST /v1/tiles/{id}/complete`（SetTileLifecycle state=2、completed_at=now）。
- `翌日に延期`: `POST /v1/tiles/{id}/defer`（state=1、deferred_until=now+24h）。
- `削除`: `DELETE /v1/tiles/{id}`（ArchiveTile payload `{tile_id}`）。確認 dialog あり。
- source tile（自動生成物）は lifecycle command の対象外とし、row 操作を `詳細` のみにする（source_state が別 lifecycle を持つため。v1/14 §read の SOURCE path 注記に従う）。

## 6. Quick Create

旧候補は sheet（window 内 modal）。目的は「頭に浮かんだものを 10 秒で置く」こと。入口・shortcut・詳細 authoring の配置は再受入 V3 で再設計。

### 6.1 入力

- segmented: `タスク` / `予定`
- title（必須）、description（任意・1 行）、color（8 色 swatch、既定 accent）
- `予定` のみ: date+time picker と duration（15/30/60/120 分）

### 6.2 送信（検証済み wire）

1. `POST /v1/tiles` — CommandRequest envelope `{expected_revision:null, idempotency_key:uuidv7, observed_at:now, payload:{kind:1, title, description, color, icon:null, external_id:null, plan_role:0, meta_min:null}}` → `aggregate_meta.tile_id` / `plan_id` を取得
2. `予定` の場合のみ `POST /v1/placements` — payload `{tile_id, plan_id, source:0, source_ref:{}, baseline:{span:{start,end}, inside:null}}`
3. `タスク` は placement を作らず READY のまま残す（Tasks の「実行中/Ready」に現れ、いつでも `開始` できる）

kind=1（PLACEMENT）/ plan_role=0（EXECUTABLE）を既定とする。RECURRING（kind=0）は `POST /v1/tiles` では 410 のため、繰り返し作成は `/v1/source-tiles` 経路であり **本 slice の対象外**（後続 issue）。

### 6.3 完了後

sheet を閉じ、Tasks/Timeline を再 fetch し、新規 tile が見えることを確認する。失敗時は sheet 内に error banner（common-ux §7 の error surface 方針）。

## 7. Visual / Interaction の写像

再受入契約の時間・状態の視覚表現、素材・形状、即応モーションが優先。以下の寸法は旧候補であり比較後に確定する。

- 全 surface で `IslandTheme`（common-visual.md の token）を共有: canvas / elevated / raised / hairline / accent / status 色。
- density は desktop-density（pointer + keyboard 前提）。row 高 36–44px、corner radius 8–12px、card は `elevated` + `hairline` stroke。
- motion: window 内の出現は 0.18–0.25s ease-out。Island の morph contract（§4.5）は panel 専用で、window 内 view 遷移に適用しない。
- keyboard: `⌘N` Quick Create、`⌘T`/`⌘1`/`⌘2` section 切替、`Esc` sheet 閉じ。standard macOS shortcut のみ。
- pointer contract（common-ux §4.5）は Island panel に適用済み。window 内では drag が window move と競合しないよう、content の drag を実装しない。

## 8. Windows / Web への参照実装マッピング

Mac のデザイン再受入まで展開保留。下表は既存機能の対応関係であり、視覚受入済みを意味しない。

| Mac surface | Windows (tastile-desktop) 既存対応 | Web (tastile-web) 既存対応 | shared contract |
| --- | --- | --- | --- |
| Island | tray flyout（未実装 or 別 issue） | dashboard card | common-ux §4 state model |
| Timeline | `TimelineWindow.xaml` | `manage-schedule/ScheduleTimeline` | `/v1/timeline` + `/v1/calendar/*` |
| Tasks | `TilesWindow.xaml`（状態別/グループ別/検索） | `dashboard/tasks` | `/v1/tiles` lifecycle 3 値 |
| Quick Create | `CreateTileWindow.xaml`（Task/Event/Recurring bodies） | `create-tile/QuickCreate*` | `POST /v1/tiles` + `/v1/placements`（simple）/ `/v1/source-tiles`（recurring） |

Mac は **simple create（task/scheduled）のみ**を正本化する。recurring / flow / condition を含む完全な create は web/desktop の既存実装が正本であり、Mac への完全 parity は後続 issue とする（共通化するのは wire contract であって UI 実装ではない）。

## 9. 検証計画

[Mac 再受入契約](macos-design-acceptance.md) の全必須項目・比較証跡・owner 受入を追加する。以下は機能回帰証明であり単独では完成条件にならない。

1. `swift build` / `swift test`（既存 21 + 新規 view model test）。
2. `--snapshot` に Main Window 3 面（timeline / tasks / quick-create）の render を追加し PNG evidence。
3. 実 Core（127.0.0.1:3410 + 実 PostgreSQL）に対し: tile 作成 → tasks 一覧出現 → start → timeline 出現 → pause/resume/finish → complete/defer → archive を実施。
4. 画面録画: window での一連操作（quick create → tasks → timeline 確認 → 実行 lifecycle）。
5. Windows/Web: 既存実装が同一 wire contract で動くことをコード上の対応表（§8）で示し、差分は issue 化。

## 10. 未決定事項

- drag による placement reschedule → changes API が必要。後続 issue。
- recurring quick create → `/v1/source-tiles` の複雑 payload。web `quick-create-schedule-wire.ts` が参照実装。後続 issue。
- window を Dock に出すか → 現状 `.accessory` 維持（Island-first の product 判断。#141 の Desktop 主力方針と整合するか要確認）。
- menu bar extra への window 復帰（window close → reopen state）→ standard `windowShouldClose` で hide のみ。
