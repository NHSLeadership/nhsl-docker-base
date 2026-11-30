ifndef TAG
	TAG := dev
endif

help:
	@echo ""
	@echo "usage: make COMMAND VAR1=something VAR2=something [...]"
	@echo ""
	@echo "Vars:"
	@echo "    REPO		default is blank. Prepends a Docker repo name. <repo>/<image>:<tag>"
	@echo "    TAG		default 'dev'. Appends a Docker tag <repo>/<image>:<tag>"
	@echo ""
	@echo "Commands:"
	@echo "    build-all		Builds the Caddy and all PHP images with the same tag"
	@echo "    build-caddy		Builds the NHSLA Caddy image"
	@echo "    build-openresty	Builds the NHSLA OpenResty image (DEPRECATED: use Caddy)"
	@echo "    build-php82		Builds a PHP 8.2 image"
	@echo "    build-php83		Builds a PHP 8.3 image"
	@echo "    build-php84          Builds a PHP 8.4 image"
	@echo "    build-php85          Builds a PHP 8.5 image"
	@echo ""
	@echo "!! Test containers will be available at http://localhost:8080 once running."
	@echo "    test-php82		Builds and runs a Docker stack on port 8080 to test PHP 8.2"
	@echo "    test-php83		Builds and runs a Docker stack on port 8080 to test PHP 8.3"
	@echo "    test-php84           Builds and runs a Docker stack on port 8080 to test PHP 8.4"
	@echo "    test-php85           Builds and runs a Docker stack on port 8080 to test PHP 8.5"
	@echo "    test-caddy		Builds the Caddy image, runs it with PHP-FPM on port 8080 and smoke-tests it"
	@echo ""

build-all: build-caddy build-php82 build-php83 build-php84 build-php85

build-caddy:
	docker build --platform linux/amd64,linux/arm64 -t ${REPO}nhsl-caddy:${TAG} -f ./caddy/Dockerfile ./caddy/

test-caddy:
	docker compose -f tests/caddy/compose.yml up -d --build
	./tests/caddy/smoke.sh; status=$$?; docker compose -f tests/caddy/compose.yml down -v; exit $$status

# DEPRECATED: OpenResty is replaced by Caddy (see caddy/MIGRATING.md).
build-openresty:
	docker build --platform linux/amd64,linux/arm64 -t ${REPO}nhsl-ubuntu-openresty:${TAG} -f ./openresty/Dockerfile ./openresty/

build-php82:
	@echo "$$(tr -d '\r' < ./phpfpm/php82.txt)" > ./phpfpm/php82.txt
	docker build --platform linux/amd64,linux/arm64 --no-cache --build-arg PHP_VERSION=8.2 --build-arg PHP_PACKAGES="$$(cat ./phpfpm/php82.txt)" -t ${REPO}nhsl-ubuntu-phpv2:8.2-${TAG} -f ./phpfpm/Dockerfile ./phpfpm/

build-php83:
	@echo "$$(tr -d '\r' < ./phpfpm/php83.txt)" > ./phpfpm/php83.txt
	docker build --platform linux/amd64,linux/arm64 --no-cache --build-arg PHP_VERSION=8.3 --build-arg PHP_PACKAGES="$$(cat ./phpfpm/php83.txt)" -t ${REPO}nhsl-ubuntu-phpv2:8.3-${TAG} -f ./phpfpm/Dockerfile ./phpfpm/

build-php84:
	@echo "$$(tr -d '\r' < ./phpfpm/php84.txt)" > ./phpfpm/php84.txt
	docker build --platform linux/amd64,linux/arm64 --no-cache --build-arg PHP_VERSION=8.4 --build-arg PHP_PACKAGES="$$(cat ./phpfpm/php84.txt)" -t ${REPO}nhsl-ubuntu-phpv2:8.4-${TAG} -f ./phpfpm/Dockerfile ./phpfpm/

build-php85:
	@echo "$$(tr -d '\r' < ./phpfpm/php85.txt)" > ./phpfpm/php85.txt
	docker build --platform linux/amd64,linux/arm64 --no-cache --build-arg PHP_VERSION=8.5 --build-arg PHP_PACKAGES="$$(cat ./phpfpm/php85.txt)" -t ${REPO}nhsl-ubuntu-phpv2:8.5-${TAG} -f ./phpfpm/Dockerfile ./phpfpm/

test-php82:
	@echo "$$(tr -d '\r' < ./phpfpm/php82.txt)" > ./phpfpm/php82.txt
	env phpmods="$$(cat ./phpfpm/php82.txt)" env phpvers=8.2 docker-compose -f tests/docker-compose.yml up --build --force-recreate

test-php83:
	@echo "$$(tr -d '\r' < ./phpfpm/php83.txt)" > ./phpfpm/php83.txt
	env phpmods="$$(cat ./phpfpm/php83.txt)" env phpvers=8.3 docker compose -f tests/docker-compose.yml up --build --force-recreate

test-php84:
	@echo "$$(tr -d '\r' < ./phpfpm/php84.txt)" > ./phpfpm/php84.txt
	env phpmods="$$(cat ./phpfpm/php84.txt)" env phpvers=8.4 docker compose -f tests/docker-compose.yml up --build --force-recreate

test-php85:
	@echo "$$(tr -d '\r' < ./phpfpm/php85.txt)" > ./phpfpm/php85.txt
	env phpmods="$$(cat ./phpfpm/php85.txt)" env phpvers=8.5 docker compose -f tests/docker-compose.yml up --build --force-recreate
