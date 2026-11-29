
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
