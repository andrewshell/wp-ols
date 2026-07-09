#!/usr/bin/env bash
# Local build & push script for andrewshell/wp-ols.
#
# Tag scheme (matches WP version tracked in the Dockerfile):
#   andrewshell/wp-ols:latest
#   andrewshell/wp-ols:<WP_VERSION>               e.g. 7.0
#   andrewshell/wp-ols:<WP_VERSION>-php<PHP>      e.g. 7.0-php8.4
#
# Prereqs (one-time):
#   docker login
#   docker buildx create --name wp-ols --use --driver docker-container
#
# Usage:
#   ./build.sh            # multi-arch, push all three tags
#   ./build.sh --local     # local arch only, load as andrewshell/wp-ols:test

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
PHP_VERSION="8.4"   # lsphp84 is hard-coded in the Dockerfile; bump together if that changes
[ -n "$WP_VERSION" ] || { echo "ERROR: could not extract WORDPRESS_VERSION from Dockerfile" >&2; exit 1; }

if [ "$LOCAL" = "1" ]; then
	echo ">>> Building ${IMAGE}:test for local arch only (no push)"
	docker buildx build --load --tag "${IMAGE}:test" .
	exit 0
fi

echo ">>> Building ${IMAGE} (WP ${WP_VERSION}, PHP ${PHP_VERSION}) — multi-arch, push to Docker Hub"
docker buildx build \
	--platform linux/amd64,linux/arm64 \
	--tag "${IMAGE}:latest" \
	--tag "${IMAGE}:${WP_VERSION}" \
	--tag "${IMAGE}:${WP_VERSION}-php${PHP_VERSION}" \
	--push \
	.
