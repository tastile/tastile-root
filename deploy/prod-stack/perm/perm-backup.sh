#!/usr/bin/env bash
# perm-backup.sh — take an encrypted, verifiable backup of the permanent
# backend's databases (root#155 B4, root#146).
#
# Properties this script guarantees:
#   - **read-only for the live databases**: it only dumps; it never mutates.
#   - **fail closed**: any failed step aborts with a non-zero exit and marks
#     the generation as incomplete (`INCOMPLETE` marker), so a partial backup
#     is never mistaken for a usable one and is never pruned silently.
#   - **integrity**: every dump is verified with `pg_restore --list` before it
#     is stored, and a SHA256 is recorded for the stored artefact.
#   - **encrypted at rest**: when `PERM_BACKUP_RECIPIENT` (an age recipient)
#     is set, the plaintext dump is removed and only the ciphertext is kept.
#     The recipient's private key stays off-host, so a restore needs the key.
#   - **off the WSL VHDX**: the backup lands on the Windows host (C:). D: is
#     excluded on purpose (root#143: D: reports "Full Repair Needed").
#
# Usage:
#   perm-backup.sh [--dir <backup-dir>] [--label <label>]
#
# Prints the backup directory on stdout.

set -uo pipefail

BACKUP_ROOT="${PERM_BACKUP_ROOT:-/mnt/c/WSL/perm-backup}"
RECIPIENT="${PERM_BACKUP_RECIPIENT:-}"
LABEL="manual"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --dir) BACKUP_ROOT="$2"; shift 2 ;;
    --label) LABEL="$2"; shift 2 ;;
    --recipient) RECIPIENT="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

DB_CONTAINER="${PERM_DB_CONTAINER:-tastile-perm-db}"
PG_USER="${PERM_PG_USER:-tastile_admin}"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
TARGET="${BACKUP_ROOT}/${STAMP}-${LABEL}"

log() { echo "[perm-backup] $(date -u +%Y-%m-%dT%H:%M:%SZ) $*"; }
fail() {
  log "FAILED: $*"
  mkdir -p "$TARGET" 2>/dev/null && : > "${TARGET}/INCOMPLETE" 2>/dev/null
  exit 1
}

command -v age >/dev/null 2>&1 || { log "age is not installed; refusing to store an unencrypted backup"; exit 2; }
[ -n "$RECIPIENT" ] || fail "PERM_BACKUP_RECIPIENT is not set; refusing to store an unencrypted backup"

mkdir -p "$TARGET" || fail "cannot create $TARGET"

log "backing up databases from $DB_CONTAINER into $TARGET (age recipient ${RECIPIENT})"

FILES=""
for db in tastile tastile_auth; do
  plain="${TARGET}/${db}.dump"
  cipher="${TARGET}/${db}.dump.age"
  log "dump $db"
  docker exec "$DB_CONTAINER" pg_dump -U "$PG_USER" -d "$db" -Fc > "$plain" \
    || fail "pg_dump failed for $db"

  # Integrity: the dump must be readable by pg_restore before we store it.
  docker exec -i "$DB_CONTAINER" pg_restore --list < "$plain" >/dev/null 2>&1 \
    || fail "dump for $db failed the pg_restore --list integrity check"

  size="$(wc -c < "$plain" | tr -d ' ')"
  [ "$size" -gt 0 ] || fail "dump for $db is empty"

  age -r "$RECIPIENT" -o "$cipher" "$plain" || fail "age encryption failed for $db"
  rm -f "$plain"
  FILES="$FILES $cipher"
done

# Row-count summary: what the backup contains, verifiable after a restore.
docker exec "$DB_CONTAINER" psql -U "$PG_USER" -d tastile -tAc \
  "select 'owners='||count(*) from v1_owner union all select 'source_tiles='||count(*) from v1_source_tile union all select 'tiles='||count(*) from v1_tile union all select 'placements='||count(*) from v1_placement;" \
  > "${TARGET}/counts-core.txt" 2>/dev/null || fail "cannot read the core row counts"
docker exec "$DB_CONTAINER" psql -U "$PG_USER" -d tastile_auth -tAc \
  "select 'auth_users='||count(*) from \"user\";" \
  > "${TARGET}/counts-auth.txt" 2>/dev/null || fail "cannot read the auth row counts"
cat "${TARGET}/counts-core.txt" "${TARGET}/counts-auth.txt" > "${TARGET}/counts.txt"

# Manifest: the restore script refuses to run without it.
{
  echo '{'
  echo "  \"timestamp\": \"$(date -u +%Y-%m-%dT%H:%M:%SZ)\","
  echo "  \"label\": \"${LABEL}\","
  echo "  \"host\": \"$(hostname)\","
  echo "  \"compose_project\": \"${COMPOSE_PROJECT_NAME:-tastile-perm}\","
  echo "  \"recipient\": \"${RECIPIENT}\","
  echo "  \"encrypted\": true,"
  echo "  \"files\": ["
  first=1
  for f in $FILES; do
    sha="$(sha256sum "$f" | awk '{print $1}')"
    bytes="$(wc -c < "$f" | tr -d ' ')"
    [ $first -eq 1 ] || echo ","
    first=0
    echo "    {\"name\": \"$(basename "$f")\", \"sha256\": \"${sha}\", \"bytes\": ${bytes}}"
  done
  echo '  ],'
  echo '  "counts": {'
  echo "    \"core\": \"$(tr '\n' ' ' < "${TARGET}/counts-core.txt" | sed 's/ *$//')\""
  echo "  },"
  echo '  "counts_auth": "'"$(tr '\n' ' ' < "${TARGET}/counts-auth.txt" | sed 's/ *$//')"'"'
  echo '}'
} > "${TARGET}/manifest.json" || fail "cannot write the manifest"

( cd "$TARGET" && sha256sum ./*.age > SHA256SUMS ) || fail "cannot write SHA256SUMS"

log "backup complete (encrypted, verified, manifest written)"
du -sh "$TARGET" 2>/dev/null || true
cat "${TARGET}/counts.txt" 2>/dev/null || true
echo "$TARGET"
