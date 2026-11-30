#!/usr/bin/env bash
# perm-capacity.sh — capacity report and bounded pruning for the permanent
# backend host (root#152, root#170, root#146).
#
# The permanent backend lives on the always-on Windows host.  The host's C:
# volume carries the WSL VHDX, the Docker images, and the backup directory,
# so it is the resource that can take the backend down.  D: is deliberately
# excluded: `Get-Volume` reports it as `Full Repair Needed`.
#
# Pruning rules (fail safe):
#   - only *valid* generations are ever deleted: a generation is valid when
#     it has `manifest.json` and no `INCOMPLETE` marker
#   - the newest valid generation is never deleted, even over budget
#   - invalid generations (failed runs, foreign directories) are reported
#     but never auto-deleted
#   - `--prune <keep>` keeps the newest <keep> valid generations, then
#     keeps deleting oldest valid generations while the backup root exceeds
#     PERM_BACKUP_BUDGET_GB (default 20 GiB)
#
# Usage:
#   perm-capacity.sh [--prune <keep>]

set -uo pipefail

BACKUP_ROOT="${PERM_BACKUP_ROOT:-/mnt/c/WSL/perm-backup}"
KEEP=""
BUDGET_GB="${PERM_BACKUP_BUDGET_GB:-20}"
MIN_FREE_GB="${PERM_MIN_FREE_GB:-4}"
DB_CONTAINER="${PERM_DB_CONTAINER:-tastile-perm-db}"
PG_USER="${PERM_PG_USER:-tastile_admin}"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --prune) KEEP="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

log() { echo "[perm-capacity] $(date -u +%Y-%m-%dT%H:%M:%SZ) $*"; }
bytes_to_gb() { awk -v b="$1" 'BEGIN { printf "%.1f", b / 1024 / 1024 / 1024 }'; }

dir_bytes() { du -sb "$1" 2>/dev/null | awk '{print $1}'; }

is_valid_gen() {
  [ -f "$1/manifest.json" ] && [ ! -f "$1/INCOMPLETE" ]
}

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
  valid=()
  invalid=()
  for g in "${gens[@]}"; do
    if is_valid_gen "$g"; then valid+=("$g"); else invalid+=("$g"); fi
  done
  echo "generations=${#gens[@]} valid=${#valid[@]} invalid=${#invalid[@]}"
  printf '%s\n' "${valid[@]:-}" | sed 's/^|  valid  |/'
  printf '%s\n' "${invalid[@]:-}" | sed 's/^|  invalid|/'
  total_bytes="$(dir_bytes "$BACKUP_ROOT")"
  echo "backup_root_bytes=${total_bytes} budget_gb=${BUDGET_GB}"

  if [ -n "$KEEP" ]; then
    case "$KEEP" in ''|*[!0-9]*) echo "--prune requires a numeric keep count" >&2; exit 2 ;; esac
    # Candidates: every valid generation except the newest (oldest first).
    candidates=()
    if [ "${#valid[@]}" -gt 1 ]; then
      candidates=("${valid[@]:0:${#valid[@]}-1}")
    fi
    budget_bytes=$((BUDGET_GB * 1024 * 1024 * 1024))
    for g in "${candidates[@]}"; do
      # Stop once we are down to KEEP valid generations.
      [ "${#valid[@]}" -le "$KEEP" ] && break
      # Stop once the root fits the budget.
      [ "$total_bytes" -le "$budget_bytes" ] && break
      g_bytes="$(dir_bytes "$g")"
      log "pruning valid generation $g (${g_bytes} bytes)"
      if rm -rf "$g"; then
        total_bytes=$((total_bytes - ${g_bytes:-0}))
        # remove from valid list (oldest-first order preserved)
        valid=("${valid[@]:1}")
      else
        log "WARN: could not remove $g"
      fi
    done
    log "kept ${#valid[@]} valid generations (keep=${KEEP} budget=${BUDGET_GB}GiB)"
    df -h /mnt/c 2>/dev/null | tail -1
  fi
else
  echo "no backup directory at ${BACKUP_ROOT}"
fi
