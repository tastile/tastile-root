
## 6. WSL idle power-off の観測（2026-11-29 17:1x–17:2x）

恒久 stack の稼働中に、WSL が distro の power-off を要求し、そのたびに
containerd/docker が再起動して全 container の uptime が 0 に戻る事象を観測した。

- 署名: `systemd-logind: The system will power off now!` → 直後に
  `tastile-perm-stack-heal` が `waiting for tastile-perm-db (state=starting)` を
  記録 → 5 秒後に `api reports database=reachable`
- 恒久スタックの**データ**は失われない（volume 永続、heal で復帰）だが、
  container が 1〜2 分周期で再作成されるため:
  - Windows host からの loopback 到達（WSL の localhost forwarding）が断続的に切れる
  - 「uptime」を根拠にした稼働保証abitできない

 countermeasures（実測）:

1. `/etc/systemd/logind.conf.d/99-tastile-perm-keepalive.conf` に
   `IdleAction=ignore`（`systemd-analyze cat-config systemd/logind.conf` で
   反映済みを確認）
2. `tastile-perm-idle-inhibit.service`（`systemd-inhibit --what=idle:sleep
   --mode=block --who=… --why=… sleep infinity`）— 注意: `systemd-inhibit` の
   option は `--who` / `--why` であり `--reason` ではない（`--reason` を渡すと
   exit 1 で unit が再起動ループする）
3. Windows Task Scheduler `TastilePermanentBackend` が `wsl.exe -d tastile-perm
   -u root -- /usr/local/bin/tastile-perm-keepalive` の client session を保持

## 7. ホスト側バックアップの運用上の注意

- Windows OpenSSH の scp/sftp subsystem は本機で使えない（`Connection closed`）。
  オフホスト退避は `cmd /c type <file>` の標準出力 + SSH チャネルで行う
- バックアップ世代は `perm-capacity.sh --prune <keep>` で整理できる

## 8. バックアップ v2 — 整合点・manifest・隔離復元 drill（2026-11-29 20:4x–21:0x JST）

root#146 レビュー（@34445be8）指摘を受け、`perm-backup.sh` / `perm-restore.sh` /
`perm-capacity.sh` を作り直し、unit を repo 管理下に置いた。

### 設計

- **整合点**: dump 中は writer container（api / worker / web）を `docker pause`
  し、core/auth の 2 dump が同一論理時点を反映する。`pg_current_wal_lsn()` を
  window 前後で manifest に記録（実測 `0/CE41788 -> 0/CE41788` で不変を確認）
- **平文 hygiene**: dump は `/dev/shm`（tmpfs）にのみ置き、age 暗号化後に
  即削除。backup volume（C:）には `.age` しか書かない
- **manifest v2**: `manifest.json` を tmp → rename で原子的に確定。内容は
  timestamp / label / host / compose project / consistency（pause 対象と
  WAL LSN）/ 各 container の image ref+sha256 / `v1_migration` 最大 version /
  compose・env ファイルの sha256（値は記録しない）/ recipient / files[]
  （name・sha256・bytes・kind・database）/ counts（db 別の構造化 object）
- **globals**: `pg_dumpall -g` を `globals.sql.age` として同梱。roles /
  権限 / identity を別環境へ復元するために必要
- **fail closed**: checksum・count・dump・転送のいずれかの失敗で非 0 終了し
  `INCOMPLETE` marker と `.last-status.json`（result=failed）を残す。
  `|| true` による成功扱いは全廃
- **世代管理**: `perm-capacity.sh --prune <keep>` は **valid 世代のみ**を対象に
  最新 keep 件＋`PERM_BACKUP_BUDGET_GB`（既定 20GiB）予算で古い順に削除。
  valid = `manifest.json` あり・`INCOMPLETE` なし。最新 valid 世代は予算超過
  でも削除しない。invalid 世代（失敗 run の残骸・外部 dir）は報告のみで
  自動削除しない
- **通知**: `perm-backup.service` に `OnFailure=tastile-perm-backup-alert.service`
  を追加。失敗を `/var/log/tastile-perm-backup.log` に記録し、
  `PERM_BACKUP_NOTIFY_CMD` が `/etc/tastile-perm/backup.env` に設定されていれば
  実行する（外部通知経路は operator が差し込む）

### 復元側

- `SHA256SUMS`（manifest 自身を含む全 artefact）検証 → manifest cross-check
  （files[] と実ファイルの過不足・sha256 一致、python3 で parse）→ 復号 →
  `pg_restore --list` 再検証 → DB 別 mapping（`--map src=dst`、legacy は
  `--target-db`）→ counts を manifest と照合し不一致は失敗
- `--with-globals` で roles を適用（既存 role の重複エラーは許容し、dump が
  作った全 role の存在を事後検証して fail closed）
- `--preserve-ownership` で owner/権限を維持（既定は `--no-owner
  --no-privileges`）
- 復元先に live 名を既定で使わない（mapping 必須）

### 実測（generation `20261129T113847Z-manual-v2`）

| 項目 | 結果 |
| --- | --- |
| backup 所要 | 17 秒（pause window 内で両 DB dump + globals + counts） |
| 整合点 | WAL LSN 前後一致、writers 3 container pause/unpause 確認 |
| 復元（隔離環境） | fresh `postgres:16-alpine` container へ globals+2 DB を
  `--with-globals --preserve-ownership` で復元。owners 13 / source_tiles 39 /
  tiles 93 / placements 7826 / auth_users 14 が manifest と全件一致 |
| service 復帰 | 同一 image の api を drill network で起動 → `/v1/health` 200、
  bridge auth（`x-tastile-web-bridge-secret` + session-user）で
  `GET /v1/source-tiles` → 200・8 件、`GET /v1/source-tiles/{id}` → 200。
  worker `/app/worker` も restored DB に対し drain を継続（delivery 送信は
  drill 内 http endpoint へ向けたが per-item failure は仕様上非致命） |
| RTO 実測 | backup 完了 → api healthy + 認証 readback 成功まで **約 60 秒**
  （RTO 4h に対し十分内）。RPO は日次 timer + backup 17 秒で 24h 以内 |
| オフホスト退避 | Mac（別物理ホスト）へ SSH で全 artefact を転送し
  `sha256sum -c` 全件 OK。age identity は drill 後にホストから削除済み |
| 平文残存 | backup root 配下に `.dump` / `.sql` 平文なし。旧平文世代
  `20261129T094000Z-decrypted` は `encrypted1` の複製のため削除、
  `20261129T035339Z-drill1` は `.age` 化 + manifest v1 で保全 |

### 残件

- age identity の保護（passphrase / 保管場所 / 失効）は未定義。identity は
  Mac 側の `.tmp/perm-keys/` にあり Git 管理外。定期的な restore drill で
  identity の実効性を維持する
- `PERM_BACKUP_NOTIFY_CMD` の具体的な通知先（ntfy 等）は未設定。失敗記録は
  durable だが外部到達は operator 設定待ち
- web（better-auth）container を含む完全な第 2 stack での UI sign-in 復旧
  drill は未実施。bridge auth → core readback と worker drain は実測済み

