#!/usr/bin/env bash
# Runs tests/php/security.sh and tests/php/logging.sh against the PHP-FPM
# image under test behind each way we serve it: nhsl-caddy with the image's
# own settings, nhsl-caddy for Moodle with the charts' cgi.fix_pathinfo=1
# override, and OpenResty with the Moodle and Laravel site.confs from our
# charts. Then runs tests/php/image.sh against the image on its own (with a
# mail relay), again with an app service at the legacy s6-rc.d/user path, and
# tests/php/cron.sh against it in the CRON role.
#
#   PHPFPM_IMAGE=nhsl-ubuntu-phpv2:8.4-test ./tests/php/run.sh
#
# DOCKER=podman works too (podman compose). HOST_PORT moves it off 8080.
set -uo pipefail
cd "$(dirname "$0")/../.."
: "${PHPFPM_IMAGE:?set PHPFPM_IMAGE to the image under test}"
DOCKER=${DOCKER:-docker}
export PHPFPM_IMAGE HOST_PORT=${HOST_PORT:-8080}
export BASE=${BASE:-http://localhost:$HOST_PORT}
# The charts mount PHP overrides at /etc/php/<version>/fpm/conf.d, so do the same
PHP_VERSION=$($DOCKER run --rm --entrypoint php "$PHPFPM_IMAGE" -r 'echo PHP_MAJOR_VERSION, ".", PHP_MINOR_VERSION;') \
  || { echo "FAIL could not read the PHP version from $PHPFPM_IMAGE"; exit 1; }
export PHP_VERSION
echo "PHP $PHP_VERSION in $PHPFPM_IMAGE"; echo
status=0

stack() { # name "compose -f args" [VAR=value...]   (the VARs are for compose and security.sh)
  local name=$1 files=$2; shift 2
  local c="$DOCKER compose $files"
  echo "=== $name"
  env "$@" $c down -v --remove-orphans >/dev/null 2>&1
  if env "$@" $c up -d --quiet-pull >/dev/null 2>&1; then
    env "$@" COMPOSE="$c" ./tests/php/security.sh || { status=1; env "$@" $c logs --tail 50; }
    env "$@" COMPOSE="$c" ./tests/php/logging.sh || status=1
  else
    echo "FAIL could not start $name"; env "$@" $c logs --tail 50; status=1
  fi
  env "$@" $c down -v --remove-orphans >/dev/null 2>&1
  echo
}

stack "nhsl-caddy, laravel profile, image settings" \
  "-f tests/php/compose.caddy.yml" \
  EXPECT_FIX_PATHINFO=0 SLASH_ARGS=none
stack "nhsl-caddy, moodle profile, charts' cgi.fix_pathinfo=1 override" \
  "-f tests/php/compose.caddy.yml -f tests/php/compose.caddy-moodle.yml" \
  EXPECT_FIX_PATHINFO=1 SLASH_ARGS=script
stack "OpenResty, Moodle site.conf, image settings" \
  "-f tests/php/compose.openresty.yml" \
  SITE_CONF=./openresty-moodle.conf EXPECT_FIX_PATHINFO=0 SLASH_ARGS=script
stack "OpenResty, Laravel site.conf, image settings" \
  "-f tests/php/compose.openresty.yml" \
  SITE_CONF=../shared-app-openresty.conf EXPECT_FIX_PATHINFO=0 SLASH_ARGS=front

# The image on its own: ownership, metrics, ini settings and mail
c="$DOCKER compose -f tests/php/compose.image.yml"
echo "=== image checks"
$c down -v --remove-orphans >/dev/null 2>&1
if $c up -d --quiet-pull >/dev/null 2>&1; then
  COMPOSE="$c" ./tests/php/image.sh || { status=1; $c logs --tail 50; }
else
  echo "FAIL could not start the image checks"; $c logs --tail 50; status=1
fi
$c down -v --remove-orphans >/dev/null 2>&1
echo

# An app image adding a service at the legacy s6-rc.d/user path still boots
c="$DOCKER compose -f tests/php/compose.image.yml -f tests/php/compose.legacy-service.yml"
echo "=== app service in the legacy s6-rc.d/user bundle"
$c down -v --remove-orphans >/dev/null 2>&1
if $c up -d --quiet-pull >/dev/null 2>&1; then
  # The bind-mounted service files belong to whoever checked out the repo
  COMPOSE="$c" OWNERSHIP_IGNORE="/etc/s6-overlay/s6-rc.d/worker /etc/s6-overlay/s6-rc.d/user" \
    ./tests/php/image.sh || { status=1; $c logs --tail 50; }
  if [[ $($c logs --no-color phpfpm 2>&1) == *legacy-worker-running* ]]; then echo "ok   the legacy-path service runs"
  else echo "FAIL the legacy-path service didn't start"; status=1; fi
else
  echo "FAIL could not start the legacy-path service stack"; $c logs --tail 50; status=1
fi
$c down -v --remove-orphans >/dev/null 2>&1
echo

# The CRON role: supercronic running a job from tests/php/crontab
c="$DOCKER compose -f tests/php/compose.cron.yml"
echo "=== CRON role, supercronic"
$c down -v --remove-orphans >/dev/null 2>&1
if $c up -d --quiet-pull >/dev/null 2>&1; then
  COMPOSE="$c" ./tests/php/cron.sh || { status=1; $c logs --tail 50; }
else
  echo "FAIL could not start the CRON role"; $c logs --tail 50; status=1
fi
$c down -v --remove-orphans >/dev/null 2>&1
echo

exit $status
