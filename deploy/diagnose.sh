#!/usr/bin/env bash
# Diagnose cv-app container health and network attachment.
# The 2026-07-11 outage was caused by the container landing on the dead
# openclaw_default network instead of ai_stack_git_edge, so that check
# is the main thing this script exists to catch.

set -uo pipefail

CONTAINER="${1:-cv-app}"
REQUIRED_NETWORK="ai_stack_git_edge"
BAD_NETWORK="openclaw_default"

fail=0
ok()   { echo "[OK]   $1"; }
warn() { echo "[WARN] $1"; fail=1; }
err()  { echo "[FAIL] $1"; fail=1; }

echo "== diagnose.sh: $CONTAINER =="

if ! docker inspect "$CONTAINER" >/dev/null 2>&1; then
  err "container '$CONTAINER' does not exist"
  exit 1
fi

# --- container health -------------------------------------------------
status=$(docker inspect --format '{{.State.Status}}' "$CONTAINER")
running=$(docker inspect --format '{{.State.Running}}' "$CONTAINER")
restarts=$(docker inspect --format '{{.RestartCount}}' "$CONTAINER")
started=$(docker inspect --format '{{.State.StartedAt}}' "$CONTAINER")
healthstatus=$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$CONTAINER")

if [ "$running" = "true" ]; then
  ok "container is running (status=$status, started=$started)"
else
  err "container is not running (status=$status)"
fi

if [ "$restarts" -gt 0 ] 2>/dev/null; then
  warn "container has restarted $restarts time(s)"
else
  ok "no restarts"
fi

if [ "$healthstatus" != "none" ]; then
  if [ "$healthstatus" = "healthy" ]; then
    ok "healthcheck: $healthstatus"
  else
    err "healthcheck: $healthstatus"
  fi
else
  echo "[INFO] no HEALTHCHECK defined in image, checking HTTP directly"
  if docker exec "$CONTAINER" wget -q -O /dev/null http://localhost:80 2>/dev/null; then
    ok "HTTP check on localhost:80 succeeded"
  else
    err "HTTP check on localhost:80 failed"
  fi
fi

# --- network attachment -------------------------------------------------
networks=$(docker inspect --format '{{json .NetworkSettings.Networks}}' "$CONTAINER" | jq -r 'keys[]')

if [ -z "$networks" ]; then
  err "container is not attached to any network"
else
  echo "[INFO] attached networks: $(echo "$networks" | tr '\n' ' ')"
fi

if echo "$networks" | grep -qx "$REQUIRED_NETWORK"; then
  ok "attached to required network '$REQUIRED_NETWORK'"
else
  err "NOT attached to required network '$REQUIRED_NETWORK'"
fi

if echo "$networks" | grep -qx "$BAD_NETWORK"; then
  err "attached to dead network '$BAD_NETWORK' (this caused the 2026-07-11 502)"
fi

# is a cloudflared tunnel container reachable on the same network?
if docker ps --format '{{.Names}}' | grep -q '^cloudflare$'; then
  cf_networks=$(docker inspect --format '{{json .NetworkSettings.Networks}}' cloudflare | jq -r 'keys[]')
  if echo "$cf_networks" | grep -qx "$REQUIRED_NETWORK"; then
    ok "cloudflared tunnel shares '$REQUIRED_NETWORK' with $CONTAINER"
  else
    warn "cloudflared tunnel is not on '$REQUIRED_NETWORK' -- edge routing may be broken"
  fi
else
  warn "no 'cloudflare' container found running"
fi

echo "== done =="
if [ "$fail" -eq 0 ]; then
  echo "RESULT: healthy"
else
  echo "RESULT: issues found"
fi
exit $fail
