#!/usr/bin/env bash
# Run diagnose.sh against every known container in the ai_stack_git stack.
# Intended for a daily cron run; exits non-zero if any container has issues.
# openclaw_gateway is deliberately excluded: it's intentionally stopped
# (superseded by jarvis_bridge for Telegram), so it would always report FAIL.

set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DIAGNOSE="$DIR/diagnose.sh"

CONTAINERS=(
  "cv-app:ai_stack_git_edge"
  "jarvis_dispatcher:ai_stack_git_edge"
  "jarvis_bridge:ai_stack_git_edge"
  "langgraph_runtime:ai_stack_git_edge"
  "jarvis_qdrant:ai_stack_git_edge"
  "ollama:ai_stack_git_edge"
  "agent_memory:ai_stack_git_internal"
  "portainer:ai_stack_git_edge"
  "cloudflare:ai_stack_git_edge"
)

echo "===== diagnose-all.sh run: $(date -u +%FT%TZ) ====="

overall=0
for entry in "${CONTAINERS[@]}"; do
  name="${entry%%:*}"
  net="${entry#*:}"
  "$DIAGNOSE" "$name" "$net"
  if [ $? -ne 0 ]; then
    overall=1
  fi
  echo
done

exit $overall
