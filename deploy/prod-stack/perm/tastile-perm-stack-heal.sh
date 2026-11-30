#!/usr/bin/env bash
# tastile-perm-stack-heal.sh — recover the permanent backend after a host or
# WSL restart (root#155 B1).
#
# Symptom this fixes: after `wsl --shutdown` / a host reboot, docker starts
# the compose stack again, but the api container can come up before Docker's
# embedded DNS resolves the `db` service name. The api then keeps a pool of
# connections that never resolve, and every request fails with
# HTTP 500 {"kind":7,"message":"pool timed out while waiting for an open
# connection"} until the api container is restarted. Health also reports
# "database":"unreachable" during that window.
#
# The heal waits for the database to report healthy, then verifies that the
# api answers with database=reachable. If it does not, api and worker are
# restarted once. It is idempotent and safe to run at boot.
set -uo pipefail

API_URL="${TASTILE_PERM_API_URL:-http://127.0.0.1:31470}"
DB_CONTAINER="${TASTILE_PERM_DB_CONTAINER:-tastile-perm-db}"
API_CONTAINER="${TASTILE_PERM_API_CONTAINER:-tastile-perm-api}"
WORKER_CONTAINER="${TASTILE_PERM_WORKER_CONTAINER:-tastile-perm-worker}"

log() { echo "[stack-heal] $(date -Is) $*"; }

for attempt in $(seq 1 60); do
  db_state="$(docker inspect --format '{{.State.Health.Status}}' "$DB_CONTAINER" 2>/dev/null || echo none)"
  if [ "$db_state" = "healthy" ]; then
    break
  fi
  log "waiting for $DB_CONTAINER (state=$db_state, attempt=$attempt)"
  sleep 5
done

db_state="$(docker inspect --format '{{.State.Health.Status}}' "$DB_CONTAINER" 2>/dev/null || echo none)"
if [ "$db_state" != "healthy" ]; then
  log "database never became healthy (state=$db_state); leaving the stack untouched"
  exit 1
fi

health="$(curl -s --max-time 10 "$API_URL/v1/health" 2>/dev/null || true)"
case "$health" in
  *'"database":"reachable"'*)
    log "api reports database=reachable; no restart needed"
    exit 0
    ;;
esac

log "api does not report database=reachable yet; restarting api and worker"
log "health payload: ${health:-<empty>}"
docker restart "$API_CONTAINER" "$WORKER_CONTAINER" >/dev/null 2>&1 || true

api_reachable() {
  local h
  h="$(curl -s --max-time 10 "$API_URL/v1/health" 2>/dev/null || true)"
  case "$h" in
    *'"database":"reachable"'*) return 0 ;;
  esac
  return 1
}

for attempt in $(seq 1 30); do
  sleep 5
  if api_reachable; then
    log "api recovered after restart (attempt=$attempt)"
    exit 0
  fi
done

# Escalation: container-to-container forwarding on the compose bridge can be
# dead after a WSL restart while host-published ports (docker-proxy) still
# answer. Symptom: api reports PoolTimedOut to db and caddy->upstream dials
# time out. Restarting api/worker cannot fix that; only a docker daemon
# restart rebuilds the bridge state (observed 2026-11-29, root#155).
CADDY_CONTAINER="${TASTILE_PERM_CADDY_CONTAINER:-tastile-perm-caddy}"
if docker exec "$CADDY_CONTAINER" sh -c \
    'wget -q -T 5 -O /dev/null http://api:31400/v1/health' 2>/dev/null; then
  log "container-to-container path is alive; failure is elsewhere"
else
  log "container-to-container path is dead; restarting docker daemon"
  systemctl restart docker >/dev/null 2>&1 || service docker restart >/dev/null 2>&1 || true
  for attempt in $(seq 1 60); do
    sleep 5
    if api_reachable; then
      log "api recovered after docker restart (attempt=$attempt)"
      exit 0
    fi
  done
fi

log "api still not healthy after restart; see docker logs $API_CONTAINER"
exit 1
