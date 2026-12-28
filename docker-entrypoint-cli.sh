#!/usr/bin/env bash
set -Eeuo pipefail

# Forked from https://github.com/docker-library/wordpress/blob/master/cli/docker-entrypoint.sh
# Only change vs. upstream: bash instead of /bin/sh, since this image is Debian-based
# (dash has no `set -o pipefail`). Behavior is identical.

# first arg is `-f` or `--some-option`
# or if our command is a valid wp-cli subcommand, let's invoke it through wp-cli instead
# (this allows for "docker run ghcr.io/andrewshell/wp-ols:cli help", etc)
if [ "${1#-}" != "${1-}" ] || wp help "${1-}" > /dev/null 2>&1; then
	set -- wp "$@"
fi

exec "$@"
