FROM debian:trixie-slim
LABEL maintainer="devops@nhsx.uk"

ARG PHP_VERSION
ARG PHP_PACKAGES
ARG DEBIAN_FRONTEND=noninteractive

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

ENV S6_OVERLAY_VERSION=3.2.3.0 \
    SUPERCRONIC_VERSION=0.2.46 \
    SUPERCRONIC_SHA1_AMD64=5bcefed628e32adc08e32634db2d10e9230dbca0 \
    SUPERCRONIC_SHA1_ARM64=639ab81a72771990790df7ee87d9acfe88e5fa83 \
    HEALTHCHECK_URL=https://raw.githubusercontent.com/renatomefi/php-fpm-healthcheck/master/php-fpm-healthcheck \
    FCGI_CONNECT=127.0.0.1:9001 \
    S6_KEEP_ENV=1 \
    S6_FIX_ATTRS_HIDDEN=1 \
    S6_READ_ONLY_ROOT=1 \
    S6_LOGGING=0 \
    S6_CMD_WAIT_FOR_SERVICES_MAXTIME=0 \
    PHP_VERSION=$PHP_VERSION

COPY --chown=1000:1000 /rootfs/ /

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
        git \
        libfcgi-bin \
        openssh-client \
        procps \
        ssmtp \
        unzip \
        zip \
        xz-utils; \
    \
    # Resolve target architecture
    DPKG_ARCH="$(dpkg --print-architecture)"; \
    case "$DPKG_ARCH" in \
        amd64) S6_ARCH="x86_64";  SUPERCRONIC_ARCH="amd64"; SUPERCRONIC_SHA1="${SUPERCRONIC_SHA1_AMD64}" ;; \
        arm64) S6_ARCH="aarch64"; SUPERCRONIC_ARCH="arm64"; SUPERCRONIC_SHA1="${SUPERCRONIC_SHA1_ARM64}" ;; \
        *) echo "Unsupported architecture: $DPKG_ARCH" >&2; exit 1 ;; \
    esac; \
    \
    # Install s6-overlay
    S6_BASE="https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}"; \
    curl --proto "=https" --tlsv1.3 -fsSL "${S6_BASE}/s6-overlay-noarch.tar.xz"     -o /tmp/s6-noarch.tar.xz; \
    curl --proto "=https" --tlsv1.3 -fsSL "${S6_BASE}/s6-overlay-${S6_ARCH}.tar.xz" -o /tmp/s6-arch.tar.xz; \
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
    curl --proto "=https" --tlsv1.3 -fsSL "$HEALTHCHECK_URL" -o /usr/local/bin/php-fpm-healthcheck; \
    chmod +x /usr/local/bin/php-fpm-healthcheck; \
    \
    # Composer
    curl --proto "=https" --tlsv1.3 -fsSL https://getcomposer.org/installer \
        | php -- --install-dir=/usr/local/bin --filename=composer; \
    chmod +x /usr/local/bin/composer; \
    \
    # Supercronic
    SUPERCRONIC="supercronic-linux-${SUPERCRONIC_ARCH}"; \
    curl --proto "=https" --tlsv1.3 -fsSLO \
        "https://github.com/aptible/supercronic/releases/download/v${SUPERCRONIC_VERSION}/${SUPERCRONIC}"; \
    echo "${SUPERCRONIC_SHA1}  ${SUPERCRONIC}" | sha1sum -c -; \
    chmod +x "$SUPERCRONIC"; \
    mv "$SUPERCRONIC" "/usr/local/bin/${SUPERCRONIC}"; \
    ln -s "/usr/local/bin/${SUPERCRONIC}" /usr/local/bin/supercronic; \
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
    rm -f /etc/ssmtp/ssmtp.conf; \
    ln -s /nhsla/etc/ssmtp.conf /etc/ssmtp/ssmtp.conf; \
    \
    chmod +x /etc/cont-init.d/01-boot.sh /etc/cont-init.d/02-setup.sh; \
    date > /image_base_build_date; \
    \
    # Cleanup
    apt-get clean; \
    rm -rf /var/lib/apt/lists/* /tmp/*

USER 1000:1000

ENTRYPOINT ["/init"]
