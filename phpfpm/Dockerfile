FROM debian:trixie-slim
LABEL maintainer="devops@nhsx.uk"

ARG PHP_VERSION
ARG PHP_PACKAGES
ARG DEBIAN_FRONTEND=noninteractive

# Everything downloaded below is pinned and checked against a sha256. Renovate
# bumps the versions and, for GitHub release assets, the checksums with them.
# renovate: datasource=github-releases depName=just-containers/s6-overlay extractVersion=^v(?<version>.*)$
ARG S6_OVERLAY_VERSION=3.2.3.2
# renovate: datasource=github-release-attachments depName=just-containers/s6-overlay digestVersion=v3.2.3.2
ARG S6_OVERLAY_NOARCH_SHA256=5379750ed30a84bbd2e2dd74847ba6b5bd29cd0b2e3ea2ec58049b57eb2eda12
# renovate: datasource=github-release-attachments depName=just-containers/s6-overlay digestVersion=v3.2.3.2
ARG S6_OVERLAY_X86_64_SHA256=e6befcc96a437a3831386ecfc51808c5d3e939dc5fe3c02ae9284599e8aa2408
# renovate: datasource=github-release-attachments depName=just-containers/s6-overlay digestVersion=v3.2.3.2
ARG S6_OVERLAY_AARCH64_SHA256=b17f17a82e7a515c682a91edaf2ffdabb73f891981b6c1fd712115693a2f8b4c
# renovate: datasource=github-releases depName=aptible/supercronic extractVersion=^v(?<version>.*)$
ARG SUPERCRONIC_VERSION=0.2.52
# renovate: datasource=github-release-attachments depName=aptible/supercronic digestVersion=v0.2.52
ARG SUPERCRONIC_AMD64_SHA256=e618162b8c48b42027460defcfebf68349011c99c65e263a9965623a035be48f
# renovate: datasource=github-release-attachments depName=aptible/supercronic digestVersion=v0.2.52
ARG SUPERCRONIC_ARM64_SHA256=24b5a952bd025cb4d49f900b9c68e3d7c525e155296b08457cb9bc6514be2a1d
# renovate: datasource=github-releases depName=composer/composer
ARG COMPOSER_VERSION=2.11.3
# renovate: datasource=github-release-attachments depName=composer/composer digestVersion=2.11.3
ARG COMPOSER_SHA256=04f8b003da4e3a2459056591fbfebd02b4dc3e5adeb158616b90cf55a65113ec
# A raw file from the repository, so Renovate can't update its checksum: a
# version bump fails the build until PHP_FPM_HEALTHCHECK_SHA256 is updated too.
# renovate: datasource=github-tags depName=renatomefi/php-fpm-healthcheck
ARG PHP_FPM_HEALTHCHECK_VERSION=v0.6.0
ARG PHP_FPM_HEALTHCHECK_SHA256=53bc616c4a30f029b98bff48fdeb0c4da252cb11e4f86656a8222a67dc4e5009

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

ENV FCGI_CONNECT=127.0.0.1:9001 \
    S6_KEEP_ENV=1 \
    S6_FIX_ATTRS_HIDDEN=1 \
    S6_READ_ONLY_ROOT=1 \
    S6_LOGGING=0 \
    S6_CMD_WAIT_FOR_SERVICES_MAXTIME=0 \
    S6_STAGE2_HOOK=/usr/local/sbin/nhsla-s6-profile \
    S6_RUNTIME_PROFILE=nhsla \
    PHP_VERSION=$PHP_VERSION

# Owned by root, so nothing in the running container (uid 1000) can change the
# init scripts, services or binaries. /app and /nhsla are handed to nhsla below.
COPY /rootfs/ /

RUN set -eux; \
    # Retry transient apt download failures and treat an index that still fails to
    # download as an error, rather than silently falling back to Debian's own PHP packages.
    printf '%s\n' 'Acquire::Retries "30";' 'Acquire::https::Timeout "30";' 'APT::Update::Error-Mode "any";' \
        > /etc/apt/apt.conf.d/80-retries; \
    apt-get update; \
    # The base image is only republished every few weeks, so pull in any security
    # fixes released since then.
    apt-get upgrade -y; \
    apt-get install -y --no-install-recommends \
        busybox-static \
        ca-certificates \
        curl \
        libfcgi-bin \
        msmtp-mta \
        procps \
        unzip \
        zip \
        xz-utils; \
    # /usr/sbin/sendmail is our wrapper around msmtp's (see /usr/local/sbin/sendmail)
    dpkg-divert --local --rename --divert /usr/sbin/sendmail.msmtp --add /usr/sbin/sendmail; \
    ln -s /usr/local/sbin/sendmail /usr/sbin/sendmail; \
    \
    # download URL SHA256 FILE
    download() { \
        curl --proto "=https" --tlsv1.3 --retry 5 --retry-all-errors -fsSL "$1" -o "$3"; \
        echo "$2  $3" | sha256sum -c -; \
    }; \
    \
    # Resolve target architecture
    DPKG_ARCH="$(dpkg --print-architecture)"; \
    case "$DPKG_ARCH" in \
        amd64) S6_ARCH="x86_64";  S6_ARCH_SHA256="${S6_OVERLAY_X86_64_SHA256}";  SUPERCRONIC_SHA256="${SUPERCRONIC_AMD64_SHA256}" ;; \
        arm64) S6_ARCH="aarch64"; S6_ARCH_SHA256="${S6_OVERLAY_AARCH64_SHA256}"; SUPERCRONIC_SHA256="${SUPERCRONIC_ARM64_SHA256}" ;; \
        *) echo "Unsupported architecture: $DPKG_ARCH" >&2; exit 1 ;; \
    esac; \
    \
    # Install s6-overlay
    S6_BASE="https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}"; \
    download "${S6_BASE}/s6-overlay-noarch.tar.xz"     "$S6_OVERLAY_NOARCH_SHA256" /tmp/s6-noarch.tar.xz; \
    download "${S6_BASE}/s6-overlay-${S6_ARCH}.tar.xz" "$S6_ARCH_SHA256"           /tmp/s6-arch.tar.xz; \
    tar -C / -Jxpf /tmp/s6-noarch.tar.xz; \
    tar -C / -Jxpf /tmp/s6-arch.tar.xz; \
    rm /tmp/s6-*.tar.xz; \
    \
    # Set up Ondřej Surý's PHP repository, trusting its key for that repository only
    mkdir -p /etc/apt/keyrings; \
    curl --proto "=https" --tlsv1.3 --retry 5 --retry-all-errors -fsSL \
        https://packages.sury.org/php/apt.gpg \
        -o /etc/apt/keyrings/sury-php.gpg; \
    . /etc/os-release; \
    echo "deb [signed-by=/etc/apt/keyrings/sury-php.gpg] https://packages.sury.org/php/ ${VERSION_CODENAME} main" \
        > /etc/apt/sources.list.d/sury-php.list; \
    apt-get update; \
    # php-fpm depends on "systemd | systemd-tmpfiles". Satisfy it with the
    # standalone tmpfiles package rather than all of systemd, which a container
    # never runs.
    apt-get install -y --no-install-recommends systemd-standalone-tmpfiles ${PHP_PACKAGES}; \
    if dpkg -s systemd >/dev/null 2>&1; then echo "ERROR: systemd was installed" >&2; exit 1; fi; \
    \
    # Fail the build if PHP did not come from the Sury repository (e.g. a Debian fallback)
    for pkg in php${PHP_VERSION}-cli php${PHP_VERSION}-fpm; do \
        ver="$(dpkg-query -W -f='${Version}' "$pkg")"; \
        case "$ver" in \
            *debsuryorg*) echo "$pkg $ver" ;; \
            *) echo "ERROR: $pkg $ver is not from the Sury repository" >&2; exit 1 ;; \
        esac; \
    done; \
    \
    # PHP-FPM health check
    download "https://raw.githubusercontent.com/renatomefi/php-fpm-healthcheck/${PHP_FPM_HEALTHCHECK_VERSION}/php-fpm-healthcheck" \
        "$PHP_FPM_HEALTHCHECK_SHA256" /usr/local/bin/php-fpm-healthcheck; \
    \
    # Composer
    download "https://github.com/composer/composer/releases/download/${COMPOSER_VERSION}/composer.phar" \
        "$COMPOSER_SHA256" /usr/local/bin/composer; \
    \
    # Supercronic
    SUPERCRONIC="supercronic-linux-${DPKG_ARCH}"; \
    download "https://github.com/aptible/supercronic/releases/download/v${SUPERCRONIC_VERSION}/${SUPERCRONIC}" \
        "$SUPERCRONIC_SHA256" "/usr/local/bin/${SUPERCRONIC}"; \
    ln -s "/usr/local/bin/${SUPERCRONIC}" /usr/local/bin/supercronic; \
    \
    chmod 0755 /usr/local/bin/* /usr/local/sbin/*; \
    COMPOSER_ALLOW_SUPERUSER=1 composer --version; \
    supercronic -version; \
    \
    # User and directory setup
    useradd --create-home --shell /bin/bash --uid 1000 nhsla; \
    mkdir -p /app/public /nhsla; \
    chown -R nhsla:nhsla /app /nhsla; \
    \
    # PHP-FPM master config tweaks. Note: php.ini and www.conf are supplied
    # wholesale via the /nhsla/etc symlinks below, so only php-fpm.conf (which
    # is not symlinked) is edited in place here.
    sed -i \
        -e 's|error_log =.*|error_log = /dev/stderr|' \
        -e 's|;daemonize\s*=\s*yes|daemonize = no|g' \
        -e 's|pid =.*|pid = /nhsla/etc/php-fpm.pid|' \
        -e 's|;log_level = notice|log_level = warning|g' \
        -e 's|;log_limit = .*|log_limit = 65536|' \
        /etc/php/${PHP_VERSION}/fpm/php-fpm.conf; \
    # Lines longer than log_limit are split, which breaks JSON log lines and
    # stack traces. Fail the build if the default line has moved.
    grep -qx 'log_limit = 65536' /etc/php/${PHP_VERSION}/fpm/php-fpm.conf; \
    \
    # Symlink config files to /nhsla/etc/
    rm -f /etc/php/${PHP_VERSION}/fpm/php.ini \
          /etc/php/${PHP_VERSION}/fpm/pool.d/www.conf; \
    ln -s /nhsla/etc/php.ini /etc/php/${PHP_VERSION}/fpm/php.ini; \
    ln -s /nhsla/etc/www.conf /etc/php/${PHP_VERSION}/fpm/pool.d/www.conf; \
    # CLI overrides point at /nhsla/setup (baked into the image) rather than
    # /nhsla/etc, so they also apply when /init (and 01-boot.sh) hasn't run,
    # e.g. Kubernetes Jobs, docker run/exec overrides and downstream RUN steps.
    ln -s /nhsla/setup/php-cli.ini /etc/php/${PHP_VERSION}/cli/conf.d/99-nhsla-cli.ini; \
    ln -s /etc/php/${PHP_VERSION}/fpm /etc/php/fpm; \
    ln -s /etc/php/${PHP_VERSION}/cli /etc/php/cli; \
    # msmtp's config is written by 02-setup.sh from the MAIL_* variables
    ln -sf /nhsla/etc/msmtprc /etc/msmtprc; \
    \
    chmod 0755 /etc/cont-init.d/*.sh /etc/s6-overlay/s6-rc.d/*/run; \
    # Our own services go in user-bundles.d/user. Images built on this one may
    # still use the legacy s6-rc.d/user bundle, which s6-overlay 3.2.3.1+
    # can't handle on a read-only root, so s6-overlay reads a copy made in /run
    # at boot instead (see /usr/local/sbin/nhsla-s6-profile).
    if [ -e /etc/s6-overlay/s6-rc.d/user ]; then echo "ERROR: use /etc/s6-overlay/user-bundles.d/user" >&2; exit 1; fi; \
    mkdir -p /etc/cont-profile.d; \
    ln -s /run/nhsla-s6-profile /etc/cont-profile.d/nhsla; \
    date > /image_base_build_date; \
    \
    # Cleanup
    apt-get clean; \
    rm -rf /var/lib/apt/lists/* /tmp/*; \
    \
    # Fail the build if anything outside the app, /nhsla and nhsla's home
    # belongs to nhsla, as the running container could then change it.
    owned="$(find / -xdev \( -path /app -o -path /nhsla -o -path /home/nhsla \) -prune \
        -o \( -user 1000 -o -group 1000 \) -print)"; \
    if [ -n "$owned" ]; then echo "ERROR: owned by nhsla: $owned" >&2; exit 1; fi

USER 1000:1000

ENTRYPOINT ["/init"]
