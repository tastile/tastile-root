# Tastile 共通視覚契約 — Island / dashboard

Status: 正本・改訂要求確定 / デザイン受入 NOT_RUN（2026-12-05）。旧 token 一致・画像枚数は合格を証明しない。[Mac 再受入契約](macos-design-acceptance.md) に従い再設計する。以下の色・形状・数値は旧候補の比較 baseline であり、最終 token は比較後に本書へ反映する。
Created: 2026-12-04
関連: [common-ux.md](common-ux.md)（行動・状態の正本）、root#141/#155、tastile-mac#1/PR#2、tastile-root#222
視覚参照: `tastile-ui-reference.png`（usage/ quota dashboard、dark midnight 系）+ `rebuildup/design-skills` の `color-system` / `dark-mode-design` / `information-density` / `typesetting` / `numeric-typography` / `motion-system` / `apple-hig` / `visual-hierarchy`

## 1. 目的

common-ux.md が「何を・いつ見せるか」を定めるのに対し、本書は **どう見せるか** を client 非依存の token contract として定める。参照画像から形状の連続性、素材の階層、コンパクトな数値表現を抽出する。色合わせだけを達成条件にしない。値は macOS 実装を第一の実測値とし、Windows/Web は platform token へ写像する。

## 2. Color tokens

role ベースで定義し、生の色名で参照しない（`color-system` / `dark-mode-design`）。

| Role | macOS token | 値 | 用途 |
| --- | --- | --- | --- |
| canvas | `surface.canvas` | `#05070C` | notch capsule（bezel に一致するほぼ黒） |
| raised | `surface.raised` | `#14161F` | card mode panel、inset card |
| elevated | `surface.elevated` | `#1D2030` | hover/selected surface、prompt 行 |
| hairline | `border.hairline` | `white 10%` | capsule stroke、section divider |
| content.primary | `text.primary` | `#F2F4FA` | headline、値 |
| content.secondary | `text.secondary` | `white 62%` | label、metadata |
| content.tertiary | `text.tertiary` | `white 38%` | placeholder、disabled |
| accent | `accent.primary` | `#6E7BFF` | primary action、active indicator、link |
| accent.soft | `accent.soft` | `#6E7BFF` at 18% | selected surface tint |
| status.working | `status.working` | `#30D158` | 実行中 |
| status.paused | `status.paused` | `#FF9F0A` | 一時停止 |
| status.attention | `status.attention` | `#FFD60A` | needsDecision / planConflict |
| status.degraded | `status.degraded` | `white 45%` + `wifi.slash` | stale sync（色だけに依存しない） |

ルール:

- 参照画像の palette は blue-tinted dark（`#111`〜`#333` の slate-blue 階調 + `#005599`/`#666699` の blue accent）。light mode 用の role は別途定義し、単純 invert しない（`dark-mode-design`）。
- 状態は **色 + icon + text** の冗長符号化を必須とする（common-ux §5.3 と同じ）。
- tile `visual.color` は domain data であり、token ではない。UI chrome には使わない。

## 3. Shape grammar

| Element | 形状 | 根拠 |
| --- | --- | --- |
| notch compact capsule | top corners 0（画面端 flush）、bottom radius = height/2 の capsule | §3.3 形状遷移 |
| notch expanded card | top corners 0、bottom radius 26 | 同 anchor からの morph 連続性 |
| card mode panel | 全 corner radius 18 | floating card convention |
| action buttons | capsule（`buttonBorderShape(.capsule)`） | pointer target の視認性 |
| status dots / markers | circle 6pt | timeline item marker |

stroke は capsule に `white 10% / 0.5pt` を 1 本だけ。二重 border・neumorphism は使わない。

## 4. Typography

- Font: SF Pro（system）。monospaced ではなく **tabular figures**（`.monospacedDigit()`）を時刻・残量・件数に使う（`numeric-typography`）。
- Scale: headline 13 semibold / body 12 regular / caption 10-11 secondary。compact pill は 1 行に収め、font size を下げるのではなく **情報を選ぶ**（`information-density`）。
- hierarchy は size だけでなく weight + opacity で作る。`text.secondary` を 62% white に固定し、背景明度で揺らがない。

## 5. Information architecture / density

[再受入契約 V1–V6](macos-design-acceptance.md) が必須。時間・進捗・状態・関係を意味のある視覚表現で示し、テキストの縦積みや固定順のカード群を既定にしない。compact は現在/次・時間・状態を最小面積で示し、expanded は実行・近接予定の時間関係・操作・判断要求をグラフィックと必要最小限の言葉で統合する。重複ラベル、技術語、全カード同形、単なる文字縮小は不可。色だけに依存せず正確な数値とアクセス可能なラベルを保持する。時間・実績・進捗の意味は Core 契約に従い、未取得値は unknown とする。具体構成は実寸比較で決定。

## 6. Material

物理ノッチ近傍の不透明面と展開部の素材階層を連続的に設計する。全面不透明と native material の使い分けを実壁紙・背景・Reduce Transparency で比較し、旧全面黒を既定として固定しない。shape grammar も肩の曲率を含め参照画像と比較して確定する。可読性・contrast を守り WebView を使わない。

## 7. Motion

- pointer enter/exit に即応し、最初の意味ある可視変化は次フレームを目標（p95 <= 2 refresh intervals）。固定 dwell/grace による無反応を設けない。
- 展開・収納は目的別の異なる速度曲線を持ち、現在位置・速度から連続 retarget。旧 380ms の対称曲線を必須値にしない。
- shape、素材、content mask、opacity、hit region を同一進行量で整合。通過は小変位で反転、滞留時は連続展開。不要な bounce/常時 loop は避ける。
- Reduce Motion を維持し、入力の即応性を失わない。採用値は比較実測で確定する。詳細は [再受入契約 M1–M5](macos-design-acceptance.md)。

## 8. Primary operations

- 1 画面の primary action は最大 3、視覚的 primary は 1 つ（`visual-hierarchy`）。
- working: `[一時停止] [終了●primary]`、paused: `[再開●primary] [終了]`、idle/scheduledSoon: `[開始: <title>●primary]`、needsDecision: `[確認する●primary]`。
- primary = `accent.primary` fill + `text.primary` label。secondary = hairline stroke + `text.secondary`。
- 破壊的操作（sign out 等）は footer の tertiary text button。primary 帯に置かない。

## 9. Platform 写像

新デザインの Windows/Web 展開は Mac 再受入後に開始。既存の機能修正は待たせない。

- macOS: 本書の値をそのまま token 化（`IslandTheme`）。
- Windows: WinUI の `ThemeResource` / acrylic material へ role 写像。hex 直書き禁止（tastile-desktop 既存 rule）。
- Web: CSS variables / Tailwind token へ role 写像。dark appearance は `prefers-color-scheme` + 明示 override の両対応。
- いずれも **role 名は共通、値は platform 固有**。role を増やす場合は本書を先に改訂する。

## 10. 検証

[Mac 再受入契約](macos-design-acceptance.md) の比較・収束・owner 受入を必須とする。旧候補・2つ以上の実質的に異なる案・採用版の実寸画像、入力時刻付き録画と frame trace、情報設計・視覚レビュー、実 Core と実利用を評価。画像・録画は PR から権限内で閲覧可能な永続リンクにする。API 合格・pixel token 一致・snapshot 数のみを視覚合格にしない。
