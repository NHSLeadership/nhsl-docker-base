#!/usr/bin/env bash
# Builds php-fpm_exporter for the PHP-FPM image, for each architecture given,
# into OUT_DIR/php-fpm_exporter-<arch>. Used by the build-php workflow and the
# Makefile, so CI and local builds get the same binary.
#
#   ./scripts/build-php-fpm-exporter.sh OUT_DIR amd64 [arm64 ...]
#
# v2.3.6 is the last release and pins dependencies with known vulnerabilities,
# so bump those to fixed versions before building. The Go toolchain (and so the
# standard library) is whatever `go` is on PATH; CI uses the latest stable Go.
# Renovate keeps the versions below up to date.
set -euo pipefail

# renovate: datasource=github-tags depName=sysdiglabs/php-fpm_exporter
EXPORTER_VERSION=v2.3.6
# renovate: datasource=go depName=github.com/sirupsen/logrus
LOGRUS_VERSION=v1.10.2
# renovate: datasource=go depName=golang.org/x/text
X_TEXT_VERSION=v0.44.0

out=${1:?usage: $0 OUT_DIR ARCH...}; shift
[[ $# -gt 0 ]] || { echo "usage: $0 OUT_DIR ARCH..." >&2; exit 2; }
mkdir -p "$out"; out=$(cd "$out" && pwd)

src=$(mktemp -d); trap 'rm -rf "$src"' EXIT
git -c advice.detachedHead=false clone -q --depth 1 --branch "$EXPORTER_VERSION" \
  https://github.com/sysdiglabs/php-fpm_exporter "$src"
cd "$src"
go get "github.com/sirupsen/logrus@$LOGRUS_VERSION" "golang.org/x/text@$X_TEXT_VERSION"
go mod tidy

for arch in "$@"; do
  CGO_ENABLED=0 GOOS=linux GOARCH="$arch" go build -trimpath -ldflags='-s -w' \
    -o "$out/php-fpm_exporter-$arch" .
  echo "built $out/php-fpm_exporter-$arch"
done
go version -m "$out/php-fpm_exporter-$1" | grep -E 'go1|logrus|x/text'
