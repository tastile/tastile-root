# 恒久バックエンドのバックアップ / 復元 drill 記録（root#146, root#152, root#170）

2026-11-29 実行。恒久バックエンド（`tastile-perm` / 専用 WSL2 distro / PostgreSQL 16）
のバックアップ取得と **復元可能性の drill** を実測した。公開・SoT 切替・費用変更は
対象外。

## 1. バックアップ手順

正本スクリプト: `deploy/prod-stack/perm/perm-backup.sh`（distro 内で実行）。

```bash
# distro 内
install -m 0755 perm-backup.sh /usr/local/bin/perm-backup.sh
perm-backup.sh --label drill1
```

- 対象 DB: Core `tastile` / Auth `tastile_auth`（`pg_dump -Fc` custom format）
- 出力先: `C:\WSL\perm-backup\<UTC timestamp>-<label>/`（Windows ホストの C: 上の
  `/mnt/c/WSL/...`）。**D: は使わない**（root#143: D: は `Full Repair Needed` 状態で
  恒久環境から除外済み）
- 同時に `counts.txt`（主要テーブルの行数）と `SHA256SUMS` を出力し、復元検証を
  行わないでも「何が入っていたか」を確認できるようにする
- 読み取り専用: live DB は一切変更しない

実測結果（2026-11-29T03:53:39Z）:

```
/mnt/c/WSL/perm-backup/20261129T035339Z-drill1/
  tastile.dump        2,687,396 bytes
  tastile_auth.dump     16,809 bytes
  counts.txt  owners=13 / source_tiles=39 / tiles=93 / placements=7823 / auth_users=14
  SHA256SUMS  6602c33c756f4e07c9d7df9eaab1f5dccca2e1d2a2a79703d089431883a21d52  tastile.dump
```

## 2. オフホストへの退避（別物理ホスト）

Windows OpenSSH の scp/sftp subsystem が本機では利用できない（`Connection closed`）ため、
`cmd /c type <file>` の標準出力を SSH チャネル経由で Mac へ転送した。

- Mac 側受領: `.tmp/perm-backup/tastile.dump`（2.6 MB）
- **SHA256 が Windows 側 `SHA256SUMS` と一致**（`6602c33c…a21d52`）→ 転送路上の破損なし
- バックアップは恒久ホストの VHDX 外（C: 直下）＋別物理ホスト（Mac）の 2 箇所に存在

## 3. 復元 drill（実測）

恒久ホストの PostgreSQL に **使い捨て DB** を作り、バックアップから復元して行数を
比較した（live DB は無変更）。

```bash
createdb restore_drill_20261129
cat tastile.dump      | pg_restore -d restore_drill_20261129      --no-owner --no-privileges
createdb restore_drill_20261129_auth
cat tastile_auth.dump | pg_restore -d restore_drill_20261129_auth --no-owner --no-privileges
```

| 指標 | バックアップ metadata | 復元後 | live（比較用） |
| --- | --- | --- | --- |
| owners | 13 | 13 | 13 |
| source_tiles | 39 | 39 | 39 |
| tiles | 93 | 93 | 93 |
| placements | 7823 | 7823 | 7823 |
| auth_users | 14 | 14 | 14 |

drill 用 DB は検証後に `DROP DATABASE` で削除済み（恒久スタックの DB 一覧に残らない）。

## 4. 実測した容量・ホスト状態（root#152 / root#170 へ）

| 対象 | 実測 |
| --- | --- |
| Windows `C:` | 475 GB 中 空き 16.1 GB（93% 使用）。専用 distro の VHDX 成長余地が逼迫 |
| Windows `D:` | `Warning / Full Repair Needed`（`Get-Volume`）。恒久環境からは除外済（root#143） |
| WSL kernel | `I/O error, dev sdd` を観測（VHDX 側の I/O 障害） |
| 開発ホスト Mac | colima の containerd metadata に `input/output error` が発生し、`docker pull` / 新規 container 作成が失敗。受入 stack（`tastile-prod-acc` / `tastile-prod-https`）の **db / web が unhealthy**。Mac 側 colima ディスクの健全性が要対応（恒久スタックとは別ホスト） |

## 5. 未対応 / 次

- バックアップの **定期実行**: `perm-backup.sh` は手動実行。systemd timer 化と
  オフホスト退避（age 暗号化の所在は要判断）は未着手
- **容量ガード**: C: 空き 16 GB に対し、backup ディレクトリは C: Responder に置かれる。
  保持数 / 世代ごとの上限 넣는運用は未定義（#152）
- Mac 側 colima ディスク障害は別チケット（恒久スタックは Windows ホスト側にあるため
  恒久バックエンドの可用性には影響しないが、**受入 stack の検証基盤**としては要修理）
