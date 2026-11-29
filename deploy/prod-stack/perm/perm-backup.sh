#!/usr/bin/env bash
# perm-backup.sh — take a restorable backup of the permanent backend's
# databases (root#155 B4, root#146).
#
# Scope and safety:
#   - Runs inside the dedicated `tastile-perm` distro; it only reads from
#     the running PostgreSQL container and writes files under the backup
#     directory. It never mutates the live databases.
#   - The backup lands on the Windows host (C:) so a single disk failure of
#     the WSL VHDX cannot take the backup with it. D: is excluded on purpose
#     (root#143: D: reports "Full Repair Needed").
#   - The dump is custom-format (pg_dump -Fc) so `pg_restore` can restore a
#     single database or a subset of tables.
#
# Usage:
#   perm-backup.sh [--dir <backup-dir>] [--label <label>]
#
# Outputs the backup directory on stdout so a caller can copy it off-host.

set -uo pipefail

BACKUP_ROOT="${PERM_BACKUP_ROOT:-/mnt/c/WSL/perm-backup}"
LABEL="manual"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --dir) BACKUP_ROOT="$2"; shift 2 ;;
    --label) LABEL="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

DB_CONTAINER="${PERM_DB_CONTAINER:-tastile-perm-db}"
PG_USER="${PERM_PG_USER:-tastile_admin}"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
TARGET="${BACKUP_ROOT}/${STAMP}-${LABEL}"

log() { echo "[perm-backup] $(date -u +%Y-%m-%dT%H:%M:%SZ) $*"; }

mkdir -p "$TARGET" || { log "cannot create $TARGET"; exit 1; }

log "backing up databases from $DB_CONTAINER into $TARGET"
for db in tastile tastile_auth; do
  log "dump $db"
  docker exec "$DB_CONTAINER" pg_dump -U "$PG_USER" -d "$db" -Fc \
    > "${TARGET}/${db}.dump" || { log "pg_dump failed for $db"; exit 1; }
done

# Row-count summary next to the dumps makes a restore verifiable without
# re-reading the live database.
docker exec "$DB_CONTAINER" psql -U "$PG_USER" -d tastile -tAc \
  "select 'owners='||count(*) from v1_owner union all select 'source_tiles='||count(*) from v1_source_tile union all select 'tiles='||count(*) from v1_tile union all select 'placements='||count(*) from v1_placement;" \
  > "${TARGET}/counts-core.txt" 2>/dev/null || true
docker exec "$DB_CONTAINER" psql -U "$PG_USER" -d tastile_auth -tAc \
  "select 'auth_users='||count(*) from \"user\";" \
  > "${TARGET}/counts-auth.txt" 2>/dev/null || true

cat "${TARGET}/counts-core.txt" "${TARGET}/counts-auth.txt" > "${TARGET}/counts.txt" 2>/dev/null || true

sha256sum "${TARGET}"/*.dump > "${TARGET}/SHA256SUMS" 2>/dev/null || true

log "backup complete"
du -sh "$TARGET" 2>/dev/null || true
cat "${TARGET}/counts.txt" 2>/dev/null || true
echo "$TARGET"
