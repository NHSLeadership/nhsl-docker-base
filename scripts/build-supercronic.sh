#!/usr/bin/env bash
# Builds supercronic for the PHP-FPM image, for each architecture given, into
# OUT_DIR/supercronic-<arch>. Used by the build-php workflow and the Makefile,
# so CI and local builds get the same binary.
#
#   ./scripts/build-supercronic.sh OUT_DIR amd64 [arm64 ...]
#
# Upstream's release binaries are built with whichever Go was current at
# release time, so their standard library falls behind between releases (and
# Grype fails the build). Building from the release tag with the Go on PATH
# (CI uses the latest stable Go) picks up standard library fixes with the next
# daily build. Flags match upstream's build.sh. Renovate keeps the version up
# to date.
set -euo pipefail

# renovate: datasource=github-tags depName=aptible/supercronic
SUPERCRONIC_VERSION=v0.2.52

out=${1:?usage: $0 OUT_DIR ARCH...}; shift
[[ $# -gt 0 ]] || { echo "usage: $0 OUT_DIR ARCH..." >&2; exit 2; }
mkdir -p "$out"; out=$(cd "$out" && pwd)

src=$(mktemp -d); trap 'rm -rf "$src"' EXIT
git -c advice.detachedHead=false clone -q --depth 1 --branch "$SUPERCRONIC_VERSION" \
  https://github.com/aptible/supercronic "$src"
cd "$src"

for arch in "$@"; do
  # GOTOOLCHAIN=local: build with the Go on PATH, never one go.mod asks for
  GOTOOLCHAIN=local CGO_ENABLED=0 GOOS=linux GOARCH="$arch" go build -trimpath \
    -ldflags="-s -w -X 'main.Version=$SUPERCRONIC_VERSION'" \
    -o "$out/supercronic-$arch" .
  echo "built $out/supercronic-$arch"
done
go version -m "$out/supercronic-$1" | head -1
