# Mac-first UX / visual design 再受入契約

Status: REQUIRED / NOT_RUN — 2026-12-05 owner feedback による差戻し。対象 Mac#1 / PR#2 (旧候補 201f4d06ed4e4cb0d08971599214b07383e91854)、root#155/#222 (旧候補 389c9279245f75d63621528b36363443b1af06bc)。旧 API / pointer / snapshot 証跡は機能・回帰の証拠として保持するが、デザイン合格を証明しない。

## Goal / 非対象

SwiftUI/AppKit の実製品を、作業を妨げない即応性、時間と状態を一瞥で理解できる情報設計、コンパクトで洗練されたノッチ一体型の形状・素材・モーションを持つ Mac 先行の参照実装として収束させる。Island だけでなく Main Window / Timeline / Tasks / Quick Create / prompt / conflict / degraded / signed-out を対象にする。既存 Core 契約・実行状態・同期・認証・履歴保護を変えない。WebView/Electron/Tauri、用途名での domain 分岐、UI 内スケジューラ、見せかけの進捗禁止。Windows/Web の新デザイン展開は本契約の受入後。既存の機能不具合修正は並行継続。

## M — 反応とモーション（必須）

- M1: pointer enter/exit に対する最初の意味ある可視変化は同じ入力処理で開始し、次の描画フレームを目標（p95 <= 2 display refresh intervals、通常負荷で計測）。旧 400ms dwell / 250ms grace を可視反応の前提にしない。短縮した固定待機や timeout 後だけ opacity を変更する方法も不可。入出力から frame を計測し、state dump の時刻だけで代替しない。
- M2: 意図判定と形状の進行を分離しない。進入で小さい連続変位から始め、通過なら完全展開や操作の奪取をせずに反転、滞留なら中断なく展開を完了する。離脱も即座に収納方向へ反応。誤展開防止は軌跡・hysteresis・進行量・操作可能領域等で実現し、どの方式でも可視無反応 dwell を設けない。pin / re-arm / click / Esc / drag 中の抑止を維持。
- M3: expand と collapse を同一の easeInEaseOut と固定時間で扱わない。少なくとも異なる速度プロファイルを比較し、初動・加速・減速・収束が目的に合うものを採用。反転は表示中の位置と速度から retarget し、jump / reset / 二重 animation / 途中の空白を作らない。許容差は撮影・座標計測の分解能を明記し、視覚連続性を証明する。animation 完了は domain/state authority ではない。
- M4: top edge / notch anchor は固定、幅・高さ・肩の曲率・素材・content mask・opacity・hit region を同一進行量で整合。未表示の領域は hit-test しない。展開領域内の pointer 移動で閉じない。途中の再進入、急速反復、長いタイトル、同期更新中も frame が飛ばない。既存非活性パネル・キーボード操作・Reduce Motion / Reduce Transparency を保持。
- M5: hover 閾値や animation duration の数値は旧値を継承せず、比較結果で token を確定する。短い通過、意図的進入、leave/re-enter、pin、drag、Esc、画面非活性、外部 display / notch 無しを試す。未実施は NOT_RUN / BLOCKED とし PASS にしない。

## V — 情報設計と視覚品質（必須）

- V1: デフォルト表現を「ラベル + 値 + 説明 + ボタンの縦積み」から、時間軸・進捗・状態・関係を表すグラフィック中心へ変更。テキストは固有名、正確な数値、曖昧な意味・理由の補足として用いる。アイコンを足すだけ、文字を小さくするだけ、色 token を変えるだけ、全カード同形の羅列は不合格。
- V2: compact はノッチとの一体性を崩さず、現在/次の活動、時間、状態を最小の占有面積で把握可能にする。expanded は主となる時間表現（例えば ring / linear progress / timeline のうち比較で選定）、開始・一時停止・再開・終了を直接操作可能、近接予定は時間的関係と空き・重複が見える縮尺付き strip 等で表す。状態変化で階層を変え、同じ内容を文字で重複表示しない。参考画像 tastile-ui-reference.png はノッチとの連続形状・素材・密度・数値表現の基準であり、quota dashboard の項目や全黒・全カードの模倣ではない。画像を実際に読み込めない場合はその比較だけ BLOCKED とし、一般論で代替して合格にしない。
- V3: Timeline は actual vs planned、now、時間長、空白、重複/inside、未配置需要と不足理由を区別し、実行可能な時間関係を一瞥で理解できること。縮尺・重なり・scroll/zoom・日付移動・選択・編集導線を設計。Tasks は名称だけのリストでなく、状態、期限、時間要求、繰返し、次の実行の関係を必要に応じて視覚化。Quick Create は最短登録と詳細な単発/固定/繰返しの authoring を同じ契約で設計し、既存機能を失わない。操作が未実装なら明示し、参照実装完成を主張しない。
- V4: prompt/conflict は単なる件数や技術語でなく、何が起き、何に影響し、何を選択するかを視覚的に理解可能にする。degraded / pending / empty / error / signed-out / long title / 多数予定でも階層を維持。色だけに依存せず、VoiceOver の label/value/action、tooltip、keyboard focus、contrast を確保。重要操作の意味をアイコンだけで曖昧にしない。
- V5: 時間・進捗・状態は Core の事実から描画する。予定 span と実績 segment を混同しない。時間経過で自動完了とみなさない。未取得の duration / progress / capacity / actual は unknown とし、架空の値を描画しない。client で schedule を再計算せず、必要な read model が欠ければ所有 Issue へ還元。
- V6: 共通の shape grammar、光学的な余白、素材層、typography、意味色、時間表現、control と motion token を一体として設計する。素材は物理ノッチ付近の不透明面と下部のネイティブ素材を比較し、透過・背景との関係を実壁紙上で検証。OS 設定、明暗背景、Retina / 非 Retina で破綻しない。新しいコンポーネントやカードは情報構造上の根拠を持つこと。

## 比較・収束の受入

1. 旧候補を baseline として実寸画像と pointer trace を保存。最新正式 aude-skills / design-skills を確認・適用し、採用版は証跡へ記録する。比較条件は同じデータ、同じ画面、同じポインター経路、同じ縮尺。人間に細かなデザイン選択を逐次求めない。
2. 少なくとも 2 つの実質的に異なる構成案（単なる色差は不可）と baseline を比較する。motion は異なる応答曲線、情報設計は時間表現・優先順位・操作配置の異なる案をネイティブ実装で比較。仮の UI を製品に残さない。劣る案を除去し、採用判断と反例を記録する。
3. 観測指標: enter/exit→初回画素変化、安定までの時間、反転時の変位/速度、drop frame、誤完全展開、クリック数・移動距離、状態/次の行動/時間関係の一瞥理解、画面占有・テキスト重複、アクセス性、idle CPU/RSS。実用データで独立レビューし、全項目の旧候補比と欠点を報告。速度だけを改善して誤展開や可読性を劣化させない。候補の優劣を API 成功数、snapshot 枚数、トークン一致だけで判定しない。
4. 採用版で再測定: M1–M5/V1–V6 を個別 PASS/FAIL/NOT_RUN/BLOCKED として記録。主な状態と全 surface の実寸画像、入力時刻付き操作録画、frame trace、比較表、独立の視覚レビュー、実生活シナリオ（作業開始→中断→再開→次予定→新規入力→予定変動）、Core read/write 回帰と未実施事項。通常 ticket は局所検証、重い全体検証は採用候補で集約。
5. 画像・録画は PR から権限内で閲覧できる永続リンク（既存 Git 証跡または private 共有）にする。/tmp のパスのみ、OCR の文言のみ、snapshot の数のみは禁止。秘密・実生活の個人情報は隔離 fixture で保護。画像/録画を収録するだけでなくレビュー結果を残す。
6. 既存実装の機能合格とデザイン受入を分離。全必須項目と閲覧可能な証跡が揃うまで Mac#1/PR#2 と root#222 のデザイン受入は未達、Windows/Web の参照実装として確定しない。最終デザイン受入は owner に完成候補を提示して判定を受ける（細かな設計判断・通常の実装は自律進行）。main 統合・正式公開は既存承認境界を維持。
