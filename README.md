# NHSLA base images

Base container images for NHS Leadership Academy's PHP applications on
Kubernetes. Each site runs as one pod with two containers: a web server in
front, and PHP-FPM behind it on `127.0.0.1:9000`. The two share the app's code
through an `/app-shared` volume. Cron and queue workers run as a separate
deployment of the PHP-FPM image.

## Images

| Image | Source | Tags | Docs |
|---|---|---|---|
| `ghcr.io/nhsleadership/nhsl-ubuntu-phpv2` | [`phpfpm/`](phpfpm/) | `8.3-master`, `8.4-master`, `8.5-master`; dated builds such as `8.4-20261208` | [below](#php-fpm) |
| `ghcr.io/nhsleadership/nhsl-caddy` | [`caddy/`](caddy/) | `<caddy version>` (e.g. `2.11.9`, pin this), `master`, `latest`; dated builds such as `2.11.9-20261208` | [caddy/README.md](caddy/README.md) |
| `ghcr.io/nhsleadership/nhsl-ubuntu-openresty` | [`openresty/`](openresty/) | `latest`, `master` | **Deprecated**: see [below](#openresty-deprecated) |

All images are built for `linux/amd64` and `linux/arm64` and published to
GitHub's container registry. The PHP-FPM images are rebuilt from scratch every
day to pick up security fixes, and the others every Monday. CI generates an
SBOM and runs a Grype scan for each build, with results in the repository's
Security tab. If a published PHP-FPM image still has a high or critical
vulnerability with a fix available, the workflow fails so someone looks at it.

### Tags and retention

The PHP-FPM and Caddy images get two kinds of tag:

- **Moving tags** (`8.4-master`, `2.11.9`, `latest`…) always point at the
  newest build, so you get security fixes when pods restart.
- **Dated tags** (`8.4-20261208`, `2.11.9-20261208`) never move. Pin one to
  hold a site on a known build, e.g. while investigating a regression, then
  move back. A second build on the same day gets `8.4-20261208.1`, and so on.

A weekly workflow ([`ghcr-retention.yml`](.github/workflows/ghcr-retention.yml))
deletes dated builds older than 90 days (keeping the newest 10 of each series
whatever their age), and untagged images more than 14 days old that no tag
uses. Anything a moving tag points at is never deleted. Don't pin images by
digest alone: an untagged digest is deleted after 14 days.

### Verifying images

Each image carries an SBOM and build provenance, and a signed provenance
attestation from GitHub Actions. To check an image was built by this
repository's workflows:

```bash
gh attestation verify oci://ghcr.io/nhsleadership/nhsl-ubuntu-phpv2:8.4-master -R NHSLeadership/nhsl-docker-base
docker buildx imagetools inspect ghcr.io/nhsleadership/nhsl-ubuntu-phpv2:8.4-master --format '{{ json .SBOM }}'
```

## OpenResty (deprecated)

`nhsl-ubuntu-openresty` is deprecated. **Use `nhsl-caddy` for new sites, and
move existing ones over** with [caddy/MIGRATING.md](caddy/MIGRATING.md).

Until the remaining charts have moved, the OpenResty image is still rebuilt
weekly for security fixes, but it gets no new features or configuration
changes. It will be removed once nothing uses it.

The OpenResty image runs on port 8080, with Lua Prometheus metrics on 9145. Its
config lives at `/usr/local/openresty/nginx/conf/nginx.conf` and
`/usr/local/openresty/nginx/conf/site.conf`; charts override `site.conf` with a
ConfigMap.

## Common to all images

- They run as the `nhsla` user, uid/gid `1000`, and need no extra capabilities.
- They're built for a read-only root filesystem. Mount writable volumes
  (emptyDirs in Kubernetes) where each image needs them:
  - PHP-FPM: `/nhsla/etc`, `/run`, `/tmp` and `/app-shared`
  - Caddy: `/tmp` and `/app-shared` (see [caddy/README.md](caddy/README.md#running-in-kubernetes))

  Nothing can be installed or changed in a running container, so debug
  problems locally or through logs and metrics, not by editing production pods.

## PHP-FPM

A Debian (trixie) image with PHP-FPM from [Ondřej Surý's repository](https://deb.sury.org/),
[s6-overlay](https://github.com/just-containers/s6-overlay) as init,
[supercronic](https://github.com/aptible/supercronic) for cron, and
[`php-fpm_exporter`](https://github.com/sysdiglabs/php-fpm_exporter) for
metrics. It was based on Ubuntu until December 2026; the image name still says
`ubuntu` so existing charts keep working.

### Roles

The `ROLE` environment variable chooses what the container runs:

| `ROLE` | Runs |
|---|---|
| unset (default) | PHP-FPM |
| `CRON` or `WORKER` | supercronic only, using the crontab at `/nhsla/cron` |
| `MONOLITHIC` | PHP-FPM and supercronic |

The crontab must be owned by `nhsla`, because jobs run as that user:

```
* * * * * /usr/bin/php /app-shared/artisan schedule:run
```

Job output is passed through to stdout as-is, so JSON log lines stay JSON.

### Environment variables

| Variable | Description | Default |
|---|---|---|
| `AWS_HOST_ENVIRONMENT` | If set, the app is copied from `/app` to `/app-shared` on startup, for the web server container to read | |
| `ENVIRONMENT` | Unless this is `production`, `display_errors` is turned on | |
| `MAIL_HOST` | SMTP relay host for msmtp (`/usr/sbin/sendmail`) | `outbound.kube-mail` |
| `MAIL_PORT` | SMTP relay port | `25` |
| `MAIL_ROOT` | Where mail to a bare local name (`root`) goes, and the envelope sender when a message has no `From:` | `devops@nhsx.uk` |
| `REDIS_SESSIONS` | If set to any value, PHP sessions are stored in Redis | |
| `REDIS_HOST` | Redis `host[:port]` for sessions. Port defaults to `6379` | `redis:6379` |
| `ROLE` | See [Roles](#roles) | |

### Ports

| Port | Listens on | Use |
|---|---|---|
| 9000 | `127.0.0.1` | PHP-FPM (FastCGI), for the web server in the same pod |
| 9001 | `127.0.0.1` | PHP-FPM status and ping, on its own listener so it answers when the pool is full |
| 9253 | all interfaces | `php-fpm_exporter` Prometheus metrics |

### Configuration

The defaults should suit most sites. To change them, mount a ConfigMap or build
a layered image. Don't use environment variables for this.

| File | Purpose |
|---|---|
| `/nhsla/etc/php.ini` | FPM `php.ini` (copied from `/nhsla/setup/` on startup) |
| `/nhsla/etc/www.conf` | FPM pool |
| `/etc/php/fpm/conf.d/*.ini` | Extra FPM ini files. Prefer these to replacing `php.ini` |
| `/etc/php/cli/conf.d/*.ini` | Extra CLI ini files (cron, wp-cli, artisan) |

The CLI uses the package's stock `php.ini` plus `99-nhsla-cli.ini`, which sets
`variables_order = "EGPCS"` so `$_ENV` is filled in as it is under FPM.

If you replace `php.ini` or `www.conf` wholesale, keep these settings:
- `cgi.fix_pathinfo=0` in `php.ini`
- `security.limit_extensions = .php` in `www.conf`, so php-fpm never runs a
  file that isn't `.php` (an uploaded image containing PHP, for example)
- `pm.status_listen = 127.0.0.1:9001` in `www.conf`, which metrics and
  `php-fpm-healthcheck` rely on

Moodle behind Caddy needs `cgi.fix_pathinfo=1`, which its charts set in a
drop-in (see [caddy/MIGRATING.md](caddy/MIGRATING.md)). That is only safe with
`limit_extensions` in place. `tests/php/run.sh` checks these settings.

Other defaults in `php.ini` worth knowing:

- **OPcache never checks files for changes** (`opcache.validate_timestamps=0`),
  because code can't change in a running container. Restart the container to
  pick up new code. For local development with code mounted from your machine,
  add `opcache.validate_timestamps=1` in an `/etc/php/fpm/conf.d/` drop-in. The
  CLI isn't affected. OPcache gets 256 MB and up to 32531 files, enough for
  Moodle; count it in the pod's memory limit (see [Scaling](#scaling)).
- **Session cookies** are `HttpOnly` and `SameSite=Lax`, and
  `session.use_strict_mode=1` rejects session IDs PHP didn't issue. They aren't
  marked `Secure`, as TLS ends before the pod and plain-HTTP local development
  would lose its session; set `session.cookie_secure=1` in a drop-in if your
  site is HTTPS only. Moodle, Laravel and WordPress manage their own cookies,
  so this mostly affects apps using PHP's sessions directly. Sites that need
  the session cookie on cross-site POSTs (SAML, for example) need
  `session.cookie_samesite=None` with `cookie_secure=1`.
- **Uploads** are limited to 512 MB per file (`upload_max_filesize`), and
  520 MB per request (`post_max_size`) so a 512 MB file still fits alongside
  the rest of the form. (`upload_max_filesize` used to say 1G, but
  `post_max_size` held uploads to under 512 MB anyway.)

### Mail

`/usr/sbin/sendmail` (which PHP's `mail()` uses) is
[msmtp](https://marlam.de/msmtp/), relaying without authentication or TLS to
`MAIL_HOST:MAIL_PORT`. As with ssmtp, which the image used before, the
envelope sender is the message's `From:` address unless the sender passes
`-f`, so SPF and DMARC alignment are unchanged. msmtp's config is written to
`/nhsla/etc/msmtprc` on startup.

### Startup scripts

On boot, s6-overlay (`ENTRYPOINT ["/init"]`) runs the scripts in
`/etc/cont-init.d` in order, then starts the services. `01-` and `02-` are
ours. Add your own from `03-` up, and check `ROLE` if a script should only run
in some containers.

To add a service, define it in `/etc/s6-overlay/s6-rc.d/<name>/` and add an
empty `/etc/s6-overlay/user-bundles.d/user/contents.d/<name>`. The old
`/etc/s6-overlay/s6-rc.d/user/contents.d/<name>` still works, with a warning,
but is deprecated: s6-overlay 3.2.3.1+ can't use it on a read-only root, so on
each boot `nhsla-s6-profile` makes a copy of `/etc/s6-overlay` in `/run` with
those entries moved, and s6-overlay reads that (`S6_RUNTIME_PROFILE=nhsla`).
Having both paths is fine, so images can move over while older base images
are still in use (s6-overlay before 3.2.3.1 only reads the old path).

### Scaling

Scale **horizontally**: add pods (usually with an HPA) rather than workers per
pod. So the pool uses a static process manager, which gives each pod a fixed,
predictable footprint:

```
pm = static
pm.max_children = 10          # fixed number of always-on workers
pm.max_requests = 1000        # recycle each worker to bound memory leaks
request_terminate_timeout = 60s
```

**`pm.max_children` must match the container's memory limit.** At worst, each
worker uses up to `memory_limit` (default `128M`), so 10 workers can use about
1.3 GB, plus OPcache and base overhead. Idle workers use tens of MB, but heavy
requests (Moodle, image processing) can reach the limit. As a rule of thumb:

```
pm.max_children ≈ (memory limit − OPcache − base) / realistic peak worker RSS
```

If a chart changes the PHP container's memory limit, override `www.conf` to
change `max_children` to match. Less memory with the same `max_children` risks
OOM kills under load. More memory without raising it is wasted. Laravel,
WordPress and Moodle have very different footprints, so treat `10` as a
cautious starting point.

**Don't scale on CPU alone.** A pool whose workers are all waiting on a
database or API can be full, with requests queuing, while CPU is idle. Scale on
pool saturation from `php-fpm_exporter` (active processes, listen queue
length), or on request latency.

### PHP extensions

All supported versions install the same packages (see `phpfpm/php8*.txt`):

`apcu`, `bcmath`, `cli`, `common`, `curl`, `fpm`, `gd`, `imagick`, `intl`,
`ldap`, `mbstring`, `memcached`, `mysql`, `opcache`, `pgsql`, `redis`, `soap`,
`sqlite3`, `tidy`, `xml`, `zip`

`common` provides `calendar`, `ctype`, `exif`, `ffi`, `fileinfo`, `ftp`,
`gettext`, `iconv`, `pdo`, `phar`, `posix`, `sockets` and others; `xml`
provides `dom`, `simplexml`, `xmlreader`, `xmlwriter` and `xsl`; `mysql`
provides `mysqli` and `pdo_mysql`.

In PHP 8.5, OPcache is part of PHP itself and always enabled, so there's no
`php8.5-opcache` package.

## Building and testing

```bash
make help
```

The Makefile does what CI does, for this machine's architecture only (so the
image can be run). Building a PHP-FPM image builds `php-fpm_exporter` first,
which needs [Go](https://go.dev/dl/).

| Target | What it does |
|---|---|
| `make build-php83` … `build-php85` | Build a PHP-FPM image |
| `make test-php83` … `test-php85` | Build a PHP-FPM image and run `tests/php/run.sh` against it, as CI does |
| `make build-caddy` | Build the Caddy image |
| `make build-all` | Build the Caddy and all PHP-FPM images |
| `make test-caddy` | Run Caddy with PHP-FPM on port 8080 and smoke-test it |

Set `REPO` to prefix the image name and `TAG` to change the tag (default
`dev`). For Podman, add `DOCKER=podman`; if port 8080 is taken, set
`HOST_PORT`:

```bash
make DOCKER=podman HOST_PORT=18080 test-php84
```

`tests/php/run.sh` runs the image behind both Caddy and OpenResty and checks
PATH_INFO handling, that uploads can't run as PHP, logging, file ownership,
metrics, `php.ini` settings, mail and cron. CI runs it for every PHP version on
amd64 and arm64, and doesn't publish an image unless it passes.
