# NF04 恒久バックエンド構築記録（root#155 B0/B1, root#143）

2026-11-28 実行。root#155 の最新追補「稼働バックエンドを先に成立させる」B0/B1 を
実行した実測記録。外部公開・release→main・実運用切替・追加費用は対象外。

## 1. B0 — 現在の実稼働と版の確定

対象: 開発ホスト（Mac, darwin/arm64, colima）と常時稼働 Windows ホスト
（100.118.123.62, WSL2 Ubuntu 26.04 / amd64）。

| 対象 | 実測結果 |
| --- | --- |
| Mac docker daemon | 起動停止状態（colima "not running"）。`colima start` で復帰後、`restart: unless-stopped` の既存 stack が自動復帰 |
| Mac 受入 stack | `tastile-prod-acc` / `tastile-prod-https` が up。image は `tastile-core:fb9bb58a` / `tastile-web:a8463bd-prod-equiv`（arm64 ビルド） |
| Mac prod-acc DB | Core DB `tastile`（role `tastile_core`）と Auth DB `tastile_auth`（role `tastile_auth`）が分離済み。migration head = `V1_090__worker_wakeup_notify` |
| Mac prod-acc 認証 | Better Auth schema（`user` / `account` / `session` / `verification` / `twoFactor`）が Auth DB に適用済み。acceptance owner が多数登録済み |
| Mac API / Worker / Web | `GET https://api.localhost/v1/health` = 200、worker は drain loop 正常（failures 0）、web は healthy |
| Windows ホスト | `wsl --list -v` = Ubuntu 2（Running）。SSH 到達可（`device-wsl` = 2222、`device-windows` = 22222） |
| Windows WSL 内部 | CPU 8 / RAM 23 GiB（free 14）/ root fs 空き 858 GiB。docker 29.1.3 稼働中だが **compose plugin 未導入**（`docker compose` が無反応）。CI runner service のみ起動、tastile image は無し |
| Windows C: ドライブ | 空き 38 GiB（使用 93%）。RAM 空き 2.7 GiB |
| 恒久構成の暫定 | 既存 WSL は dev/CI 混在のため **専用 distro が必要**（root#143 §1） |

結論: 現時点の恒久稼働版は存在せず、Mac の prod-acc は旧候補の受入環境であること
を確認。Windows ホストが唯一の常時稼働候補で、専用 WSL2 distro を新設して
恒久バックエンドを立ち上げる。

## 2. B1 — 恒久バックエンドの構築

### 2.1 構成（正本: `deploy/prod-stack/compose.yaml` + `compose.perm.yaml`）

- compose project `tastile-perm`（`deploy/stacks.tsv` の `perm` 行）
- service: `db` (PostgreSQL 16) / `api` / `worker` / `web` / `caddy`
- DB: `tastile`（core role `tastile_core`）と `tastile_auth`（Better Auth role
  `tastile_auth`）を同一 cluster 内で別 DB・別 role に分離。host port は公開しない
- host port は loopback のみ: api `127.0.0.1:31470` / web `127.0.0.1:3120` /
  caddy `127.0.0.1:8080`・`8443`
- credential は `.tmp/perm/perm.env`（gitignored、専用 distro 内で生成）にのみ存在
- image は常時稼働ホストで native build した amd64 版
  （`tastile-core:fb9bb58a-amd64` / `tastile-web:a8463bd-perm-amd64`）

### 2.2 実行手順（実測済み）

1. 専用 WSL2 distro を作成:
   `wsl --import tastile-perm C:\WSL\tastile-perm C:\WSL\rootfs-noble.tar.gz --version 2`
   （rootfs: `cloud-images.ubuntu.com/wsl/releases/24.04/current/ubuntu-noble-wsl-amd64-24.04lts.rootfs.tar.gz`）
2. distro 内で docker + compose plugin を導入し `systemd=true` を有効化
   （`/etc/wsl.conf`）。以後は `wsl -d tastile-perm` の起動で docker が自動起動
3. `tastile-root` を branch `155` で clone（専用 credential）
4. `.tmp/perm/perm.env` / `.tmp/perm/web.env` を distro 内で生成
5. image を `docker load` で投入
6. `scripts/stack.sh perm doctor` → `up -d db` → `run --rm api /app/migrate_run`
   → `up -d api worker` → `up -d caddy` → `up -d web`

### 2.3 隔離（root#143 AC「運用 SoT への書込経路 0」）

- ホストが Mac 受入 stack と別（物理的に別 machine）
- compose project / network / volume / container name が `tastile-perm` 専用
- DB は host port を持たない（internal network のみ）
- publish される host port は loopback のみ
- credential / DB / role が受入 stack と非共有

## 3. 結果（2026-11-28 実測）

### 3.1 稼働状態

compose project `tastile-perm` が専用 distro `tastile-perm`（WSL2, Ubuntu 24.04,
amd64）内で 5 service すべて healthy/up。

| 項目 | 実測値 |
| --- | --- |
| db | `postgres:16-alpine` up (healthy)。host port 非公開（internal network のみ） |
| Core DB | `tastile`（owner `tastile_core`）。migration head = `V1_090__worker_wakeup_notify` |
| Auth DB | `tastile_auth`（owner `tastile_auth`）。Better Auth 5 table（`user`/`account`/`session`/`verification`/`twoFactor`）適用済み。Core DB と role/credential 分離を `\du`・`\l` で確認 |
| api | `GET http://127.0.0.1:31470/v1/health` = 200。`https://api.localhost`（caddy 経由）= 200、`database: reachable`、`bridge_secret: present`、`version: 2.1.0`、`build_identity.commit_sha=fb9bb58a795552e43a6d669b5933eefbb17f4d17`（dirty=false, release build） |
| worker | `v1 worker booted; fill horizon = 768h` → drain `termination=Empty failures=0` を 5s 周期で継続。disk guard が `/guard/pgdata` と `/` を監視（free 183 GiB > min 4 GiB） |
| web | `https://app.localhost`（caddy 経由）= 200 (healthy) |
| caddy | `127.0.0.1:8080→80` / `127.0.0.1:8443→443`（distro 内 loopback）。`api.localhost`/`app.localhost` を network alias で caddy へ解決 |

### 3.2 版の固定

| 構成要素 | 固定値 |
| --- | --- |
| core image | `tastile-core:fb9bb58a-amd64` digest `sha256:7883fd66…`（`fb9bb58a` は `release-2-1-0` に含まれる merge commit） |
| web image | `tastile-web:a8463bd-perm-amd64` digest `sha256:1ce03c92…`（`a8463bd` は `release-1-1-0` に含まれる merge commit） |
| openapi | consumer は `tastile-openapi` の v4.0.0 pin（web#275 系の契約監査対象。perm stack は web image 同梱の生成型を使用） |
| repo | 専用 distro 内 `~/tastile/tastile-root`、branch `155`（PR #199） |

### 3.3 認証済み owner readback（実測）

1. `POST https://app.localhost/api/auth/sign-up/email`（Origin: `https://app.localhost`）→ 200、user `perm-owner@tastile-perm.invalid` 作成、session token 発行
2. `GET /api/auth/bridge?next=/dashboard` → 307、`tastile_api_token` / `tastile_uid` cookie 発行
3. `GET https://api.localhost/v1/tiles`（Bearer = bridge token）→ 200、owner の tile 一覧を返却（新規 owner に既定 tile 3 件が provision されることを確認）
4. DB 側: `v1_owner` = 1、`v1_tile` = 3、auth `user` = 1
5. **書き込み経路（追加実測）**: 第 2 owner（`perm-owner-b@tastile-perm.invalid`）を sign-up → sign-in → bridge → `POST /v1/tiles`（UUID idempotency_key, kind=1）が `accepted`/`revision=1` を返し、`GET /v1/tiles` の readback に `perm write test` が出ることを確認。credential は distro 内 `.tmp/perm/owner.env`（chmod 600, gitignored）に保存し、sign-in の再現性も確認済み
6. 補足: 第 1 owner（`perm-owner@…`）の password は検証用に都度生成したため未保存。今後の操作は `owner.env` の owner-b を使う

### 3.4 再起動・停止での状態保持（最小実証）

- **distro 停止→起動**: `tastile-perm` distro は Stopped 状態から `wsl -d` 起動で docker.service（systemd, `is-enabled=enabled`/`is-active=active`）が自動起動し、`restart: unless-stopped` の全 container が自動復帰。health 再取得で db healthy / api 200 / web 200 を確認
- **worker 再起動**: `docker restart tastile-perm-worker` → `v1 worker booted` → drain `Empty failures=0` を再開。DB・既存データ（owner/tile）は volume `tastile-perm-pgdata` に保持
- **過渡障害の自己回復**: db 再起動中の `terminating connection` / DNS lookup 失敗は worker が cadence fallback で吸収し、db 復帰後に probe 失敗 0 件へ収束することをログで確認

### 3.5 host 側 port 公開

- api/web/caddy は distro 内 `127.0.0.1` に bind（`compose.perm.yaml`）。WSL2 localhost forwarding が Windows host の `127.0.0.1` へそのまま公開するため portproxy は不要
- 旧設計（`0.0.0.0` bind + `netsh portproxy` 13120/13140）は廃止。`perm-host-up.sh` が残存 rule を削除する。公開境界の静的検査（A-AT16 `db-not-public`/`worker-not-public`）も loopback bind で PASS
- Windows 側到達: `https://app.localhost` / `https://api.localhost`（caddy :443、内部 CA）、API 直接は `http://127.0.0.1:31470`
- **到達性ギャップ（実測）**: tailnet IP `100.118.123.62` 経由は timeout（loopback のみ公開）。tailnet 公開・DNS・証明書は root#144 の決定待ち

### 3.6 リソース・容量

- 専用 distro 内 root fs: 空き 183 GiB / 使用 2%
- Windows C: 残り約 13.9 GiB（VHDX 成長で逼迫気味。D: は依然不在のため VHDX 移行先なし。容量監視は root#152 へ）
- compose `deploy.resources.limits` で db 1.0cpu/2G、api 1.25/2G、worker 0.75/768M、web 0.5/1G、caddy 0.25/128M を設定済み（root#145 の上限実測対象）

### 3.7 自動復旧（実装済み・実測）

- `deploy/prod-stack/perm/perm-host-up.sh`（distro 内実行）: docker.service 起動 → 旧 portproxy rule（13120/13140）削除 → api `/v1/health` 200 待機。冪等
- `deploy/prod-stack/perm/perm-keepalive.sh` + `tastile-perm-keepalive.service`: distro 内で docker 停止時の再起動を担う保険（実測: `/var/log/tastile-perm-keepalive.log` で稼働）
- Windows Task Scheduler 2 本（onlogon, user 権限）:
  - `TastilePermUp` → perm-host-up.sh（stack 復帰）
  - `TastilePermanentBackend` → keepalive script を `wsl` session として保持
- **WSL2 idle poweroff（実測・重要）**: 最後の `wsl` client session が閉じると、distro 内に systemd service / container が残っていても distro が poweroff される（journal: `systemd-logind: The system will power off now`、session 終了後約 90 秒周期で containerd/docker 全再起動 → 全 endpoint が一時的に 503）。distro 内 unit では防げず、`TastilePermanentBackend` が保持する `wsl` session が load-bearing。`TastilePermUp` だけでは session が残らず distro が落ち続ける（acceptance retry run が全 case BLOCKED になった直接原因）
- 実測: 両 task `Start-ScheduledTask` 後、containerd uptime が伸び続け・journal に poweroff 0 件を 7 分以上確認。session 保持中は distro・stack とも安定

### 3.8 acceptance harness prod-equivalent（B2・実測）

`acceptance/harness` を distro 内で `--profile prod-equivalent` 実行
（`TASTILE_ACCEPTANCE_API_BASE=https://api.localhost`、
`WEB_BASE=https://app.localhost`、`TLS_INSECURE=1`、compose ops =
`deploy/prod-stack` + `compose.perm.yaml`、project `tastile-perm`）。

- 途中経過: 初回 full run は A-AT02（Playwright browser 未導入）/
  A-AT15（prod initdb が `tastile_auth` schema を事前適用し restore が
  `relation "account" already exists` で失敗）/ A-AT16（`0.0.0.0` bind を
  公開境界違反と検出）の 3 件 FAIL。各修正: `ops.ts` の isolated restore で
  既存 DB を owner 付きで DROP/CREATE し直す（commit `9c4ffe0`）、
  api/web を loopback bind へ変更（同 commit + `62f8f75`）、distro へ
  `bunx playwright install chromium` + 依存導入
- retry run は distro idle poweroff（§3.7）で全 case BLOCKED → keepalive
  session 確立後に `--only A-AT02,A-AT15,A-AT16` で 3 件とも PASS を個別確認
- **最終 full run `perm-b2-final`（2026-11-28T15:20Z 開始、約 4 分で完了）: PASS 17 / N-A 1 /
  FAIL 0**。N-A は A-AT01（`https` profile 専用、正規ドメイン + 公開
  DNS/cert 待ちの root#144 範囲）。証跡:
  `/root/tastile/tastile-root/acceptance/.tmp/acceptance/perm-b2-final-prod-equivalent`

### 3.9 残件（B1 の外側）

- tailnet/公開経路での client 到達（§3.5）と DNS/domain/cert は root#144
- 隔離復元 drill（別ボリュームへの restore 検証）は root#146
- 監視・rollback・版管理の運用接続は root#147/#148/#153


## 4. 独立再検証（2026-11-29 continuation session）

§3 の記録とは別セッションが、恒久 stack に対して独立に実操作を実行し、次の結果を
再確認した（証跡: root#155 comment 7242149633）。

| 項目 | 結果 |
| --- | --- |
| stack | `tastile-perm` の 5 service（db/api/worker/web/caddy）が up。db healthy、web healthy、api `GET /v1/health` = 200（`database: reachable` / `bridge_secret: present` / `version: 2.1.0` / `build_identity.commit_sha=fb9bb58a…`, dirty=false） |
| Windows host 到達 | `127.0.0.1:3120`（web）と `127.0.0.1:31470`（api）が Windows loopback で到達可能（WSL2 localhost forwarding）。API 直接応答 `{"status":"ok",…}` を確認 |
| 専用 distro | `tastile-perm`（WSL2 Ubuntu 24.04, amd64, systemd PID1, docker `is-enabled=enabled`）。dev/CI 混在の `Ubuntu` distro とは分離。`Ubuntu` 側に残っていた arm64 由来の `tastile-perm-*` container / volume / network は削除済み（重複 state's 排除） |
| owner 作成 → readback | signup **200** → bridge **307**（`tastile_api_token` 発行）→ `GET /v1/tiles?limit=5` **200**（新規 owner の既定 tile 3 件）→ `POST /v1/tiles` **200** `accepted`/`revision=1` → `GET /v1/tiles/{id}` **200**（`title` / `owner_id` / `kind` 一致） |
| DB 直読 | `v1_owner=10` / `v1_tile=71` / auth `user=10` |
| 自動復旧 | Windows Task Scheduler `TastilePermanentBackend` が **Running**（`wsl` session を保持 = WSL2 idle poweroff 対策）、`TastilePermUp` は最終 run result=0。両 distro とも Running |
| Mac からの到達 | Windows OpenSSH は TCP forwarding channel を reset するため使用しない。実測で到達できる経路は (a) Windows loopback、(b) `ssh device-windows` の exec channel 経由で distro 内で実行、(c) distro 内実行 |

### 未解決（本セッションで実測した事実）

- `ssh -L` による Windows→distro の port forward は server 側が direct-tcpip channel を
  reset するため成立しない（Windows `sshd_config` は `C:\ProgramData\ssh\sshd_config`
  が存在せず既定設定）。`netsh interface portproxy` も EBPFNETSH_PREV.DLL 欠落で
  利用不可。恒久 stack への外部到達は root#144 の公開経路決定に依存する。

## 5. B3 — CLI client の実操作（2026-11-29 continuation session）

恒久バックエンド（`http://127.0.0.1:31470`、Windows loopback）に **tastile-cli
実バイナリ**（`tastile-cli` `release-1-1-0` @ `386d4d0`、Windows native build
`C:\WSL\cli\target\release\tastile.exe`）を接続し、実操作を通した。

### 5.1 接続の成立

- 認証: Better Auth で専用 owner `cli-owner-<ts>@tastile-perm.invalid` を作成し、
  `/api/auth/bridge` の `tastile_api_token` を **Windows Credential Manager**
  （keyring の Windows backend と同じ target `default.tastile-cli` / user
  `default`、secret は `StoredToken` の JSON）へ書き込んだ。`tastile auth status`
  → `Signed in.` / `API base: http://127.0.0.1:31470/` / `Reachable:` を確認
- `tastile doctor` は credential store `present`、config `api_url:
  http://127.0.0.1:31470` を確認。ただし到達性 probe が認証なしで `GET /v1/tiles`
  を叩くため 401 を error として表示する（= cli#35 の実症状）

### 5.2 実操作（すべて恒久 stack に対して実行）

| 操作 | 結果 |
| --- | --- |
| `source-tiles create --title cli-b3-daily --daily 09:00` | ✓ Created / command_id `01a22331-94dc…` / revision 1 / aggregate `01a22331-94e4…` |
| `source-tiles create --title cli-b3-weekly --weekly 10:00 --days mon,wed,fri` | ✓ Created / revision 1 / aggregate `01a22331-95f3…` |
| `source-tiles list` | 4 件（CLI 作成 2 + 既定 2）を `plan_id` 付きで表示 |
| `source-tiles placements <daily>` | worker が materialized した placement（2026-11-29 09:00–09:30 等）を `open` 状態で返却 |
| `executions start <placement>` | ✓ Started / revision 1 / execution `01a22332-0a89…`（再実行は同一 execution を返し result=1） |
| `executions pause <exec>` | ✓ Paused / revision 2 |
| `executions resume <exec>` | ✓ Resumed / revision 3 |
| `executions finish <exec> --kind 1` | ✓ Finished / revision 4 |
| `tiles` / `today` | owner の tile 2 件 / 次の actionable tile 1 件を表示 |

CLI の mutating command は loopback API に対して `TASTILE_ISOLATED_TEST_STACK=confirmed`
の宣言を要求する。恒久 stack は専用 DB・専用 role・専用 owner・専用 worker・
外部送信なしの通知 sink（fake / 自社 API 宛 http provider）をseparate  →
この宣言条件を満たし、宣言の根拠として記録する。

### 5.3 同時に判明した障害（WSL idle power-off）

恒久 stack の利用中に、WSL が **30〜90 秒周期で distro の power-off を要求**する
事象を実測した。署名: `systemd-logind: The system will power off now!` → 直後に
containerd/docker が再起動 → 全 container の uptime が 0 に戻る → API が 503/接続
拒否を返す。CLI の初回実行失敗（os error 10061）と Windows loopback の到達断は
これが原因で、恒久バックエンドの前提（常時稼働）と矛盾する。

原因: WSL が distro を idle と判定し logind 経由で power-off を要求する。distro
内の systemd service や container は「session」ではないため抑止にならない。

対処（`deploy/prod-stack/perm/` に正本化）:

1. `/etc/systemd/logind.conf.d/99-tastile-perm-keepalive.conf` → `IdleAction=ignore`
2. `tastile-perm-idle-inhibit.service` → `systemd-inhibit --what=idle:sleep --mode=block ... sleep infinity`

実測: 適用前 30〜90 秒周期で power-off 要求と docker 再起動が継続。適用後は
power-off 要求 0 件、docker は連続 uptime、container も 5 分以上 uptime を保持。
その状態で CLI の全操作（§5.2）が通ることを再確認した。

### 5.4 ホスト側リスク（実測・未解決）

- Windows `D:` ボリュームの状態が `Warning / Full Repair Needed`
  （`Get-Volume`）。WSL kernel 側でも `I/O error, dev sdd` が観測される。
  root#143 は既に D: を恒久環境から除外しているが、dev/CI distro が D: 依存の
  ままであるため、CI 側の不安定要因として切り分けが必要。
- Windows `C:` の空きは 16.1 GiB。専用 distro の VHDX 成長余地を逼迫させる
  （容量監視は root#152）。

## 6. B3-5/B3-6 — client 実用機能と stack refresh（2026-11-29 continuation session）

### 6.1 desktop#80 create スライス（実装・検証済み）

tastile-desktop branch `80` / Draft PR #81（base `release-0-7-0`、commit
`eedba67`）。recurring create を canonical `POST /v1/source-tiles` へ接続:

- `CreateTileSourceMapper`（pure C#）が `CreateTileFormState` →
  `CreateSourceTilePayload` を生成。tastile-web `quick-create-schedule-wire.ts`
  / CLI の既定をミラー（generation kind 1/3、weekday mask、monthly rule、
  window offset、horizon now+30d）
- `SyncCommandKind.SourceCreate` + `SyncCommandService.CreateSourceTileAsync`
  で既存 outbox / idempotency / `observed_at` envelope を共用
- `RecurringBody` の時刻行が state に落ちていた問題を修正
- Windows host で `dotnet test` 315 pass / `dotnet build` 0 error
- edit / readback スライスは後続（issue の分割許容どおり）

### 6.2 perm stack refresh（実測）

- core image を `release-2-1-0` head `717de7da` で WSL distro 内 native build
  （`tastile-core:717de7da-amd64`）。delta は `openapi.rs` の contract 文書化
  （core#587, +972 行）と v1/16 追加のみで runtime handler 変更なし
- web image は `a8463bd` = `release-1-1-0` head のため据置
- `deploy/stacks.tsv` perm 行を `717de7da-amd64` へ re-pin（commit `4bd9d7f`）
- `stack.sh perm up -d api worker` で recreate。`GET /v1/health` =
  `commit_sha=717de7da…` / `database: reachable` / version 2.1.0、
  worker drain `Empty failures=0` を確認

### 6.3 tastile-web#278 real-API E2E（perm stack・実測）

owner-b credential で sign-in → bridge → Bearer を取得し、reflow contract を
実 API で通しで検証:

- `POST /v1/source-tiles`（recurring kind=1）→ 200 `accepted`、worker が
  occurrence を materialize
- `GET /v1/source-tiles/{id}` → `revision=1`
- `POST /v1/source-tiles/{id}/reflow/preview` → 200 `result=1`、
  `aggregate_meta.unplaced_occurrences` を返す（dry-run rollback のため
  revision 不変 → apply が同 revision で受理されることを確認）
- `POST /v1/source-tiles/{id}/reflow` → 200 `accepted`
- `expected_revision=999999` → **409** `{"kind":2,"current_revision":1}` —
  web#278 の STALE_REVISION retry が前提とする wire 形状と一致
- 2 回目の run では `unplaced_occurrences` が非空で返却
  （`reason=2`, `required_duration_ms=1800000` >
  `available_duration_ms=1071000`, `conflicting_source…`）— UI が表示する
  未配置理由フィールドの実データを確認
