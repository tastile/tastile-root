# Goal — NF04: Tastileの実用化と無料正式公開

- Goal ID: NF04-FORMAL-RELEASE
- Revision: 3 / 2026-12-05（Mac先行デザイン再受入を追加。既存正式リリースgate・承認境界は維持）
- 実行・進捗の正本: [root #155](https://github.com/tastile/tastile-root/issues/155)
- 要求・全42タスク・構成・予算の正本: [root #141](https://github.com/tastile/tastile-root/issues/141)
- 個人実用化: [#105](https://github.com/tastile/tastile-root/issues/105)、[#150](https://github.com/tastile/tastile-root/issues/150)、[#154](https://github.com/tastile/tastile-root/issues/154)、[#196](https://github.com/tastile/tastile-root/issues/196)
- 先行稼働: [#165](https://github.com/tastile/tastile-root/issues/165)
- 上位契約: [Constitution](../../constitution/CONSTITUTION.md)、[Operating Model](../../organization/profiles/release-driven-solo.md)、[AGENTS](../../AGENTS.md)、[HARNESS](../HARNESS.md)、現行ADRおよび各child repoの指示・仕様。

## Goal

Windows Desktopを主力とし、Web・CLI・Museと同じ正本を利用して、ユーザーが日常の要求を入力し、予定化・実行・変化への再調整・継続を完結できるTastileを完成させる。Coreが予定判断を担い、人間やMuseに手動修復・スケジューラ再実装を要求しない。永続DB、Core API/Worker、認証、同期、通知、復旧を備えた恒久稼働基盤で個人実用を成立させ、追加クラウド利用料金0円の範囲で安全な招待制・実測に基づく登録上限を持つ無料ユーザー向け正式公開を完了する。

Web必須・Desktop主力・CLI/Muse連携・既存データの意味保存を維持する。

Mac は UI/UX の先行参照実装とし、[Mac デザイン再受入契約](../design/macos-design-acceptance.md) の M1–M5 / V1–V6 と比較・収束・owner 受入を必須とする。旧 Mac 候補の機能合格をデザイン合格とみなさず、新デザインの Windows/Web 展開は Mac の受入後に行う。既存 Windows/Web の機能不具合修正・正式リリース要件は並行継続する。Android等の後続優先度を変更せず、既存契約・作業を破棄しない。目標は実装量やテスト数ではなく実際に利用可能な製品である。正式公開の承認境界は後述の通り。

## Proof gates

下記は #141/#155 の6 gateを判定可能にした索引であり、既存のACを置換・縮小しない。全42タスクと既存のレビュー残件は所有Issue/Spec/ADR/PRで管理する。以下の証明には固定候補・実測・反例検証が必要。既存の有効な証拠は再利用し、変更の影響がある範囲だけ再検証する。

| Gate | PASSの必要条件と証拠 | 主な正本 |
|---|---|---|
| DOMAIN | 固定・単発・週次/月次/interval・条件/期間・優先度・Flow/関係等、合意済み要求を欠損なく登録・予定化・編集。実行実績/遅延/中断/再配置/持ち越しを扱い、制約違反・不正重複・履歴消失・理由なき未配置を許さない。実PG/workerでQS01–12の必須不変条件と実用指標を測定し、失敗は修正して再実証。Lean等の形式検証はモデルの正当性に用い、旧出力一致や証明単独を実用性の代替にしない。 | [core #597](https://github.com/tastile/tastile-core/issues/597), [#598](https://github.com/tastile/tastile-core/issues/598), #601/#606/#607, root #196 |
| USABILITY | 新規ownerが正式認証からWindows Desktopの実GUIで作成・一覧・編集・実行・再配置・通知・常駐・オフライン復帰を完結。Web実ブラウザとCLIが同じSource/Placement/Executionを観測・操作し、revision/履歴/競合・未確定状態を正しく表示。Museの実環境で安全な資格情報を使い新能力による日次閉ループが成立。非破壊移行、隔離mutation E2E、#105/#154の最低7暦日shadowと実用性受入を満たす。配布候補を新規ユーザーがインストール・更新・利用できる。 | [desktop #80](https://github.com/tastile/tastile-desktop/issues/80), #44/#53–62/#76, [web #255](https://github.com/tastile/tastile-web/issues/255), #274, [cli #6](https://github.com/tastile/tastile-cli/issues/6), #30, root #150/#151/#154/#105 |
| SECURITY | Better Auth/Coreのidentity・owner隔離・正式PKCE・token scope/失効、招待本人性・単回性・上限・fail-closed・並行登録、管理操作権限、公開経路のorigin bypass/認証前後制限、露出資格情報是正を正負の実サービス試験で実証。DB/worker非公開、共有service secretを配布物に含めない。既存ログイン・アカウント/データ削除・プライバシー契約を維持。 | [web #258](https://github.com/tastile/tastile-web/issues/258), #252–257, desktop #53/#76, root #144/#165 |
| RECOVERY | 固定SHA/image digest/migration/設定から永続PostgreSQL・Auth DB・API/worker/webを再現。無人再起動・切断・DB/worker/host障害から復旧し、状態と履歴を保つ。暗号化別物理host backupの定期成功/世代制限/失敗通知/鍵管理・別隔離環境への完全復元・認証付きreadback・rollbackを実測。RPO 24h/RTO 4hを起点とする既存目標を満たす。C:物理容量を監視/強制制御、D:復旧に依存しない。 | root #143/#145/#146/#147/#148/#151/#153/#170 |
| PERFORMANCE | #141の実測負荷モデル（1/10/50/100人等）・初期10人設計を踏まえ、証明した安全上限を設定。通常API p95 300ms、主要Command p95 500ms、cache表示100ms、通常同期/通知5sの既存初期目標と合意済みSLOを評価。DB/WAL/ディスク/CPU/RAM/接続/期間/queue/再試行/通信/ログの予算・過負荷時拒否/延期/停止を実測。正しさを犠牲にした高速化は不可。 | root #145/#152/#170, root #141のC01–C10に対応するCore所有Issue |
| COST | 追加クラウド利用料金0円。既存固定費を別記し、実アカウントの無料契約・課金権限・通信/ストレージ/CI/配布/認証/DNS/バックアップ・異常時の上限を確認。無承認の有料fallbackなし。監視だけでなく課金防止/拒否/停止を実証。初期登録上限を負荷・費用・安全余裕から確定。 | root #102/#141/#144/#145/#152, ADR-0024/0025 |

Gateに加えて、#155の最終受入として配布・公開の実動作を確認する。固定RCからの署名済みMSIX/採用配布経路、静的製品サイト、CLI配布、公開後の登録/認証/主要操作・費用・24h観測・rollback/サポート引継ぎを証明し、無料ユーザーが実際に使えることを確認して初めてGoal達成とする。承認前の技術完成はGoal達成と区別する。

## 自律実行契約

- 開始・再開時は本ファイルを固定commitから読み、#155と所有Issue/Spec/ADR/PR、実際のref・稼働版・証跡を照合。過去コメントや古いPR本文より現物を優先する。チャット履歴を正本としない。
- Goalのために未達Proofのクリティカルパスを自ら選択する。基盤（永続DB→Core/worker→認証/接続）を先に成立させ、クライアント実装を並行し、統合候補を実環境に反映する。稼働基盤が存在する場合は再構築せず活用する。全PRの完了待ちを無関係な作業の前提にしない。
- 通常の設計・分解・優先度・実装・修正・検証・review・release統合は自律判断。必要な仕様/ADR/ACは所有正本へ反映。通常ticketは最小十分の局所/契約検証と独立review、重い実機/全E2E/負荷/配布は原則freeze後のRCへ集約。安全上必要な早期検証のみ追加。ローカル検証も有効な経路であり、CI queueや無関係flakeを全体停止理由にしない。架空status・無断bypassは禁止。
- 並列化は現行Constitution/ADR/AGENTSの隔離条件を満たす場合のみ。同じbranch/共有checkout/DB/stackのmutable ownerを一意にし、引継ぎは固定SHA・generation・証跡で行う。再起動/ビルド/DB操作を競合させない。
- 各repoの採用済み `rebuildup/aude-skills`（旧 `rebuildup/project-init`）の版・固定SHAとvendor/lock内容を確認して継承する。旧称の参照は新名称で解決。upstream reconciliation baselineや最新版を採用済みSHAと誤認せず、未確定なら現行repoの固定内容を記録し、更新は別の正本変更として扱う。
- 成功済みProofを無意味に繰り返さず、失敗から具体的な修正へ進む。レビュー・計画・報告・次の担当選択だけで完了としない。長い観測や外部イベント待機は独立タスクを進行し、再開に必要な条件を#155へ永続化する。

## Proofの記録と停止条件

各Proofは #155 から到達できるIssue/PR/committed evidenceに以下を記録する。状態は NOT_RUN / FAIL / BLOCKED / PASS（対象外は既存AC上の根拠付きN/A）とし、未実施・skip・旧SHA・mockのみを実環境PASSにしない。

- Goal revisionと対象gate/AC、全対象repoのcommit、契約版、migration、image/artifact digest、対象環境・テストowner（個人情報/secretは掲載しない）
- 再現可能なコマンド/シナリオ、実行時刻、期待値と実測、exit/result、証跡へのリンク、独立review、残制約
- 実装完了、release統合、稼働反映、固定RC受入、公開を区別。候補変更時は影響Proofを失効し、差分再検証する。失敗した場合は所有Issueに原因と修正を紐付ける。

全gate PASS・承認済み公開と実配布確認が完了するまで自律実行を継続する。セッション/予算終了時は未達状態・固定ref・次の実行条件を#155に保存し、次回も同じGoalから再開する。真のblockerは現在の測定・影響範囲・回避不能な理由・必要な操作を示し、他の実行可能な作業を続ける。承認待ちを全体停止にしない。

**承認境界:** release→mainの各release PR、既存方針が要求するroot/main統合、課金契約、DNS移管、外部公開、運用SoT切替、その他不可逆/権限変更は明示承認が必要。技術的準備・隔離検証・通常ticket landingは許可済み範囲で進める。現行運用データ・資格情報・通知・既存サービスを保護し、#105の7暦日shadowを短縮しない。Oracle Cloudおよび禁止済み有料経路を利用しない。Goal変更・gateの縮小・受入緩和は自律判断で行わず、正本の明示的な改訂を必要とする。

本ファイルは目標・Proof判定のGit正本。#155は現在状態と実行入口、各Issue/Spec/ADR/PRは具体的な要求・判断・成果の正本。旧#155追補の状況記録を新しい事実として再利用しない。手順を長文プロンプトへ複製せず、固定commitの本ファイルを参照する。
