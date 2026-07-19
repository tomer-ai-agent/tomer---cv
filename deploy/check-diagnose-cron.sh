#!/usr/bin/env bash
# One-shot durable check: verifies the daily diagnose-stack cron job ran
# overnight, via a headless claude invocation. Runs from root's system
# crontab (not tied to any interactive Claude Code session), then removes
# its own crontab line so it fires exactly once.
#
# Installed by: crontab entry pinned to a specific date/month, e.g.
#   13 8 20 7 * /root/tomer---cv/deploy/check-diagnose-cron.sh

set -uo pipefail

SELF="/root/tomer---cv/deploy/check-diagnose-cron.sh"
LOG="/var/log/diagnose-stack-check.log"

PROMPT='Check whether the daily diagnose-stack cron job ran successfully overnight.
Steps:
1) Read /var/log/diagnose-stack.log and find the most recent "===== diagnose-all.sh run: ..." header. Confirm it is from the expected morning run (around 07:00 CEST / 05:00 UTC), not stale.
2) For each container (cv-app, jarvis_dispatcher, jarvis_bridge, langgraph_runtime, jarvis_qdrant, ollama, agent_memory, portainer, cloudflare), report whether its block ended with "RESULT: healthy" or "RESULT: issues found". Quote any [FAIL]/[WARN] lines for containers with issues.
3) Cross-check system cron logs (journalctl -u cron --since "06:55" --until "07:10", or grep /var/log/syslog for CRON and diagnose-all.sh) to confirm cron actually invoked /root/tomer---cv/deploy/diagnose-all.sh around 07:00.
4) Print a concise plain-text summary: did cron fire, did the script run, and overall stack health (list any containers with issues, or say all healthy).'

echo "===== check-diagnose-cron.sh run: $(date -u +%FT%TZ) ====="
claude -p "$PROMPT" --allowedTools "Bash Read"
echo

# self-clean: remove this job's own crontab line so it only fires once
crontab -l 2>/dev/null | grep -vF "$SELF" | crontab -
