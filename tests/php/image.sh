#!/usr/bin/env bash
# Checks the PHP-FPM image itself, against a running tests/php/compose.image.yml
# stack: file ownership, php-fpm_exporter metrics, FPM and CLI ini settings, and
# mail through msmtp to a Mailpit relay.
#
#   COMPOSE="docker compose -f tests/php/compose.image.yml" ./tests/php/image.sh
set -uo pipefail

COMPOSE=${COMPOSE:?set COMPOSE to the compose command for the running stack}
MAIL_ROOT=mailroot@nhsla.test   # as in compose.image.yml
ROOT=/app-shared/public
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [[ -n ${2:-} ]] && head -c 600 "$2" | sed 's/^/     /' && echo; }
in_fpm() { $COMPOSE exec -T phpfpm "$@"; }
# FastCGI request to php-fpm from inside its container: fcgi SCRIPT [QUERY_STRING]
fcgi() {
  in_fpm env REQUEST_METHOD=GET SCRIPT_FILENAME="$ROOT/$1" SCRIPT_NAME="/$1" REQUEST_URI="/$1" \
    QUERY_STRING="${2:-}" DOCUMENT_ROOT=$ROOT cgi-fcgi -bind -connect 127.0.0.1:9000
}

# Wait for php-fpm (which copies the app into /app-shared on boot)
for i in $(seq 90); do
  fcgi ini.php 2>/dev/null | grep -q '^cgi.fix_pathinfo=' && break
  sleep 1
done

# --- Only the app and /nhsla belong to nhsla, so it can't change the image
# OWNERSHIP_IGNORE: space-separated paths to skip (e.g. bind mounts)
prune=""; for p in /app /app-shared /nhsla /home/nhsla /run /tmp /proc /sys /dev ${OWNERSHIP_IGNORE:-}; do
  prune="$prune${prune:+ -o }-path $p"
done
in_fpm sh -c "find / -xdev \\( $prune \\) -prune -o \\( -user 1000 -o -group 1000 \\) -print 2>/dev/null; true" > "$TMP/owned"
if [[ ! -s $TMP/owned ]]; then ok "nothing outside /app and /nhsla is owned by nhsla"
else bad "files outside /app and /nhsla are owned by nhsla" "$TMP/owned"; fi

# --- php-fpm_exporter
for i in $(seq 20); do
  in_fpm curl -s http://127.0.0.1:9253/metrics > "$TMP/metrics" 2>&1 && grep -q '^phpfpm_up' "$TMP/metrics" && break
  sleep 1
done
if grep -qE '^phpfpm_up\{.*\} 1$' "$TMP/metrics"; then ok "php-fpm_exporter reports phpfpm_up 1 on :9253"
else bad "php-fpm_exporter metrics on :9253 don't show phpfpm_up 1" "$TMP/metrics"; fi

# --- FPM settings
fcgi ini.php > "$TMP/ini" 2>&1
for want in opcache.enable=1 opcache.validate_timestamps=0 session.use_strict_mode=1 \
            session.cookie_httponly=1 session.cookie_samesite=Lax \
            upload_max_filesize=512M post_max_size=520M; do
  if grep -qx "$want" <(tr -d '\r' < "$TMP/ini"); then ok "php-fpm: $want"
  else bad "php-fpm: want $want" "$TMP/ini"; fi
done

# --- The CLI keeps checking files for changes (and doesn't get FPM's php.ini)
got=$(in_fpm php -r 'echo ini_get("opcache.validate_timestamps"), " ", ini_get("session.use_strict_mode");' 2>/dev/null)
if [[ $got == "1 0" ]]; then ok "CLI: opcache.validate_timestamps and session settings are PHP's defaults"
else bad "CLI: want '1 0' for opcache.validate_timestamps and session.use_strict_mode, got '$got'"; fi

# --- Mail. mailpit SUBJECT: writes the first message with that subject to $TMP/mail
mailpit() {
  local id
  for i in $(seq 20); do
    id=$(in_fpm curl -s "http://mailpit:8025/api/v1/search?query=subject:%22${1// /%20}%22" \
      2>/dev/null | python3 -c 'import json,sys; m=json.load(sys.stdin)["messages"]; print(m[0]["ID"] if m else "")' 2>/dev/null)
    [[ -n $id ]] && break
    sleep 0.5
  done
  [[ -n $id ]] && in_fpm curl -s "http://mailpit:8025/api/v1/message/$id/headers" > "$TMP/mail" 2>/dev/null
}
# Envelope sender and recipients, as the relay saw them
envelope() {
  python3 -c 'import json,sys; h=json.load(open(sys.argv[1])); print(*h.get("Return-Path", []), *h.get("To", []), *h.get("Bcc", []))' "$TMP/mail"
}
# check_mail NAME SUBJECT ENVELOPE_SENDER RECIPIENT
check_mail() {
  if ! mailpit "$2"; then bad "$1: no message arrived at the relay"; return; fi
  local env; env=$(envelope)
  if [[ " $env " == " <$3> "*"$4 "* ]]; then ok "$1"
  else bad "$1: want envelope from <$3> to $4, got: $env" "$TMP/mail"; fi
}

m="m$RANDOM$RANDOM"
fcgi mail.php "m=$m" > "$TMP/out" 2>&1
grep -q 'bool(true)' "$TMP/out" || bad "php-fpm: mail() returned false" "$TMP/out"
check_mail "php-fpm: mail() is relayed, with the envelope sender from the From: header" \
  "mailtest $m" noreply@app.example someone@example.com

m="m$RANDOM$RANDOM"
fcgi mail.php "m=$m&f=1" > "$TMP/out" 2>&1
check_mail "php-fpm: mail() with -f uses that as the envelope sender" \
  "mailtest $m" bounce@app.example someone@example.com

m="m$RANDOM$RANDOM"
in_fpm php -r "mail('root', 'clitest $m', 'body');" > "$TMP/out" 2>&1
check_mail "CLI: mail() to root, without a From: header, goes to and from MAIL_ROOT" \
  "clitest $m" "$MAIL_ROOT" "$MAIL_ROOT"

echo "image: $pass passed, $fail failed"
[[ $fail -eq 0 ]]
