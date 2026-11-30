#!/usr/bin/env bash
# perm-restore.sh — restore a permanent-backend backup into a SEPARATE
# database set, fail closed (root#146 / root#155 B4).
#
# The restore path is deliberately strict:
#   - a generation without `manifest.json` is refused (an incomplete backup)
#   - `SHA256SUMS` must verify for every stored artefact, including the
#     manifest itself
#   - every artefact listed in the manifest must be present, and every
#     `*.age` file in the directory must be listed (no smuggled files)
#   - an encrypted backup needs the age identity; without it the script
#     stops instead of restoring something it cannot authenticate
#   - decrypted dumps must pass `pg_restore --list` again before they are
#     applied
#   - restored row counts are compared against the manifest and a mismatch
#     fails the run — counts are never advisory (`|| true` is gone)
#
# Databases are NEVER restored onto their live names by default.  Each dump
# is mapped explicitly with `--map <source-db>=<target-db>`; `--target-db`
# is a legacy shorthand that applies one name to every dump and exists for
# the single-database drill only.
#
# Usage:
#   perm-restore.sh --from <backup-dir> \
#                   (--map <src>=<dst> [--map <src>=<dst> ...] | --target-db <name>) \
#                   [--with-globals] [--preserve-ownership] \
#                   [--identity <age-identity-file>] [--verify-only]
#
#   --with-globals         apply globals.sql (roles/tablespaces) to the
#                          target cluster first.  Only valid on a FRESH
#                          cluster — it contains CREATE ROLE for every role.
#   --preserve-ownership   keep dump ownership/privileges (requires the
#                          roles to exist, e.g. via --with-globals).  Without
#                          it, pg_restore runs --no-owner --no-privileges.
#   --verify-only          checksums + manifest cross-check only.
#
# Plaintext is staged on tmpfs (`/dev/shm`) and removed on exit; it never
# touches a disk.

set -uo pipefail

SOURCE=""
VERIFY_ONLY=0
WITH_GLOBALS=0
PRESERVE_OWNERSHIP=0
IDENTITY="${AGE_IDENTITY_FILE:-}"
TARGET_DB=""
DB_CONTAINER="${PERM_DB_CONTAINER:-tastile-perm-db}"
PG_USER="${PERM_PG_USER:-tastile_admin}"

declare -a MAPS=()
SINGLE_TARGET=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --from) SOURCE="$2"; shift 2 ;;
    --target-db) TARGET_DB="$2"; shift 2 ;;
    --map) MAPS+=("$2"); shift 2 ;;
    --identity) IDENTITY="$2"; shift 2 ;;
    --with-globals) WITH_GLOBALS=1; shift ;;
    --preserve-ownership) PRESERVE_OWNERSHIP=1; shift ;;
    --verify-only) VERIFY_ONLY=1; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

if [ -n "$TARGET_DB" ] && [ "${#MAPS[@]}" -gt 0 ]; then
  echo "use either --target-db or --map, not both" >&2
  exit 2
fi
[ -n "$TARGET_DB" ] && SINGLE_TARGET=1

WORKDIR=""
log() { echo "[perm-restore] $(date -u +%Y-%m-%dT%H:%M:%SZ) $*"; }
fail() { log "FAILED: $*"; exit 1; }

cleanup() {
  [ -n "$WORKDIR" ] && rm -rf "$WORKDIR"
}
trap cleanup EXIT

# --- pre-flight -----------------------------------------------------------
[ -n "$SOURCE" ] || fail "--from is required"
[ -d "$SOURCE" ] || fail "backup directory ${SOURCE} does not exist"
[ -f "${SOURCE}/manifest.json" ] || fail "no manifest.json in ${SOURCE} (incomplete or foreign backup)"
[ -f "${SOURCE}/INCOMPLETE" ] && fail "generation ${SOURCE} is marked INCOMPLETE"
[ -d /dev/shm ] || fail "/dev/shm is unavailable; refusing to stage plaintext on disk"

command -v age >/dev/null 2>&1 || fail "age is not installed; cannot decrypt the backup"
command -v python3 >/dev/null 2>&1 || fail "python3 is required to parse the manifest"

log "verifying checksums (including the manifest)"
( cd "$SOURCE" && sha256sum --check --status SHA256SUMS ) \
  || fail "checksum verification failed for ${SOURCE}"

# --- manifest cross-check --------------------------------------------------
# python3 is used only to parse the machine-generated manifest; it is not a
# project script.
MANIFEST_CHECK="$(python3 - "$SOURCE" <<'PYEOF'
import json, os, sys, hashlib

src = sys.argv[1]
with open(os.path.join(src, "manifest.json")) as fh:
    manifest = json.load(fh)

files = manifest.get("files") or []
listed = {}
for entry in files:
    name = entry.get("name", "")
    listed[name] = entry.get("sha256", "")

on_disk = sorted(f for f in os.listdir(src) if f.endswith(".age"))
problems = []

for name in on_disk:
    if name not in listed:
        problems.append(f"unlisted artefact: {name}")
        continue
    digest = hashlib.sha256(open(os.path.join(src, name), "rb").read()).hexdigest()
    if digest != listed[name]:
        problems.append(f"manifest sha256 mismatch: {name}")

for name in listed:
    if name not in on_disk:
        problems.append(f"manifest artefact missing: {name}")

# Expose the artefact -> database mapping for the restore loop.
for entry in files:
    print(f"MAP\t{entry.get('database', '')}\t{entry.get('kind', '')}\t{entry.get('name', '')}")

for problem in problems:
    print(f"ERR\t{problem}")
PYEOF
)" || fail "cannot parse the manifest"

printf '%s\n' "$MANIFEST_CHECK" | grep '^ERR' && fail "manifest cross-check failed"

# artefact lines: MAP <database> <kind> <name>
declare -a ARTIFACTS=()
while IFS=$'\t' read -r tag db kind name; do
  [ "$tag" = "MAP" ] && ARTIFACTS+=("${db}|${kind}|${name}")
done <<< "$MANIFEST_CHECK"
[ "${#ARTIFACTS[@]}" -gt 0 ] || fail "manifest lists no artefacts"

# Expected counts per source database, parsed from the manifest's counts
# object (machine-generated; flat key=value per database).
EXPECTED_COUNTS="$(python3 - "$SOURCE" <<'PYEOF'
import json, os, sys
with open(os.path.join(sys.argv[1], "manifest.json")) as fh:
    manifest = json.load(fh)
counts = manifest.get("counts") or {}
emitted = False
for db, values in counts.items():
    if isinstance(values, dict):
        for key, value in values.items():
            print(f"{db}\t{key}\t{value}")
            emitted = True
if not emitted:
    # Legacy (manifest_version 1) generations keep counts only in
    # counts*.txt as flat key=value lines.  They are only meaningful in
    # the merged --target-db restore, so mark them wildcard.
    for name in sorted(os.listdir(sys.argv[1])):
        if not (name == "counts.txt" or name.startswith("counts-") and name.endswith(".txt")):
            continue
        if name == "counts.txt" or name.startswith("counts-"):
            with open(os.path.join(sys.argv[1], name)) as fh:
                for line in fh:
                    line = line.strip()
                    if "=" not in line:
                        continue
                    key, value = line.split("=", 1)
                    if value.isdigit():
                        print(f"*\t{key}\t{value}")
PYEOF
)"

if [ "$VERIFY_ONLY" = "1" ]; then
  log "verify-only: checksums and manifest cross-check are valid"
  exit 0
fi

# --- resolve database mapping ----------------------------------------------
resolve_target() {
  local src_db="$1"
  if [ -n "$TARGET_DB" ] && [ "${#MAPS[@]}" -eq 0 ]; then
    printf '%s' "$TARGET_DB"
    return 0
  fi
  local m
  for m in "${MAPS[@]}"; do
    if [ "${m%%=*}" = "$src_db" ]; then
      printf '%s' "${m#*=}"
      return 0
    fi
  done
  return 1
}

WORKDIR="$(mktemp -d /dev/shm/perm-restore.XXXXXX)" || fail "cannot create tmpfs staging dir"

# --- decrypt / verify artefacts --------------------------------------------
for entry in "${ARTIFACTS[@]}"; do
  IFS='|' read -r src_db kind name <<< "$entry"
  cipher="${SOURCE}/${name}"
  case "$name" in
    *.dump.age)
      plain="${WORKDIR}/${name%.age}"
      if [ -n "$IDENTITY" ]; then
        age -d -i "$IDENTITY" -o "$plain" "$cipher" || fail "cannot decrypt ${name}"
      elif [ -n "${AGE-SECRET-KEY:-}" ]; then
        age -d -o "$plain" "$cipher" || fail "cannot decrypt ${name}"
      else
        fail "no age identity available (use --identity or AGE-SECRET-KEY); refusing to restore"
      fi
      docker exec -i "$DB_CONTAINER" pg_restore --list < "$plain" >/dev/null 2>&1 \
        || fail "${name} failed the pg_restore --list check after decryption"
      ;;
    *.sql.age)
      plain="${WORKDIR}/${name%.age}"
      if [ -n "$IDENTITY" ]; then
        age -d -i "$IDENTITY" -o "$plain" "$cipher" || fail "cannot decrypt ${name}"
      elif [ -n "${AGE-SECRET-KEY:-}" ]; then
        age -d -o "$plain" "$cipher" || fail "cannot decrypt ${name}"
      else
        fail "no age identity available (use --identity or AGE-SECRET-KEY); refusing to restore"
      fi
      [ -s "$plain" ] || fail "${name} decrypted to an empty file"
      ;;
    *)
      fail "unexpected artefact ${name}"
      ;;
  esac
done

# --- globals (roles) --------------------------------------------------------
if [ "$WITH_GLOBALS" = "1" ]; then
  globals_plain=""
  for f in "${WORKDIR}"/*.sql; do
    [ -e "$f" ] || continue
    globals_plain="$f"
  done
  [ -n "$globals_plain" ] || fail "--with-globals requested but the backup has no globals artefact"
  log "applying cluster globals (roles) — fresh clusters only"
  # pg_dumpall -g re-creates EVERY role, including ones that already exist
  # on the target (postgres, the bootstrap superuser).  Statement-level
  # errors for pre-existing objects are expected; the outcome check below
  # is what makes this fail closed.
  docker exec -i "$DB_CONTAINER" psql -U "$PG_USER" -d postgres \
    < "$globals_plain" > /dev/null 2>"${WORKDIR}/globals-errors.log" \
    || log "globals apply reported errors (see below); verifying role outcome"
  grep -c . "${WORKDIR}/globals-errors.log" 2>/dev/null | sed 's/^/globals psql diagnostics: /' || true
  # Every role the dump tried to create must exist afterwards.
  missing=0
  while IFS= read -r role; do
    [ -n "$role" ] || continue
    exists="$(docker exec "$DB_CONTAINER" psql -U "$PG_USER" -d postgres -tAc \
      "select 1 from pg_roles where rolname='${role}';" 2>/dev/null | tr -d '[:space:]')"
    if [ "$exists" != "1" ]; then
      log "globals restore missing role: ${role}"
      missing=1
    fi
  done < <(sed -n 's/^CREATE ROLE \([A-Za-z0-9_]*\);/\1/p' "$globals_plain")
  [ "$missing" = "0" ] || fail "globals restore did not produce all dumped roles"
fi

# --- per-database restore ----------------------------------------------------
RESTORE_FLAGS="--no-owner --no-privileges"
[ "$PRESERVE_OWNERSHIP" = "1" ] && RESTORE_FLAGS=""

declare -a RESTORED=()
for entry in "${ARTIFACTS[@]}"; do
  IFS='|' read -r src_db kind name <<< "$entry"
  [ "$kind" = "globals" ] && continue
  plain="${WORKDIR}/${name%.age}"
  [ -f "$plain" ] || fail "decrypted artefact missing for ${name}"
  target_db="$(resolve_target "$src_db")" \
    || fail "no target database mapped for source ${src_db} (use --map ${src_db}=<target>)"
  case "$target_db" in
    ""|*[!A-Za-z0-9_]*)
      fail "invalid target database name '${target_db}'" ;;
  esac
  exists="$(docker exec "$DB_CONTAINER" psql -U "$PG_USER" -d postgres -tAc \
    "select 1 from pg_database where datname='${target_db}';" 2>/dev/null | tr -d '[:space:]')"
  if [ "$exists" != "1" ]; then
    log "creating target database ${target_db}"
    docker exec "$DB_CONTAINER" psql -U "$PG_USER" -d postgres \
      -c "create database ${target_db};" || fail "cannot create ${target_db}"
  else
    log "target database ${target_db} already exists; restoring into it"
  fi
  log "restoring ${name} into ${target_db}"
  # shellcheck disable=SC2086
  docker exec -i "$DB_CONTAINER" pg_restore -U "$PG_USER" -d "$target_db" \
    $RESTORE_FLAGS < "$plain" || fail "pg_restore failed for ${name} -> ${target_db}"
  RESTORED+=("${src_db}|${target_db}")
done

# --- count verification (fail closed) ----------------------------------------
verify_counts() {
  local src_db="$1" target_db="$2" sdb key expected actual table
  local queries_ok=1
  while IFS=$'\t' read -r sdb key expected; do
    if [ "$sdb" != "$src_db" ] && ! { [ "$sdb" = "*" ] && [ "$SINGLE_TARGET" = "1" ]; }; then
      continue
    fi
    case "$key" in
      owners) table="v1_owner" ;;
      source_tiles) table="v1_source_tile" ;;
      tiles) table="v1_tile" ;;
      placements) table="v1_placement" ;;
      auth_users) table='"user"' ;;
      *)
        continue ;;
    esac
    actual="$(docker exec "$DB_CONTAINER" psql -U "$PG_USER" -d "$target_db" -tAc \
      "select count(*) from ${table};" 2>/dev/null | tr -d '[:space:]')"
    if [ "$actual" != "$expected" ]; then
      log "COUNT MISMATCH ${target_db}.${key}: expected ${expected}, got ${actual:-<error>}"
      queries_ok=0
    else
      log "count ok ${target_db}.${key}=${actual}"
    fi
  done <<< "$EXPECTED_COUNTS"
  [ "$queries_ok" = "1" ]
}

FAILED_VERIFY=0
for pair in "${RESTORED[@]}"; do
  IFS='|' read -r src_db target_db <<< "$pair"
  verify_counts "$src_db" "$target_db" || FAILED_VERIFY=1
done

log "restored databases:"
for pair in "${RESTORED[@]}"; do
  IFS='|' read -r src_db target_db <<< "$pair"
  log "  ${src_db} -> ${target_db}"
done

if [ "$FAILED_VERIFY" = "1" ]; then
  fail "restored row counts do not match the manifest"
fi

log "restore complete and verified"
