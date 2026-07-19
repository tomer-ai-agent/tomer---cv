#!/usr/bin/env bash
# Diagnose container health and network attachment for any container in the
# ai_stack_git stack.
#
# Usage: diagnose.sh <container> [expected-network]
#
# The 2026-07-11 outage was caused by cv-app landing on the dead
# openclaw_default network instead of ai_stack_git_edge, so that check
# always runs. The expected-network check is opt-in per container since
# not every service belongs on the edge network (e.g. agent_memory/redis
# is intentionally internal-only).

set -uo pipefail

CONTAINER="${1:?usage: diagnose.sh <container> [expected-network]}"
EXPECTED_NETWORK="${2:-}"
EDGE_NETWORK="ai_stack_git_edge"
DEAD_NETWORKS=("openclaw_default")

fail=0
ok()   { echo "[OK]   $1"; }
warn() { echo "[WARN] $1"; fail=1; }
err()  { echo "[FAIL] $1"; fail=1; }
info() { echo "[INFO] $1"; }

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
  info "no HEALTHCHECK defined in image"
fi

# --- port reachability ---------------------------------------------------
# Connects from the host straight to the container's IP, so it works
# regardless of what tools (or lack thereof) exist inside the image.
ports=$(docker inspect --format '{{range $p,$_ := .Config.ExposedPorts}}{{$p}} {{end}}' "$CONTAINER")
ips=$(docker inspect --format '{{json .NetworkSettings.Networks}}' "$CONTAINER" | jq -r '[.[].IPAddress] | unique | .[]')

if [ -z "$ports" ]; then
  info "no exposed ports declared, skipping port check"
elif [ "$running" != "true" ]; then
  info "skipping port check, container not running"
else
  for p in $ports; do
    proto="${p##*/}"
    portnum="${p%%/*}"
    if [ "$proto" != "tcp" ]; then
      info "skipping non-tcp port $p"
      continue
    fi
    reachable=0
    for ip in $ips; do
      if timeout 2 bash -c "cat < /dev/null > /dev/tcp/$ip/$portnum" 2>/dev/null; then
        reachable=1
        break
      fi
    done
    if [ "$reachable" -eq 1 ]; then
      ok "port $portnum/tcp is accepting connections"
    else
      err "port $portnum/tcp is not accepting connections"
    fi
  done
fi

# --- network attachment -------------------------------------------------
networks=$(docker inspect --format '{{json .NetworkSettings.Networks}}' "$CONTAINER" | jq -r 'keys[]')

if [ -z "$networks" ]; then
  err "container is not attached to any network"
else
  info "attached networks: $(echo "$networks" | tr '\n' ' ')"
fi

for dead in "${DEAD_NETWORKS[@]}"; do
  if echo "$networks" | grep -qx "$dead"; then
    err "attached to known-dead network '$dead'"
  fi
done

if [ -n "$EXPECTED_NETWORK" ]; then
  if echo "$networks" | grep -qx "$EXPECTED_NETWORK"; then
    ok "attached to expected network '$EXPECTED_NETWORK'"
  else
    err "NOT attached to expected network '$EXPECTED_NETWORK'"
  fi
fi

# if this container is on the edge network, cloudflared must be too
if echo "$networks" | grep -qx "$EDGE_NETWORK"; then
  if docker ps --format '{{.Names}}' | grep -qx "cloudflare"; then
    cf_networks=$(docker inspect --format '{{json .NetworkSettings.Networks}}' cloudflare | jq -r 'keys[]')
    if echo "$cf_networks" | grep -qx "$EDGE_NETWORK"; then
      ok "cloudflared tunnel shares '$EDGE_NETWORK' with $CONTAINER"
    else
      warn "cloudflared tunnel is not on '$EDGE_NETWORK' -- edge routing may be broken"
    fi
  else
    warn "container is on the edge network but no 'cloudflare' container is running"
  fi
fi

echo "== done =="
if [ "$fail" -eq 0 ]; then
  echo "RESULT: healthy"
else
  echo "RESULT: issues found"
fi
exit $fail
