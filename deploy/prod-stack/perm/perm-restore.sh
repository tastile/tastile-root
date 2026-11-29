#!/usr/bin/env bash
# perm-restore.sh — restore a permanent-backend backup, fail closed
# (root#155 B4, root#146).
#
# The restore path is deliberately strict:
#   - a generation without `manifest.json` is refused (an incomplete backup)
#   - every stored artefact must match the SHA256 in the manifest
#   - an encrypted backup needs the age identity; without it the script stops
#     instead of restoring something it cannot authenticate
#   - `pg_restore` errors abort the run; a partially restored database is
#     reported as failed, not as a success
#
# Usage:
#   perm-restore.sh --from <backup-dir> --target-db <db-name> [--verify-only]
#                    [--identity <age-identity-file>]
#
# The target database is created when it does not exist. Nothing outside the
# target database is touched.

set -uo pipefail

SOURCE=""
TARGET_DB=""
VERIFY_ONLY=0
IDENTITY="${AGE_IDENTITY_FILE:-}"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --from) SOURCE="$2"; shift 2 ;;
    --target-db) TARGET_DB="$2"; shift 2 ;;
    --identity) IDENTITY="$2"; shift 2 ;;
    --verify-only) VERIFY_ONLY=1; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

DB_CONTAINER="${PERM_DB_CONTAINER:-tastile-perm-db}"
PG_USER="${PERM_PG_USER:-tastile_admin}"
WORKDIR="$(mktemp -d)"

log() { echo "[perm-restore] $(date -u +%Y-%m-%dT%H:%M:%SZ) $*"; }
fail() { log "FAILED: $*"; exit 1; }

[ -n "$SOURCE" ] || fail "--from is required"
[ -d "$SOURCE" ] || fail "backup directory ${SOURCE} does not exist"
[ -f "${SOURCE}/manifest.json" ] || fail "no manifest.json in ${SOURCE} (incomplete or foreign backup)"
[ -f "${SOURCE}/INCOMPLETE" ] && fail "generation ${SOURCE} is marked INCOMPLETE"

command -v age >/dev/null 2>&1 || fail "age is not installed; cannot decrypt the backup"

log "verifying checksums"
( cd "$SOURCE" && sha256sum --check --status SHA256SUMS ) \
  || fail "checksum verification failed for ${SOURCE}"

log "manifest: $(tr -d '\n' < "${SOURCE}/manifest.json" | head -c 400)"

if [ "$VERIFY_ONLY" = "1" ]; then
  log "verify-only: checksums and manifest are valid"
  exit 0
fi

[ -n "$TARGET_DB" ] || fail "--target-db is required"

# Source artefacts: either encrypted (\*.dump.age, needs the age identity) or
# already decrypted (\*.dump, e.g. decrypted on the off-host key holder).
shopt -s nullglob
encrypted=("${SOURCE}"/*.dump.age)
decrypted=("${SOURCE}"/*.dump)
shopt -u nullglob

if [ "${#encrypted[@]}" -gt 0 ]; then
  for cipher in "${encrypted[@]}"; do
    plain="${WORKDIR}/$(basename "$cipher" .age)"
    if [ -n "$IDENTITY" ]; then
      age -d -i "$IDENTITY" -o "$plain" "$cipher" || fail "cannot decrypt $(basename "$cipher")"
    elif [ -n "${AGE-SECRET-KEY:-}" ]; then
      age -d -o "$plain" "$cipher" || fail "cannot decrypt $(basename "$cipher")"
    else
      fail "no age identity available (use --identity or AGE-SECRET-KEY); refusing to restore"
    fi
  done
elif [ "${#decrypted[@]}" -gt 0 ]; then
  log "using already decrypted dumps (decrypted on the key holder host)"
  for plain in "${decrypted[@]}"; do
    cp "$plain" "${WORKDIR}/"
  done
else
  fail "no dump artefacts found in ${SOURCE}"
fi

for plain in "${WORKDIR}"/*.dump; do
  [ -e "$plain" ] || continue
  docker exec -i "$DB_CONTAINER" pg_restore --list < "$plain" >/dev/null 2>&1 \
    || fail "$(basename "$plain") failed the pg_restore --list check"
done

db_exists="$(docker exec "$DB_CONTAINER" psql -U "$PG_USER" -d postgres -tAc \
  "select 1 from pg_database where datname='${TARGET_DB}';" 2>/dev/null | tr -d '[:space:]')"
if [ "$db_exists" != "1" ]; then
  log "creating target database ${TARGET_DB}"
  docker exec "$DB_CONTAINER" psql -U "$PG_USER" -d postgres -c "create database ${TARGET_DB};" \
    || fail "cannot create the target database ${TARGET_DB}"
fi

for plain in "${WORKDIR}"/*.dump; do
  [ -e "$plain" ] || continue
  log "restoring $(basename "$plain") into ${TARGET_DB}"
  docker exec -i "$DB_CONTAINER" pg_restore -U "$PG_USER" -d "$TARGET_DB" \
    --no-owner --no-privileges < "$plain" || fail "pg_restore failed for $(basename "$plain")"
done

log "restored row counts in ${TARGET_DB}:"
docker exec "$DB_CONTAINER" psql -U "$PG_USER" -d "$TARGET_DB" -tAc \
  "select 'owners='||count(*) from v1_owner union all select 'source_tiles='||count(*) from v1_source_tile union all select 'tiles='||count(*) from v1_tile union all select 'placements='||count(*) from v1_placement;" 2>/dev/null || true
docker exec "$DB_CONTAINER" psql -U "$PG_USER" -d "$TARGET_DB" -tAc \
  "select 'auth_users='||count(*) from \"user\";" 2>/dev/null || true

log "expected counts from the manifest:"
cat "${SOURCE}/counts.txt" 2>/dev/null || true

rm -rf "$WORKDIR"
log "restore complete"
