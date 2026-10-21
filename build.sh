#!/usr/bin/env bash
# Local build & push script for andrewshell/wp-ols.
#
# Tag scheme (matches WP version tracked in the Dockerfile):
#   andrewshell/wp-ols:latest
#   andrewshell/wp-ols:<WP_VERSION>               e.g. 7.1.3
#   andrewshell/wp-ols:<WP_VERSION>-php<PHP>      e.g. 7.1.3-php8.4
#
# ...and the wp-cli companion image (built from the same Dockerfile's "cli" target):
#   andrewshell/wp-ols:cli
#   andrewshell/wp-ols:cli-php<PHP>               e.g. cli-php8.4
#   andrewshell/wp-ols:cli-<CLI_VERSION>-php<PHP> e.g. cli-2.12.0-php8.4
#
# Prereqs (one-time):
#   docker login
#   docker buildx create --name wp-ols --use --driver docker-container
#
# Usage:
#   ./build.sh            # multi-arch, push both images
#   ./build.sh --local    # local arch only, load as :test and :cli-test

set -euo pipefail

IMAGE="andrewshell/wp-ols"
LOCAL=0

for arg in "$@"; do
	case "$arg" in
		--local) LOCAL=1 ;;
		*) echo "unknown arg: $arg" >&2; exit 1 ;;
	esac
done

cd "$(dirname "$0")"

# Derive versions from Dockerfile so tags can't drift out of sync with the image.
WP_VERSION="$(awk -F= '/^ENV WORDPRESS_VERSION=/ { print $2 }' Dockerfile)"
CLI_VERSION="$(awk -F= '/^ENV WORDPRESS_CLI_VERSION=/ { print $2 }' Dockerfile)"
PHP_VERSION="8.4"   # lsphp84 is hard-coded in the Dockerfile; bump together if that changes
[ -n "$WP_VERSION" ] || { echo "ERROR: could not extract WORDPRESS_VERSION from Dockerfile" >&2; exit 1; }
[ -n "$CLI_VERSION" ] || { echo "ERROR: could not extract WORDPRESS_CLI_VERSION from Dockerfile" >&2; exit 1; }

if [ "$LOCAL" = "1" ]; then
	echo ">>> Building ${IMAGE}:test for local arch only (no push)"
	docker buildx build --load --target server --tag "${IMAGE}:test" .

	echo ">>> Building ${IMAGE}:cli-test for local arch only (no push)"
	docker buildx build --load --target cli --tag "${IMAGE}:cli-test" .
	exit 0
fi

echo ">>> Building ${IMAGE} (WP ${WP_VERSION}, PHP ${PHP_VERSION}) — multi-arch, push to Docker Hub"
docker buildx build \
	--platform linux/amd64,linux/arm64 \
	--target server \
	--tag "${IMAGE}:latest" \
	--tag "${IMAGE}:${WP_VERSION}" \
	--tag "${IMAGE}:${WP_VERSION}-php${PHP_VERSION}" \
	--push \
	.

echo ">>> Building ${IMAGE} cli (WP-CLI ${CLI_VERSION}, PHP ${PHP_VERSION}) — multi-arch, push to Docker Hub"
docker buildx build \
	--platform linux/amd64,linux/arm64 \
	--target cli \
	--tag "${IMAGE}:cli" \
	--tag "${IMAGE}:cli-php${PHP_VERSION}" \
	--tag "${IMAGE}:cli-${CLI_VERSION}-php${PHP_VERSION}" \
	--push \
	.
