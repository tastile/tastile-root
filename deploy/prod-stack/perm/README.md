# perm — 常時稼働ホスト (tastile-perm WSL2 distro) 運用入口

root#143 / root#155 B1。compose overlay は `../compose.perm.yaml`、stack
registry は `../../stacks.tsv` の `perm` 行。ここに置くのは Windows ホスト側の
自動復旧 script のみ。

## perm-host-up.sh

専用 distro 内で実行する冪等 script。役割:

1. docker.service 起動（systemd / `restart: unless-stopped` で stack 復帰）
2. 旧 portproxy 設計の残存 rule（13120/13140）を削除
3. api `/v1/health` が 200 になるまで最大 180s 待機

公開モデル: api/web/caddy は distro 内 `127.0.0.1` に bind し、WSL2 localhost
forwarding が Windows host の `127.0.0.1` へ公開する（portproxy 不要）。
`https://app.localhost` / `https://api.localhost` は Windows 側で名前解決に
hosts entry が必要（管理者権限、#144/#148 で扱う）。API 直接利用は
`http://127.0.0.1:31470`。

### Task Scheduler 登録（ユーザー権限、要 Windows 側で 1 回）

```powershell
schtasks /create /tn "TastilePermUp" /sc onlogon /f `
  /tr "wsl -d tastile-perm -u root -- /root/tastile/tastile-root/deploy/prod-stack/perm/perm-host-up.sh"
```

distro 内の repo clone（`/root/tastile/tastile-root`）が `git pull` で本
script を取得していることが前提。手動実行も同じ経路で可能:

```powershell
wsl -d tastile-perm -u root -- /root/tastile/tastile-root/deploy/prod-stack/perm/perm-host-up.sh
```

## distro keepalive（必須・別経路）

WSL2 は最後の `wsl` client session が閉じると、distro 内に systemd
service と container が残っていても distro を poweroff する（実測:
session 終了から約 90 秒で `systemd-logind: The system will power off
now` → containerd/docker が全再起動し、全 case が一時的に 503 になった）。
distro 内の systemd unit だけでは防げないため、session を保持する Windows
側 task が必須。

`perm-keepalive.sh` / `tastile-perm-keepalive.service` を repo に置き、
distro へ導入する:

```bash
install -m 0755 perm-keepalive.sh /usr/local/bin/tastile-perm-keepalive
install -m 0644 tastile-perm-keepalive.service /etc/systemd/system/
systemctl enable --now tastile-perm-keepalive.service
```

service は docker 停止時の再起動（保険）を担うが、distro 生存の根拠は
下記 task が保持する `wsl` session である。

```powershell
schtasks /create /tn "TastilePermanentBackend" /sc onlogon /f `
  /tr "wsl -d tastile-perm -u root -- /usr/local/bin/tastile-perm-keepalive"
```

`TastilePermUp`（stack 復帰）と `TastilePermanentBackend`（session 保持）
の 2 task が揃って初めて logon 後の自律稼働になる。どちらか一方だけでは
不足: session が切れれば distro ごと落ち、session があっても host 再起動後は
stack が止まったままになり得る。

## Mac への private tunnel (tastile-perm-tunnel.service)

同一 tailnet 上の Mac から perm stack を使う開発経路。distro から Mac の
sshd へ reverse forward を張る（Mac 側 sshd の `AllowTcpForwarding` が
有効なため `-R` は通るが、Windows 側 sshd は direct-tcpip を拒否するため
`ssh -L` は使えない — 実測済み）。

- `127.0.0.1:13140` → distro `127.0.0.1:31470` (API, HTTP)
- `127.0.0.1:13120` → distro `127.0.0.1:3120` (web, HTTP)

前提（1 回だけ、秘密値は repo に置かない）:

1. Mac で専用鍵を生成し公開鍵を `~/.ssh/authorized_keys` へ追加:
   `ssh-keygen -t ed25519 -f ~/.ssh/tastile-perm-tunnel -N ""`
2. 秘密鍵を distro `/root/.ssh/tastile-perm-tunnel` (`chmod 600`) へ配置
3. unit を導入:

```bash
install -m 0644 tastile-perm-tunnel.service /etc/systemd/system/
systemctl enable --now tastile-perm-tunnel.service
```

注意:

- Mac 側で 13120/13140 が既に LISTEN されていると `ExitOnForwardFailure`
  で unit が再起動ループになる（旧 `ssh -L` 残骸が典型）。
- web を `http://127.0.0.1:13120` で開く場合、`BETTER_AUTH_URL` /
  cookie の Secure 前提と `app.localhost` origin が一致しないため
  sign-in 系の動作は保証しない。API/CLI/Desktop の data plane
  (`http://127.0.0.1:13140`) はそのまま使える。Web UI の正式経路は
  #144 の DNS/cert 決定待ち。
- tunnel は keepalive task の `wsl` session に依存する。session が
  切れれば distro ごと落ち、Mac 側の forward も切れる（unit の
  `Restart=always` は distro 生存中の ssh 切断のみをカバー）。

## Windows クライアント経路 (root#144)

Windows host 上の実 client（tastile-desktop / ブラウザ / CLI）は
WSL2 localhost forwarding 経由で distro の loopback port に届く。
`app.localhost` / `api.localhost` の名前解決と Caddy internal CA の
trust が必要なため、管理者権限で 1 回だけ:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File windows-client-setup.ps1
```

script が行うこと（すべて冪等）:

1. hosts に `127.0.0.1 app.localhost api.localhost` を追加
2. caddy container から root CA を取り出し `LocalMachine\Root` へ import
   （TLS 検証の無効化はしない）
3. `https://api.localhost/v1/health` / `https://app.localhost/` を実測
4. `-SetDesktopEnv` 指定時は desktop 用 env
   （`TASTILE_WEB_BASE_URL` / `TASTILE_API_BASE_URL` /
   `TASTILE_WEB_ACCOUNT_URL`）をユーザー環境変数へ永続化

API 直接利用（desktop の data plane）は `https://api.localhost`。
`http://127.0.0.1:31470` も loopback 経由で使えるが、web/auth は
`BETTER_AUTH_URL=https://app.localhost` 前提のため https 名を使う。

### bridge 障害時の自動復旧（stack-heal 拡張）

`wsl --shutdown` / host 再起動後、docker は compose stack を戻すが
container 間 forwarding が死んだまま残ることがある（実測 2026-11-29:
api が db へ `PoolTimedOut` で crash loop、caddy→upstream dial timeout、
host 公開 port だけ docker-proxy 経由で応答）。この状態は api/worker
再起動では治らず docker daemon 再起動が必要。`stack-heal` は
api/worker 再起動で回復しない場合に caddy→api の container 内疎通を
probe し、死亡時のみ `systemctl restart docker` へ escalate する。

install（distro 内、root）:

```bash
install -m 0755 tastile-perm-stack-heal.sh /usr/local/bin/tastile-perm-stack-heal.sh
install -m 0644 tastile-perm-stack-heal.service /etc/systemd/system/
install -m 0644 tastile-perm-stack-heal.timer /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now tastile-perm-stack-heal.timer
```

## 公開範囲

全 service は distro 内 loopback bind + WSL2 localhost forwarding のみ。
物理 LAN・tailnet からは到達不能。Mac への到達は上記 reverse tunnel
（tailnet SSH のみ、認証は専用鍵）のみ。tailnet / 外部公開経路と
DNS・証明書は root#144 の決定待ち。

## idle power-off の抑止（root#155 B1 で実測）

WSL は「アイドル」と判断すると logind 経由で distro の power-off を要求する。この
distro では containerd/docker ごと再起動し、stack 全体が数秒 503 になる。実測では
`systemd-logind: The system will power off now!` が 30〜90 秒周期で出て、直後に
container uptime が 0 に戻る。恒久バックエンドの前提と矛盾するため、2 段で抑止する。

1. logind の idle action を無効化（distro 内へ install する）:

```bash
install -m 0644 99-tastile-perm-keepalive.conf /etc/systemd/logind.conf.d/99-tastile-perm-keepalive.conf
```

2. idle inhibitor を systemd unit として常駐:

```bash
install -m 0644 tastile-perm-idle-inhibit.service /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now tastile-perm-idle-inhibit.service
```

実測（2026-11-29 02:21 → 02:29）: 適用前は 30〜90 秒周期で power-off 要求と
docker 再起動が継続。適用後は power-off 要求 0 件、docker は 02:22 以降
continuous uptime、container も 5 分以上 uptime を保持。

注意: `systemd-inhibit` の option は `--who` / `--why` であり `--reason` ではない
（`--reason` を渡すと exit code 1 で unit が再起動ループする）。

## backup と age identity の運用（root#146）

`perm-backup.timer` が毎日 04:04 JST に `perm-backup.service` を起動し、
`tastile` / `tastile_auth` DB を dump → `/dev/shm` 経由で age 暗号化 →
`${PERM_BACKUP_ROOT}`（既定 `/mnt/c/WSL/perm-backup`）へ generation 単位で
保管する。直近の実測（2026-12-01 04:03 JST）は成功、backup root は約 17MB。

### 鍵の配置（現行）

- **recipient（公開側）**: distro の `/etc/tastile-perm/backup.env` にある
  `PERM_BACKUP_RECIPIENT`。script は未設定なら fail-closed で backup を
  拒否する（平文 backup を作らない）。
- **identity（秘密側）**: backup host には置かない。drill 用 default path
  は `/root/perm-backup.agekey` だが、drill 後に host から削除する運用。
  正本は別物理ホスト（現状 Mac）に保管し、`perm-restore.sh --identity`
  または `AGE_IDENTITY_FILE` で復元時にだけ distro へ一時配置する。
- **passphrase**: identity file が passphrase 保護の場合、その保管先は
  Infisical（project secrets SoT、ADR-0012/0015）とし、repo・Issue・
  PR・checkpoint には値を書かない。

### 失効・ローテーション手順

1. `age-keygen` で新 keypair を生成し、秘密側は上記と同じ別物理ホスト +
   Infisical 保管ルールで登録する。
2. distro の `/etc/tastile-perm/backup.env` の `PERM_BACKUP_RECIPIENT` を
   新 recipient へ更新（`systemctl restart perm-backup.service` は不要、
   次回 timer 実行から有効）。
3. 旧 recipient で暗号化済みの generation は retention の間は旧 identity
   で復号可能。retention は `perm-capacity.sh --prune 7`（最新 7 valid
   generation を保持、backup root が budget 超過時は古い順に追加削除）
   で管理する。旧 identity は残存 generation が全て削除されるまで保管し、
   その後は保管場所から削除して失効とする。
4. 旧 identity の漏洩が疑われる場合は手順 3 を待たず、旧 identity を
   即時削除し、残存 generation の復元可能性を「旧鍵なしでは不可」として
   記録する（backup の平文化は行わない）。

### 失敗通知

`PERM_BACKUP_NOTIFY_CMD`（`/etc/tastile-perm/backup.env`）を設定すると、
backup 失敗時に `tastile-perm-backup-alert.service` がそのコマンドを実行
する。未設定でも失敗は `/var/log/tastile-perm-backup.log` と
`${PERM_BACKUP_ROOT}/.last-status.json` に durable 記録される。外部到達
経路（ntfy / メール等）の選択は operator 判断で、選定後に backup.env へ
設定する。
