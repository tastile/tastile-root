#!/usr/bin/env bash
# perm-drill.sh — isolated restore + service-recovery drill for root#146.
# Runs INSIDE the tastile-perm distro.  Restores the newest backup generation
# into a throwaway postgres container on a dedicated docker network, then
# boots api + worker against it and performs an authenticated readback.
# Everything is removed on exit.
#
# Usage: perm-drill.sh [backup-dir] [age-identity-file]
#   Defaults: newest generation under /mnt/c/WSL/perm-backup, identity at
#   /root/perm-backup.agekey.  Env overrides: PERM_DRILL_SUB (bridge user
#   subject for the readback), PERM_DRILL_API_PORT.
#
# The age identity is used ONLY inside this run and must be removed from
# the host afterwards; it is never written to the backup volume.
set -uo pipefail

BACKUP_ROOT="${PERM_BACKUP_ROOT:-/mnt/c/WSL/perm-backup}"
if [ -z "${1:-}" ]; then
  GEN="$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d \
    -exec test -f '{}/manifest.json' ';' -printf '%T@ %p\n' 2>/dev/null \
    | sort -n | tail -1 | cut -d' ' -f2-)"
else
  GEN="$1"
fi
IDENTITY="${2:-/root/perm-backup.agekey}"
DRILL_SUB="${PERM_DRILL_SUB:-6k9TpJyoi2S81dauD0D9vh1ZzrG3Pjwv}"
DRILL_DB=tastile-perm-drill-db
DRILL_API=tastile-perm-drill-api
DRILL_WORKER=tastile-perm-drill-worker
NET=perm-drill
API_PORT="${PERM_DRILL_API_PORT:-127.0.0.1:31987}"
T0=$(date +%s)

log() { echo "[drill $(date -u +%H:%M:%SZ)] $*"; }
mark() { echo "MARK $1 $(date +%s)"; }

cleanup() {
  docker rm -f "$DRILL_API" "$DRILL_WORKER" "$DRILL_DB" >/dev/null 2>&1
  docker network rm "$NET" >/dev/null 2>&1
  rm -f /root/drill-api.env /root/drill-worker.env
}
trap cleanup EXIT

log "generation: $GEN"
[ -n "$GEN" ] && [ -f "$GEN/manifest.json" ] || { log "FAIL: no manifest in ${GEN:-<none>}"; exit 1; }

# --- isolated postgres -----------------------------------------------------
docker network create "$NET" >/dev/null
docker run -d --name "$DRILL_DB" --network "$NET" \
  --network-alias db --network-alias tastile-perm-db \
  -e POSTGRES_USER=tastile_admin -e POSTGRES_PASSWORD=drill-local-only \
  postgres:16-alpine >/dev/null
for _ in $(seq 1 60); do
  docker exec "$DRILL_DB" pg_isready -U tastile_admin >/dev/null 2>&1 && break
  sleep 1
done
docker exec "$DRILL_DB" pg_isready -U tastile_admin >/dev/null 2>&1 \
  || { log "FAIL: drill db never became ready"; exit 1; }
log "drill db ready"

# --- restore -----------------------------------------------------------------
export PERM_DB_CONTAINER="$DRILL_DB" PERM_PG_USER=tastile_admin
/usr/local/bin/perm-restore.sh --from "$GEN" \
  --map tastile=tastile --map tastile_auth=tastile_auth \
  --with-globals --preserve-ownership --identity "$IDENTITY" \
  || { log "FAIL: restore"; exit 1; }
mark restore_done

# --- api ---------------------------------------------------------------------
docker inspect tastile-perm-api --format '{{range .Config.Env}}{{println .}}{{end}}' \
  | grep -v '^PATH=' > /root/drill-api.env
API_IMAGE=$(docker inspect tastile-perm-api --format '{{.Config.Image}}')
docker run -d --name "$DRILL_API" --network "$NET" \
  --network-alias api.localhost \
  --env-file /root/drill-api.env \
  -v tastile-perm-pgdata:/guard/pgdata:ro \
  -p "$API_PORT:31400" \
  "$API_IMAGE" >/dev/null
log "drill api started ($API_IMAGE)"

healthy=0
for _ in $(seq 1 90); do
  code=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:${API_PORT##*:}/v1/health" 2>/dev/null || true)
  [ "$code" = "200" ] && { healthy=1; break; }
  sleep 1
done
if [ "$healthy" != "1" ]; then
  log "FAIL: drill api /v1/health never returned 200 (last=$code)"
  docker logs "$DRILL_API" --tail 30
  exit 1
fi
mark api_healthy
log "drill api healthy"

# --- authenticated readback (bridge path = the web->core auth contract) -------
SECRET=$(grep '^TASTILE_WEB_BRIDGE_SECRET=' /root/drill-api.env | cut -d= -f2-)
SUB="$DRILL_SUB"
PORT="${API_PORT##*:}"
code=$(curl -s -o /tmp/drill-source-tiles.json -w '%{http_code}' \
  -H "x-tastile-web-bridge-secret: $SECRET" \
  -H "x-tastile-web-session-user: $SUB" \
  "http://127.0.0.1:${PORT}/v1/source-tiles")
log "GET /v1/source-tiles -> HTTP $code"
[ "$code" = "200" ] || { head -c 500 /tmp/drill-source-tiles.json; exit 1; }
python3 - <<'PY'
import json
d = json.load(open('/tmp/drill-source-tiles.json'))
items = d if isinstance(d, list) else d.get('items') or d.get('source_tiles') or d.get('data') or []
print(f"source_tiles_returned={len(items)}")
if items:
    first = items[0]
    sid = first.get('source_tile_id') or first.get('id')
    print(f"first_source_tile_id={sid}")
    open('/tmp/drill-sid.txt','w').write(str(sid))
PY
mark readback_done

SID=$(cat /tmp/drill-sid.txt 2>/dev/null || true)
if [ -n "$SID" ]; then
  code=$(curl -s -o /tmp/drill-one.json -w '%{http_code}' \
    -H "x-tastile-web-bridge-secret: $SECRET" \
    -H "x-tastile-web-session-user: $SUB" \
    "http://127.0.0.1:${PORT}/v1/source-tiles/${SID}")
  log "GET /v1/source-tiles/${SID} -> HTTP $code"
fi

# --- worker -------------------------------------------------------------------
docker inspect tastile-perm-worker --format '{{range .Config.Env}}{{println .}}{{end}}' \
  | grep -v '^PATH=' > /root/drill-worker.env
sed -i 's|^TASTILE_DELIVERY_BASE_URL=.*|TASTILE_DELIVERY_BASE_URL=http://api.localhost:31400|' /root/drill-worker.env
WORKER_IMAGE=$(docker inspect tastile-perm-worker --format '{{.Config.Image}}')
docker run -d --name "$DRILL_WORKER" --network "$NET" \
  --env-file /root/drill-worker.env \
  -v tastile-perm-pgdata:/guard/pgdata:ro \
  "$WORKER_IMAGE" /app/worker >/dev/null
sleep 20
log "worker logs (tail):"
docker logs "$DRILL_WORKER" --tail 15 2>&1 | sed 's/^/  /'

T1=$(date +%s)
echo "DRILL-RTO-seconds=$((T1-T0))"
log "drill complete"
