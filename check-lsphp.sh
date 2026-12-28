#!/usr/bin/env bash
# Poll LiteSpeed's trixie apt repo for an lsphp85 build that clears the
# Dockerfile's PHP_MIN_VERSION_ID (the PHP2Shell build check).
#
# Usage:
#   ./check-lsphp.sh              # check once
#   ./check-lsphp.sh --watch 900  # re-check every 900s until there's news
#
# Exit codes:
#   0  every arch build.sh targets has lsphp85 >= the required minimum — rebuild
#   1  nothing new yet
#   2  a new build appeared below the minimum — possibly a backported fix;
#      check LiteSpeed's changelog before overriding PHP_MIN_VERSION_ID
#   3  repo or Dockerfile could not be read
#
# When raising the minimum for a new advisory, set KNOWN_VULNERABLE to the last
# build seen before the fix (e.g. 8.5.14-2+trixie); any other build below the
# minimum counts as news (exit 2).

set -euo pipefail

REPO="https://rpms.litespeedtech.com/debian/dists/trixie/main"
ARCHES="amd64 arm64"   # same platforms as build.sh
KNOWN_VULNERABLE="${KNOWN_VULNERABLE:-}"
WATCH=0

case "${1-}" in
	--watch) WATCH="${2:-900}" ;;
	"") ;;
	*) echo "unknown arg: $1" >&2; exit 3 ;;
esac

cd "$(dirname "$0")"

# Derive the minimum from the Dockerfile so this can't drift from the build check.
MIN_ID="$(awk -F= '/^ARG PHP_MIN_VERSION_ID=/ { print $2 }' Dockerfile)"
[ -n "$MIN_ID" ] || { echo "ERROR: could not extract PHP_MIN_VERSION_ID from Dockerfile" >&2; exit 3; }
MIN_VERSION="$((MIN_ID / 10000)).$((MIN_ID / 100 % 100)).$((MIN_ID % 100))"

newest_lsphp85() {
	curl -fsSL "${REPO}/binary-$1/Packages.gz" | gunzip \
		| awk '/^Package: lsphp85$/ { p = 1 } p && /^Version:/ { print $2; p = 0 }' \
		| sort -V | tail -1
}

# "a.b.c" >= "x.y.z"
version_ge() {
	[ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -1)" = "$2" ]
}

notify() {
	command -v osascript >/dev/null 2>&1 \
		&& osascript -e "display notification \"$1\" with title \"wp-ols: lsphp85\"" || true
}

check() {
	local arch version upstream patched=1 news=0
	for arch in $ARCHES; do
		version="$(newest_lsphp85 "$arch")" || { echo "ERROR: could not read ${REPO}/binary-${arch}" >&2; return 3; }
		[ -n "$version" ] || { echo "ERROR: no lsphp85 in ${arch} index" >&2; return 3; }
		upstream="${version%%-*}"
		if version_ge "$upstream" "$MIN_VERSION"; then
			echo "${arch}: ${version} — patched (>= ${MIN_VERSION})"
		else
			patched=0
			if [ "$version" != "$KNOWN_VULNERABLE" ]; then
				news=1
				echo "${arch}: ${version} — NEW build below ${MIN_VERSION}; check for a backported fix"
			else
				echo "${arch}: ${version} — still vulnerable"
			fi
		fi
	done
	[ "$patched" = 1 ] && return 0
	[ "$news" = 1 ] && return 2
	return 1
}

while :; do
	echo ">>> $(date '+%Y-%m-%d %H:%M:%S') — lsphp85 in LiteSpeed trixie repo (need >= ${MIN_VERSION})"
	status=0; check || status=$?
	case "$status" in
		0) notify "Patched lsphp85 is available — run ./build.sh"; exit 0 ;;
		2) notify "New lsphp85 build below ${MIN_VERSION} — check for a backport"; exit 2 ;;
	esac
	[ "$WATCH" -gt 0 ] || exit "$status"
	sleep "$WATCH"
done
