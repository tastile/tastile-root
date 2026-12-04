# Tastile 共通視覚契約 — Island / dashboard

Status: 正本（tastile-mac で実装・実画像検証済み）
Created: 2026-12-04
関連: [common-ux.md](common-ux.md)（行動・状態の正本）、root#141/#155、tastile-mac#1/PR#2、tastile-root#222
視覚参照: `tastile-ui-reference.png`（usage/ quota dashboard、dark midnight 系）+ `rebuildup/design-skills` の `color-system` / `dark-mode-design` / `information-density` / `typesetting` / `numeric-typography` / `motion-system` / `apple-hig` / `visual-hierarchy`

## 1. 目的

common-ux.md が「何を・いつ見せるか」を定めるのに対し、本書は **どう見せるか** を client 非依存の token contract として定める。参照画像の visual language — 深い blue-tinted dark surface、hairline 構造、dense な数値表示、accent は blue/indigo 系 — を採用する。値は macOS 実装を第一の実測値とし、Windows/Web は platform token へ写像する。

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

## 5. Information density

参照画像は dense な dashboard。Island では density を **行数ではなく 1 行あたりの情報量** で稼ぐ。

- compact pill: `[status icon] [title] [key metric]` の 1 行構成。metric は phase に応じて elapsed（working）/ countdown（scheduledSoon）/ 件数 badge（needsDecision）/ 次予定 title（idle）。
- expanded: 現在カード → 主要操作（最大 3）→ 次の予定（最大 2）→ prompt → footer の固定順。section 間 10pt、hairline divider は section 境界にだけ。
- 「全部を小さくする」圧縮は禁止。caption を 9pt 未満にしない、行高を 18pt 未満にしない。

## 6. Material

- notch capsule: `surface.canvas`（ほぼ黒）+ hairline stroke。物理 bezel が不透明黒のため、ここだけ material を使わない。
- card mode panel: `.ultraThinMaterial`（blur は chrome 層のみ、content 面へ全面 blur を敷かない — apple-hig）。
- expanded 内の inset 領域: `surface.raised` の実色。translucency の重ね掛けで文字可読性を落とさない。

## 7. Motion

| 遷移 | 指定 |
| --- | --- |
| compact ⇄ expanded morph | frame 0.38s easeInEaseOut（NSAnimationContext）。bottom edge のみ伸縮 |
| content density 切替 | opacity + 4pt vertical offset、0.25s |
| phase icon 変化 | crossfade 0.2s + scale 0.9→1.0 |
| command pending | button disable + spinner 相当の不透明度低下。二重送信防止は common-ux §7 |

原則: layout を揺らす animation（bounce、parallax、常時 loop）は入れない。`prefers-reduced-motion` 相当（macOS Reduce Motion）では duration を 0.01s に落とす。

## 8. Primary operations

- 1 画面の primary action は最大 3、視覚的 primary は 1 つ（`visual-hierarchy`）。
- working: `[一時停止] [終了●primary]`、paused: `[再開●primary] [終了]`、idle/scheduledSoon: `[開始: <title>●primary]`、needsDecision: `[確認する●primary]`。
- primary = `accent.primary` fill + `text.primary` label。secondary = hairline stroke + `text.secondary`。
- 破壊的操作（sign out 等）は footer の tertiary text button。primary 帯に置かない。

## 9. Platform 写像

- macOS: 本書の値をそのまま token 化（`IslandTheme`）。
- Windows: WinUI の `ThemeResource` / acrylic material へ role 写像。hex 直書き禁止（tastile-desktop 既存 rule）。
- Web: CSS variables / Tailwind token へ role 写像。dark appearance は `prefers-color-scheme` + 明示 override の両対応。
- いずれも **role 名は共通、値は platform 固有**。role を増やす場合は本書を先に改訂する。

## 10. 検証

- 実装側: snapshot PNG を Retina 実寸（points×2）で生成し、参照画像の対応領域と並べて palette/形状/density を目視 + pixel 比較する。`swift test` に token 値の regression test を置く。
- 実操作: state dump + 実 Core command で主要操作を live 検証する。snapshot 数や build 成功を視覚品質の証拠にしない。
