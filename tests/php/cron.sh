#!/usr/bin/env bash
# Checks what scheduled jobs' output looks like to the cluster's log collector,
# against a running tests/php/compose.cron.yml stack (supercronic running
# tests/app/cron-log.php every 2 seconds).
#
#   COMPOSE="docker compose -f tests/php/compose.cron.yml" ./tests/php/cron.sh
#
# supercronic must:
#   - pass job output through as-is (-passthrough-logs), so a JSON log line
#     from a scheduled command stays a JSON log line
#   - not log its own "starting" / "job succeeded" lines on every run (-quiet)
set -uo pipefail

COMPOSE=${COMPOSE:?set COMPOSE to the compose command for the running stack}
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [[ -n ${2:-} ]] && head -c 600 "$2" | sed 's/^/     /' && echo; }

# Wait for the job to have run a few times.
for i in $(seq 60); do
  $COMPOSE logs --no-color --no-log-prefix cron > "$TMP/log" 2>&1
  [[ $(grep -c 'crontest-stdout' "$TMP/log") -ge 3 ]] && break
  sleep 1
done

# Plain stdout from the job, unwrapped
if ! grep -q 'crontest-stdout' "$TMP/log"; then
  bad "the cron job's output never appeared (did supercronic start?)" "$TMP/log"
elif grep -qx 'crontest-stdout' "$TMP/log"; then
  ok "job stdout reaches the container log as-is"
else
  bad "job stdout is wrapped by supercronic" "$TMP/log"
fi

# The JSON line on stderr: whole, unwrapped, valid JSON
grep -F 'crontest-json' "$TMP/log" | head -1 > "$TMP/json"
if [[ ! -s $TMP/json ]]; then
  bad "the cron job's JSON line never appeared" "$TMP/log"
elif python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); assert d["message"]=="crontest-json" and len(d["padding"])==3000' < "$TMP/json" 2>/dev/null; then
  ok "a 3000+ character JSON line from a cron job reaches the container log intact"
else
  bad "the cron job's JSON line isn't intact JSON (wrapped or split?)" "$TMP/json"
fi

# supercronic's own per-run messages are gone
if grep -qE 'msg="?(starting|job succeeded)' "$TMP/log"; then
  bad "supercronic still logs 'starting' / 'job succeeded' on every run" "$TMP/log"
else
  ok "supercronic doesn't log its own per-run messages"
fi

echo "cron: $pass passed, $fail failed"
[[ $fail -eq 0 ]]
