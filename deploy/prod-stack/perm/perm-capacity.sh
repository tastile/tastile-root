#!/usr/bin/env bash
# perm-capacity.sh — capacity report for the permanent backend host
# (root#152, root#170).
#
# The permanent backend lives on the always-on Windows host. The host's C:
# volume carries the WSL VHDX, the Docker images, and the backup directory,
# so it is the resource that can take the backend down. D: is deliberately
# excluded: `Get-Volume` reports it as `Full Repair Needed`.
#
# Usage:
#   perm-capacity.sh [--prune <keep>]   # prune old backup generations
#
# `--prune <keep>` keeps the newest <keep> backup directories and removes the
# older ones. It only ever touches the backup root.

set -uo pipefail

BACKUP_ROOT="${PERM_BACKUP_ROOT:-/mnt/c/WSL/perm-backup}"
KEEP=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --prune) KEEP="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

DB_CONTAINER="${PERM_DB_CONTAINER:-tastile-perm-db}"
PG_USER="${PERM_PG_USER:-tastile_admin}"
MIN_FREE_GB="${PERM_MIN_FREE_GB:-4}"

log() { echo "[perm-capacity] $(date -u +%Y-%m-%dT%H:%M:%SZ) $*"; }

bytes_to_gb() { awk -v b="$1" 'BEGIN { printf "%.1f", b / 1024 / 1024 / 1024 }'; }

echo "=== host volumes ==="
df -h /mnt/c 2>/dev/null | tail -1
free_gb="$(df -B1 --output=avail /mnt/c 2>/dev/null | tail -1 | tr -d ' ')"
if [ -n "$free_gb" ] && [ "$free_gb" -gt 0 ] 2>/dev/null; then
  echo "C: free = $(bytes_to_gb "$free_gb") GiB (floor ${MIN_FREE_GB} GiB)"
  floor_bytes=$((MIN_FREE_GB * 1024 * 1024 * 1024))
  if [ "$free_gb" -lt "$floor_bytes" ]; then
    echo "STATUS=LOW free space below the ${MIN_FREE_GB} GiB floor"
  else
    echo "STATUS=OK"
  fi
fi

echo "=== docker usage ==="
docker system df 2>/dev/null | head -5

echo "=== databases ==="
if docker ps --format '{{.Names}}' | grep -qx "$DB_CONTAINER"; then
  docker exec "$DB_CONTAINER" psql -U "$PG_USER" -d postgres -tAc \
    "select datname || '=' || pg_size_pretty(pg_database_size(datname)) from pg_database where datname in ('tastile','tastile_auth') order by datname;" 2>/dev/null
else
  echo "database container ${DB_CONTAINER} is not running"
fi

echo "=== backups ==="
if [ -d "$BACKUP_ROOT" ]; then
  du -sh "$BACKUP_ROOT" 2>/dev/null
  mapfile -t gens < <(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d | sort)
  echo "generations=${#gens[@]}"
  printf '%s\n' "${gens[@]:-}" | sed 's|^|  |'
  if [ -n "$KEEP" ]; then
    total=${#gens[@]}
    if [ "$total" -gt "$KEEP" ]; then
      for old in "${gens[@]:0:$((total - KEEP))}"; do
        log "pruning $old"
        rm -rf "$old"
      done
      log "kept the newest ${KEEP} generations"
    else
      log "nothing to prune (${total} generations <= keep ${KEEP})"
    fi
    df -h /mnt/c 2>/dev/null | tail -1
  fi
else
  echo "no backup directory at ${BACKUP_ROOT}"
fi
