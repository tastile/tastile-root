#!/usr/bin/env bash
# perm-backup.sh — take an encrypted, consistent, verifiable backup of the
# permanent backend's databases (root#146 / root#155 B4).
#
# Properties this script guarantees:
#   - **read-only for the live databases**: it only dumps; it never mutates.
#   - **consistent point**: writer containers (api / worker / web) are paused
#     for the dump window, so the core and auth dumps reflect the same
#     logical instant.  The WAL LSN before and after the window is recorded
#     in the manifest as evidence.
#   - **fail closed**: any failed step aborts with a non-zero exit, marks the
#     generation `INCOMPLETE`, and records the failure in the status file.
#     A partial backup is never mistaken for a usable one.
#   - **plaintext hygiene**: dumps are staged on tmpfs (`/dev/shm`) and
#     encrypted before anything is written to the backup volume.  Plaintext
#     never touches the Windows host disk.
#   - **encrypted at rest**: `PERM_BACKUP_RECIPIENT` (an age recipient) is
#     required; the private key stays off-host, so a restore needs the key.
#   - **verifiable**: every custom-format dump must pass `pg_restore --list`
#     before encryption, and SHA256 sums are recorded for every artefact.
#   - **off the WSL VHDX**: the backup lands on the Windows host (C:).  D: is
#     excluded on purpose (root#143: D: reports "Full Repair Needed").
#
# Usage:
#   perm-backup.sh [--dir <backup-dir>] [--label <label>] [--recipient <age-recipient>]
#
# Prints the backup directory on stdout.  Exit 0 only when the generation is
# complete and verified.

set -uo pipefail

BACKUP_ROOT="${PERM_BACKUP_ROOT:-/mnt/c/WSL/perm-backup}"
RECIPIENT="${PERM_BACKUP_RECIPIENT:-}"
LABEL="manual"
DB_CONTAINER="${PERM_DB_CONTAINER:-tastile-perm-db}"
PG_USER="${PERM_PG_USER:-tastile_admin}"
PROJECT="${COMPOSE_PROJECT_NAME:-tastile-perm}"
REPO_DIR="${PERM_REPO_DIR:-/root/tastile/tastile-root}"
# Containers that can write to either database.  Pausing them for the dump
# window is what makes the core/auth pair a single consistent point.
WRITER_CONTAINERS="${PERM_WRITER_CONTAINERS:-${PROJECT}-api ${PROJECT}-worker ${PROJECT}-web}"
DBS="${PERM_BACKUP_DBS:-tastile tastile_auth}"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --dir) BACKUP_ROOT="$2"; shift 2 ;;
    --label) LABEL="$2"; shift 2 ;;
    --recipient) RECIPIENT="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

# Labels land inside the manifest; keep them to a safe character set.
case "$LABEL" in
  *[!A-Za-z0-9._-]*) echo "label may only contain [A-Za-z0-9._-]" >&2; exit 2 ;;
esac

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
TARGET="${BACKUP_ROOT}/${STAMP}-${LABEL}"
STATUS_FILE="${BACKUP_ROOT}/.last-status.json"
STAGE=""
PAUSED=""
PAUSED_SNAPSHOT=""

log() { echo "[perm-backup] $(date -u +%Y-%m-%dT%H:%M:%SZ) $*"; }

unpause_writers() {
  for c in $PAUSED; do
    docker unpause "$c" >/dev/null 2>&1 || log "WARN: could not unpause $c"
  done
  PAUSED=""
}

cleanup() {
  unpause_writers
  [ -n "$STAGE" ] && rm -rf "$STAGE"
}
trap cleanup EXIT

write_status() {
  # $1 = result, $2 = detail, $3 = generation (may be empty)
  local result="$1" detail="$2" gen="${3:-}"
  mkdir -p "$BACKUP_ROOT" 2>/dev/null || return 0
  local tmp="${STATUS_FILE}.tmp.$$"
  {
    echo '{'
    echo "  \"last_run_at\": \"$(date -u +%Y-%m-%dT%H:%M:%SZ)\","
    echo "  \"result\": \"${result}\","
    echo "  \"detail\": \"${detail}\","
    echo "  \"generation\": \"${gen}\""
    echo '}'
  } > "$tmp" 2>/dev/null && mv -f "$tmp" "$STATUS_FILE" 2>/dev/null || rm -f "$tmp"
}

fail() {
  log "FAILED: $*"
  # Only generations that reached the staging step get an INCOMPLETE marker;
  # pre-flight failures (missing recipient, db down) leave no directory.
  if [ -n "$STAGE" ]; then
    mkdir -p "$TARGET" 2>/dev/null && : > "${TARGET}/INCOMPLETE" 2>/dev/null
  fi
  local detail
  detail="$(printf '%s' "$*" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr '\n' ' ')"
  write_status failed "$detail" "$(basename "$TARGET")"
  exit 1
}

command -v age >/dev/null 2>&1 || { log "age is not installed; refusing to store an unencrypted backup"; exit 2; }
command -v docker >/dev/null 2>&1 || fail "docker is not available"
[ -n "$RECIPIENT" ] || fail "PERM_BACKUP_RECIPIENT is not set; refusing to store an unencrypted backup"
docker ps --format '{{.Names}}' | grep -qx "$DB_CONTAINER" \
  || fail "database container ${DB_CONTAINER} is not running"
[ -d /dev/shm ] || fail "/dev/shm is unavailable; refusing to stage plaintext dumps on disk"

STAGE="$(mktemp -d /dev/shm/perm-backup.XXXXXX)" || fail "cannot create tmpfs staging dir"
mkdir -p "$TARGET" || fail "cannot create $TARGET"

wal_lsn() {
  docker exec "$DB_CONTAINER" psql -U "$PG_USER" -d postgres -tAc \
    "select pg_current_wal_lsn();" 2>/dev/null | tr -d '[:space:]'
}

json_escape() {
  # Minimal JSON string escaping for values we generate (paths, digests,
  # versions).  Inputs are host-controlled, not user-controlled.
  printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

log "backing up databases from $DB_CONTAINER into $TARGET (age recipient ${RECIPIENT})"

# --- consistency window -------------------------------------------------
LSN_BEFORE="$(wal_lsn)"
for c in $WRITER_CONTAINERS; do
  if docker ps --format '{{.Names}}' | grep -qx "$c"; then
    paused="$(docker inspect -f '{{.State.Paused}}' "$c" 2>/dev/null || echo false)"
    if [ "$paused" != "true" ]; then
      docker pause "$c" >/dev/null 2>&1 && PAUSED="$PAUSED $c" \
        || log "WARN: could not pause $c; continuing without it"
    else
      log "writer $c already paused; leaving it paused"
    fi
  else
    log "writer $c not running; skipped"
  fi
done
[ -n "$PAUSED" ] && log "paused writers:${PAUSED}"

# --- dumps (staged on tmpfs) ---------------------------------------------
for db in $DBS; do
  plain="${STAGE}/${db}.dump"
  log "dump $db"
  docker exec "$DB_CONTAINER" pg_dump -U "$PG_USER" -d "$db" -Fc > "$plain" \
    || fail "pg_dump failed for $db"
  docker exec -i "$DB_CONTAINER" pg_restore --list < "$plain" >/dev/null 2>&1 \
    || fail "dump for $db failed the pg_restore --list integrity check"
  size="$(wc -c < "$plain" | tr -d ' ')"
  [ "$size" -gt 0 ] || fail "dump for $db is empty"
done

# Cluster globals (roles/tablespaces) so a fresh environment can recreate
# ownership and privileges.  Plain SQL; verified by content, encrypted like
# the dumps.
log "dump cluster globals (roles)"
docker exec "$DB_CONTAINER" pg_dumpall -U "$PG_USER" -g > "${STAGE}/globals.sql" \
  || fail "pg_dumpall --globals-only failed"
[ "$(wc -c < "${STAGE}/globals.sql" | tr -d ' ')" -gt 0 ] \
  || fail "globals dump is empty"
grep -q 'CREATE ROLE\|ALTER ROLE' "${STAGE}/globals.sql" \
  || fail "globals dump does not contain role definitions"

# --- row counts (inside the pause window, so they match the dumps) --------
for db in $DBS; do
  case "$db" in
    tastile)
      docker exec "$DB_CONTAINER" psql -U "$PG_USER" -d "$db" -tAc \
        "select 'owners='||count(*) from v1_owner union all select 'source_tiles='||count(*) from v1_source_tile union all select 'tiles='||count(*) from v1_tile union all select 'placements='||count(*) from v1_placement;" \
        > "${STAGE}/counts-${db}.txt" 2>/dev/null || fail "cannot read the ${db} row counts"
      ;;
    tastile_auth)
      docker exec "$DB_CONTAINER" psql -U "$PG_USER" -d "$db" -tAc \
        "select 'auth_users='||count(*) from \"user\";" \
        > "${STAGE}/counts-${db}.txt" 2>/dev/null || fail "cannot read the ${db} row counts"
      ;;
    *)
      docker exec "$DB_CONTAINER" psql -U "$PG_USER" -d "$db" -tAc \
        "select count(*) from pg_tables where schemaname='public';" \
        | sed 's/^/public_tables=/' > "${STAGE}/counts-${db}.txt" 2>/dev/null \
        || fail "cannot read the ${db} row counts"
      ;;
  esac
done

LSN_AFTER="$(wal_lsn)"
PAUSED_SNAPSHOT="$PAUSED"
unpause_writers
log "consistency window closed (wal ${LSN_BEFORE} -> ${LSN_AFTER})"

# --- encrypt into the backup volume --------------------------------------
FILES_JSON=""
first=1
for staged in "${STAGE}"/*.dump "${STAGE}"/globals.sql; do
  [ -e "$staged" ] || continue
  base="$(basename "$staged")"
  cipher="${TARGET}/${base}.age"
  age -r "$RECIPIENT" -o "$cipher" "$staged" || fail "age encryption failed for $base"
  sha="$(sha256sum "$cipher" | awk '{print $1}')"
  bytes="$(wc -c < "$cipher" | tr -d ' ')"
  dbname="${base%.dump}"; dbname="${dbname%.sql}"
  kind="dump"; [ "$base" = "globals.sql" ] && kind="globals"
  if [ $first -eq 1 ]; then first=0; else FILES_JSON="${FILES_JSON},"; fi
  FILES_JSON="${FILES_JSON}
    {\"name\": \"${base}.age\", \"sha256\": \"${sha}\", \"bytes\": ${bytes}, \"kind\": \"${kind}\", \"database\": \"${dbname}\"}"
  rm -f "$staged"
done

# counts artefacts (not secret; stored plaintext next to the ciphertext)
: > "${TARGET}/counts.txt"
for db in $DBS; do
  [ -f "${STAGE}/counts-${db}.txt" ] || continue
  cat "${STAGE}/counts-${db}.txt" >> "${TARGET}/counts.txt"
  cp "${STAGE}/counts-${db}.txt" "${TARGET}/counts-${db}.txt"
done
[ -s "${TARGET}/counts.txt" ] || fail "no row counts were recorded"

# --- manifest ------------------------------------------------------------
# Everything below is generated from host state; no secret values are read.
json_array_images() {
  local out="" first=1 c ref id
  for c in "${DB_CONTAINER}" "${PROJECT}-api" "${PROJECT}-worker" "${PROJECT}-web" "${PROJECT}-caddy"; do
    docker inspect "$c" >/dev/null 2>&1 || continue
    ref="$(docker inspect -f '{{.Config.Image}}' "$c" 2>/dev/null)"
    id="$(docker inspect -f '{{.Image}}' "$c" 2>/dev/null)"
    [ $first -eq 1 ] || out="${out},"
    first=0
    out="${out}
      {\"container\": \"${c}\", \"ref\": \"$(json_escape "$ref")\", \"image\": \"${id}\"}"
  done
  printf '%s' "$out"
}

json_object_counts() {
  # counts-<db>.txt lines are `key=<integer>`; emit per-db objects.
  local out="" first=1 db f line k v
  for db in $DBS; do
    f="${STAGE}/counts-${db}.txt"
    [ -f "$f" ] || continue
    [ $first -eq 1 ] || out="${out},"
    first=0
    out="${out}
    \"${db}\": {"
    local f2=1
    while IFS= read -r line; do
      k="${line%%=*}"; v="${line#*=}"
      case "$v" in ''|*[!0-9]*) continue ;; esac
      [ $f2 -eq 1 ] || out="${out},"
      f2=0
      out="${out}\"${k}\": ${v}"
    done < "$f"
    out="${out}}"
  done
  printf '%s' "$out"
}

json_object_migrations() {
  local out="" first=1 db ver has_table
  for db in $DBS; do
    has_table="$(docker exec "$DB_CONTAINER" psql -U "$PG_USER" -d "$db" -tAc \
      "select to_regclass('public.v1_migration') is not null;" 2>/dev/null | tr -d '[:space:]')"
    ver=""
    if [ "$has_table" = "t" ]; then
      ver="$(docker exec "$DB_CONTAINER" psql -U "$PG_USER" -d "$db" -tAc \
        "select max(version) from v1_migration;" 2>/dev/null | tr -d '[:space:]')"
    fi
    [ $first -eq 1 ] || out="${out},"
    first=0
    if [ -n "$ver" ]; then
      out="${out}\"${db}\": \"$(json_escape "$ver")\""
    else
      out="${out}\"${db}\": null"
    fi
  done
  printf '%s' "$out"
}

json_object_config() {
  local out="" first=1 f rel sha
  for rel in \
    "deploy/prod-stack/compose.yaml" \
    "deploy/prod-stack/compose.perm.yaml" \
    ".tmp/perm/perm.env" \
    ".tmp/perm/web.env"; do
    f="${REPO_DIR}/${rel}"
    if [ -f "$f" ]; then
      sha="$(sha256sum "$f" | awk '{print $1}')"
    else
      sha="absent"
    fi
    [ $first -eq 1 ] || out="${out},"
    first=0
    out="${out}\"${rel}\": \"${sha}\""
  done
  printf '%s' "$out"
}

MANIFEST_TMP="${TARGET}/manifest.json.tmp"
{
  echo '{'
  echo '  "manifest_version": 2,'
  echo "  \"created_at\": \"$(date -u +%Y-%m-%dT%H:%M:%SZ)\","
  echo "  \"label\": \"${LABEL}\","
  echo "  \"host\": \"$(hostname)\","
  echo "  \"compose_project\": \"${PROJECT}\","
  echo '  "consistency": {'
  echo "    \"method\": \"writer-pause\","
  echo "    \"paused_containers\": [$(for c in $PAUSED_SNAPSHOT; do printf '"%s",' "$c"; done | sed 's/,$//')] ,"
  echo "    \"wal_lsn_before\": \"${LSN_BEFORE}\","
  echo "    \"wal_lsn_after\": \"${LSN_AFTER}\""
  echo '  },'
  echo '  "images": ['
  json_array_images
  echo '  ],'
  echo '  "migrations": {'
  json_object_migrations
  echo '  },'
  echo '  "config_sha256": {'
  json_object_config
  echo '  },'
  echo "  \"recipient\": \"${RECIPIENT}\","
  echo '  "encrypted": true,'
  echo '  "files": ['
  printf '%s\n' "$FILES_JSON" | sed 's/^ *//'
  echo '  ],'
  echo '  "counts": {'
  json_object_counts
  echo '  }'
  echo '}'
} > "$MANIFEST_TMP" || fail "cannot write the manifest"
mv -f "$MANIFEST_TMP" "${TARGET}/manifest.json" || fail "cannot finalize the manifest"

( cd "$TARGET" && sha256sum ./*.age counts*.txt manifest.json > SHA256SUMS ) \
  || fail "cannot write SHA256SUMS"

log "backup complete (encrypted, consistent, verified, manifest written)"
du -sh "$TARGET" 2>/dev/null || true
cat "${TARGET}/counts.txt" 2>/dev/null || true
write_status success "" "$(basename "$TARGET")"
echo "$TARGET"
