# NHSLA base images

Base container images for NHS Leadership Academy's PHP applications on
Kubernetes. Each site runs as one pod with two containers: a web server in
front, and PHP-FPM behind it on `127.0.0.1:9000`. The two share the app's code
through an `/app-shared` volume. Cron and queue workers run as a separate
deployment of the PHP-FPM image.

## Images

| Image | Source | Tags | Docs |
|---|---|---|---|
| `ghcr.io/nhsleadership/nhsl-ubuntu-phpv2` | [`phpfpm/`](phpfpm/) | `8.2-master`, `8.3-master`, `8.4-master`, `8.5-master` | [below](#php-fpm) |
| `ghcr.io/nhsleadership/nhsl-caddy` | [`caddy/`](caddy/) | `<caddy version>` (e.g. `2.11.9`, pin this), `master`, `latest` | [caddy/README.md](caddy/README.md) |
| `ghcr.io/nhsleadership/nhsl-ubuntu-openresty` | [`openresty/`](openresty/) | `latest`, `master` | **Deprecated**: see [below](#openresty-deprecated) |

All images are built for `linux/amd64` and `linux/arm64` and published to
GitHub's container registry. The PHP-FPM images are rebuilt from scratch every
day to pick up security fixes, and the others every Monday. CI generates an
SBOM and runs a Grype scan for each build, with results in the repository's
Security tab. If a published PHP-FPM image still has a high or critical
vulnerability with a fix available, the workflow fails so someone looks at it.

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
| `MAIL_HOST` | SMTP relay host for ssmtp | `outbound.kube-mail` |
| `MAIL_PORT` | SMTP relay port | `25` |
| `MAIL_ROOT` | ssmtp `root` address | `devops@nhsx.uk` |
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

### Startup scripts

On boot, s6-overlay (`ENTRYPOINT ["/init"]`) runs the scripts in
`/etc/cont-init.d` in order, then starts the services. `01-` and `02-` are
ours. Add your own from `03-` up, and check `ROLE` if a script should only run
in some containers.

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

| Target | What it does |
|---|---|
| `make build-php82` … `build-php85` | Build a PHP-FPM image |
| `make build-caddy` | Build the Caddy image |
| `make build-all` | Build the Caddy and all PHP-FPM images |
| `make test-caddy` | Run Caddy with PHP-FPM on port 8080 and smoke-test it |
| `make test-php82` … `test-php85` | Run a PHP-FPM image behind OpenResty on port 8080 |

Set `REPO` to prefix the image name and `TAG` to change the tag (default
`dev`). CI also runs `tests/php/run.sh` for every PHP version behind both Caddy
and OpenResty, and doesn't publish an image unless it passes.
