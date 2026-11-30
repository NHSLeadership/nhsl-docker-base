#!/usr/bin/env bash
# Checks what the PHP-FPM image's log output looks like to the cluster's log
# collector (Vector reads each container's stdout/stderr), against a running
# tests/php/compose.*.yml stack serving tests/app.
#
#   COMPOSE="docker compose -f tests/php/compose.caddy.yml" ./tests/php/logging.sh
#
# The image must:
#   - pass worker stderr through as-is (decorate_workers_output = no), so a
#     JSON log line stays a JSON log line
#   - not split long lines (log_limit), so stack traces stay in one entry
#   - send PHP errors to this container's log (php.ini error_log = /dev/stderr)
#   - not write a php-fpm access log (the web server already logs requests)
set -uo pipefail

BASE=${BASE:-http://localhost:8080}
COMPOSE=${COMPOSE:?set COMPOSE to the compose command for the running stack}
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [[ -n ${2:-} ]] && head -c 400 "$2" | sed 's/^/     /' && echo; }

for i in $(seq 90); do
  [[ $(curl -s -o /dev/null -w '%{http_code}' "$BASE/ini.php") == 200 ]] && break
  sleep 1
done

marker="m$RANDOM$RANDOM"
code=$(curl -s -o "$TMP/b" -w '%{http_code}' "$BASE/log.php?m=$marker")
[[ $code == 200 ]] || bad "GET /log.php returned $code" "$TMP/b"
sleep 2  # php-fpm buffers worker output briefly
$COMPOSE logs --no-color --no-log-prefix phpfpm > "$TMP/log" 2>&1

# The JSON line: whole, undecorated, and still valid JSON
grep -F "logtest-json $marker" "$TMP/log" > "$TMP/json"
if [[ $(wc -l < "$TMP/json") -ne 1 ]]; then
  bad "JSON line should appear exactly once, found $(wc -l < "$TMP/json")" "$TMP/log"
elif grep -q 'said into std' "$TMP/json"; then
  bad "JSON line is wrapped in php-fpm's worker decoration" "$TMP/json"
elif ! python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); assert len(d["padding"])==5000' < "$TMP/json" 2>/dev/null; then
  bad "JSON line isn't intact JSON with all 5000 padding characters (split or prefixed?)" "$TMP/json"
else
  ok "a 5000+ character JSON line on stderr reaches the container log intact"
fi

# PHP errors land in this container's log, undecorated
grep -F "logtest-error $marker" "$TMP/log" > "$TMP/err"
if [[ ! -s $TMP/err ]]; then
  bad "error_log() output isn't in the php-fpm container's log" "$TMP/log"
elif grep -q 'said into std' "$TMP/err"; then
  bad "error_log() output is wrapped in php-fpm's worker decoration" "$TMP/err"
else
  ok "error_log() output reaches the container log: $(head -c 120 "$TMP/err")"
fi

# No php-fpm access log line for the request
if grep -E '"?GET /log\.php' "$TMP/log" | grep -qv 'logtest'; then
  bad "php-fpm is still writing an access log" "$TMP/log"
else
  ok "php-fpm writes no access log (the web server logs requests)"
fi

echo "logging: $pass passed, $fail failed"
[[ $fail -eq 0 ]]
