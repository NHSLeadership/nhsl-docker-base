# Local builds and tests, matching what CI does (.github/workflows/build-*.yml).
# Images are built for this machine's architecture only, so they can be loaded
# and run. Works with Podman too: make DOCKER=podman test-php84
DOCKER ?= docker
TAG ?= dev
REPO ?=
HOST_PORT ?= 8080
# Extra flags for docker build, e.g. DOCKER_BUILD_FLAGS=--no-cache
DOCKER_BUILD_FLAGS ?=
ARCH ?= $(shell uname -m | sed -e 's/x86_64/amd64/' -e 's/aarch64/arm64/')
PLATFORM := linux/$(ARCH)
EXPORTER := phpfpm/rootfs/usr/local/bin/php-fpm_exporter
SUPERCRONIC := phpfpm/rootfs/usr/local/bin/supercronic

.PHONY: help build-all build-caddy test-caddy clean \
	build-php83 build-php84 build-php85 test-php83 test-php84 test-php85

help:
	@echo ""
	@echo "usage: make COMMAND VAR1=something VAR2=something [...]"
	@echo ""
	@echo "Vars:"
	@echo "    DOCKER		default 'docker'. Set to 'podman' to use Podman"
	@echo "    REPO		default is blank. Prepends a Docker repo name. <repo>/<image>:<tag>"
	@echo "    TAG		default 'dev'. Appends a Docker tag <repo>/<image>:<tag>"
	@echo "    ARCH		default '$(ARCH)' (this machine). amd64 or arm64"
	@echo "    HOST_PORT		default '8080'. Port for the test-php* stacks"
	@echo ""
	@echo "Commands:"
	@echo "    build-all		Builds the Caddy and all PHP images with the same tag"
	@echo "    build-caddy		Builds the NHSLA Caddy image"
	@echo "    build-php83		Builds a PHP 8.3 image, with php-fpm_exporter and supercronic (needs Go)"
	@echo "    build-php84		Builds a PHP 8.4 image, with php-fpm_exporter and supercronic (needs Go)"
	@echo "    build-php85		Builds a PHP 8.5 image, with php-fpm_exporter and supercronic (needs Go)"
	@echo "    test-php83		Builds the PHP 8.3 image and runs tests/php/run.sh, as CI does"
	@echo "    test-php84		Builds the PHP 8.4 image and runs tests/php/run.sh, as CI does"
	@echo "    test-php85		Builds the PHP 8.5 image and runs tests/php/run.sh, as CI does"
	@echo "    test-caddy		Builds the Caddy image, runs it with PHP-FPM on port 8080 and smoke-tests it"
	@echo "    clean		Removes the locally built php-fpm_exporter and supercronic"
	@echo ""

build-all: build-caddy build-php83 build-php84 build-php85

build-caddy:
	$(DOCKER) build --platform $(PLATFORM) $(DOCKER_BUILD_FLAGS) -t $(REPO)nhsl-caddy:$(TAG) -f ./caddy/Dockerfile ./caddy/

test-caddy:
	$(DOCKER) compose -f tests/caddy/compose.yml up -d --build
	./tests/caddy/smoke.sh; status=$$?; $(DOCKER) compose -f tests/caddy/compose.yml down -v; exit $$status

# php-fpm_exporter and supercronic, built the same way as in CI
.build/php-fpm_exporter-%: scripts/build-php-fpm-exporter.sh
	./scripts/build-php-fpm-exporter.sh .build $*

.build/supercronic-%: scripts/build-supercronic.sh
	./scripts/build-supercronic.sh .build $*

# build-php84 builds PHP 8.4 from phpfpm/php84.txt, and so on
build-php83 build-php84 build-php85: build-php%: .build/php-fpm_exporter-$(ARCH) .build/supercronic-$(ARCH)
	mkdir -p $(dir $(EXPORTER))
	install -m 0755 .build/php-fpm_exporter-$(ARCH) $(EXPORTER)
	install -m 0755 .build/supercronic-$(ARCH) $(SUPERCRONIC)
	v=$$(echo $* | sed 's/^./&./'); \
	$(DOCKER) build --platform $(PLATFORM) $(DOCKER_BUILD_FLAGS) \
		--build-arg PHP_VERSION=$$v \
		--build-arg PHP_PACKAGES="$$(tr -d '\r' < ./phpfpm/php$*.txt | awk '$$1=$$1' ORS=' ')" \
		-t $(REPO)nhsl-ubuntu-phpv2:$$v-$(TAG) -f ./phpfpm/Dockerfile ./phpfpm/

test-php83 test-php84 test-php85: test-php%: build-php%
	v=$$(echo $* | sed 's/^./&./'); \
	DOCKER=$(DOCKER) HOST_PORT=$(HOST_PORT) PHPFPM_IMAGE=$(REPO)nhsl-ubuntu-phpv2:$$v-$(TAG) ./tests/php/run.sh

clean:
	rm -rf .build $(EXPORTER) $(SUPERCRONIC)
