#!/usr/bin/env bash
# Local build & push script for ghcr.io/andrewshell/wp-ols.
#
# Tag scheme (matches WP version tracked in the Dockerfile):
#   ghcr.io/andrewshell/wp-ols:latest
#   ghcr.io/andrewshell/wp-ols:<WP_VERSION>               e.g. 7.2
#   ghcr.io/andrewshell/wp-ols:<WP_VERSION>-php<PHP>      e.g. 7.2-php8.5
#
# ...and the wp-cli companion image (built from the same Dockerfile's "cli" target):
#   ghcr.io/andrewshell/wp-ols:cli
#   ghcr.io/andrewshell/wp-ols:cli-php<PHP>               e.g. cli-php8.5
#   ghcr.io/andrewshell/wp-ols:cli-<CLI_VERSION>-php<PHP> e.g. cli-3.0.1-php8.5
#
# Prereqs (one-time):
#   gh auth refresh -s write:packages
#   gh auth token | docker login ghcr.io -u andrewshell --password-stdin
#   docker buildx create --name wp-ols --use --driver docker-container
#
# Usage:
#   ./build.sh            # multi-arch, push both images
#   ./build.sh --local    # local arch only, load as :test and :cli-test

set -euo pipefail

IMAGE="ghcr.io/andrewshell/wp-ols"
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
PHP_VERSION="8.5"   # lsphp85 is hard-coded in the Dockerfile; bump together if that changes
[ -n "$WP_VERSION" ] || { echo "ERROR: could not extract WORDPRESS_VERSION from Dockerfile" >&2; exit 1; }
[ -n "$CLI_VERSION" ] || { echo "ERROR: could not extract WORDPRESS_CLI_VERSION from Dockerfile" >&2; exit 1; }

if [ "$LOCAL" = "1" ]; then
	echo ">>> Building ${IMAGE}:test for local arch only (no push)"
	docker buildx build --load --target server --tag "${IMAGE}:test" .

	echo ">>> Building ${IMAGE}:cli-test for local arch only (no push)"
	docker buildx build --load --target cli --tag "${IMAGE}:cli-test" .
	exit 0
fi

echo ">>> Building ${IMAGE} (WP ${WP_VERSION}, PHP ${PHP_VERSION}) — multi-arch, push to ghcr.io"
docker buildx build \
	--platform linux/amd64,linux/arm64 \
	--target server \
	--tag "${IMAGE}:latest" \
	--tag "${IMAGE}:${WP_VERSION}" \
	--tag "${IMAGE}:${WP_VERSION}-php${PHP_VERSION}" \
	--push \
	.

echo ">>> Building ${IMAGE} cli (WP-CLI ${CLI_VERSION}, PHP ${PHP_VERSION}) — multi-arch, push to ghcr.io"
docker buildx build \
	--platform linux/amd64,linux/arm64 \
	--target cli \
	--tag "${IMAGE}:cli" \
	--tag "${IMAGE}:cli-php${PHP_VERSION}" \
	--tag "${IMAGE}:cli-${CLI_VERSION}-php${PHP_VERSION}" \
	--push \
	.
