# ghcr.io/andrewshell/wp-ols — WordPress on OpenLiteSpeed (drop-in replacement for wordpress:latest)
#
# Based on the upstream docker-library/wordpress Apache variant, with Apache+mod_php
# swapped for OpenLiteSpeed + LSPHP 8.5 (LSAPI). Environment variables, volume path,
# entrypoint behavior, .htaccess handling, and exposed port 80 are identical.
#
# Two images are built from this file (see build.sh):
#   --target server  → ghcr.io/andrewshell/wp-ols:latest      (drop-in for wordpress:latest)
#   --target cli     → ghcr.io/andrewshell/wp-ols:cli         (drop-in for wordpress:cli)
# Both descend from the shared "lsphp" stage, so the CLI runs WordPress on exactly
# the same PHP build, ini drop-ins and extension set as the web container.
# Upstream's wordpress:cli is stock php-alpine and differs in ways that show up
# in practice: no phpredis/igbinary (the Redis Object Cache drop-in silently
# falls back to the Predis userland client, so CLI and web read/write the object
# cache through different clients), a different gd/imagick build, and www-data at
# uid 82 instead of Debian's 33 (hence the `user: "33:33"` override it needs).

FROM debian:trixie-slim AS lsphp

# Links the ghcr.io package to its GitHub repo; inherited by both images.
LABEL org.opencontainers.image.source="https://github.com/andrewshell/wp-ols"

# OpenLiteSpeed's LSPHP installs outside the normal $PATH; surface its CLI binary here
ENV PATH="/usr/local/lsws/lsphp85/bin:${PATH}"
ENV DEBIAN_FRONTEND=noninteractive
ENV LSWS_HOME=/usr/local/lsws

# --- Base system packages --------------------------------------------------
# ghostscript + libheif plugins match the image-handling support in the upstream
# wordpress Apache image (PDF previews, AV1/HEVC image encoding).
RUN set -eux; \
	apt-get update; \
	apt-get install -y --no-install-recommends \
		ca-certificates \
		curl \
		wget \
		gnupg \
		tar \
		xz-utils \
		procps \
		tzdata \
		less \
		ghostscript \
		libheif-plugin-aomenc \
		libheif-plugin-x265 \
	; \
	rm -rf /var/lib/apt/lists/*

# --- Add LiteSpeed apt repo -----------------------------------------------
# NOTE: LiteSpeed's enable_lst_debian_repo.sh hasn't been updated for Debian
# trixie (VERSION_ID=13) yet, so we register the key and source list manually.
# The trixie dist does exist at https://rpms.litespeedtech.com/debian/dists/trixie/.
RUN set -eux; \
	wget -qO /etc/apt/trusted.gpg.d/lst_debian_repo.gpg https://rpms.litespeedtech.com/debian/lst_debian_repo.gpg; \
	wget -qO /etc/apt/trusted.gpg.d/lst_repo.gpg        https://rpms.litespeedtech.com/debian/lst_repo.gpg; \
	echo "deb https://rpms.litespeedtech.com/debian/ trixie main" > /etc/apt/sources.list.d/lst_debian_repo.list

# --- Install LSPHP 8.5 ----------------------------------------------------
# lsphp85-common bundles mbstring/xml/exif/bcmath/zip/gd; individual packages
# pinned below match the extension coverage of the upstream wordpress image:
#   bcmath, exif, gd, intl, mysqli, zip, imagick, curl, mbstring
# opcache has no package of its own: since PHP 8.5 it is compiled into PHP.
# Plus redis + igbinary for using Redis as a WordPress object cache (e.g. via
# the Redis Object Cache plugin) — not in the upstream image.
# The openlitespeed server package itself is installed in the "server" stage;
# lsphp85 does not depend on it, so the cli image carries PHP without the server.
RUN set -eux; \
	apt-get update; \
	apt-get install -y --no-install-recommends \
		lsphp85 \
		lsphp85-common \
		lsphp85-mysql \
		lsphp85-curl \
		lsphp85-intl \
		lsphp85-imagick \
		lsphp85-redis \
		lsphp85-igbinary \
	; \
	rm -rf /var/lib/apt/lists/*

# Expose LSPHP's CLI as /usr/local/bin/php so tooling (and the entrypoint's
# salt-generation awk/sha1sum pipeline) can find PHP.
RUN ln -sfT /usr/local/lsws/lsphp85/bin/php /usr/local/bin/php

# --- PHP ini drop-ins (match upstream settings) ---------------------------
# LSPHP 8.5 scans /usr/local/lsws/lsphp85/etc/php/8.5/mods-available/ for
# additional .ini files (same dir for both the LSAPI and CLI SAPIs).
# The opcache sizing drop-in is inert for the CLI SAPI (opcache.enable_cli
# defaults to 0), so both stages can share it.
COPY php/opcache-recommended.ini /usr/local/lsws/lsphp85/etc/php/8.5/mods-available/zz-opcache-recommended.ini
COPY php/error-logging.ini       /usr/local/lsws/lsphp85/etc/php/8.5/mods-available/zz-error-logging.ini
COPY php/session-upload-progress.ini /usr/local/lsws/lsphp85/etc/php/8.5/mods-available/zz-session-upload-progress.ini
RUN php --version; php -r 'echo ini_get("opcache.memory_consumption"), PHP_EOL;'

# Refuse to build on a PHP with known unauthenticated RCEs. 80512 = 8.5.12,
# the first 8.5 release fixing PHP2Shell (CVE-2026-109618 / CVE-2026-109619).
# Raise it when the next critical PHP advisory lands. A stale apt layer cache
# can hand back an old lsphp85, so rebuild with --no-cache --pull if this trips.
ARG PHP_MIN_VERSION_ID=80512
RUN set -eux; \
	php -r 'if (PHP_VERSION_ID < (int) getenv("PHP_MIN_VERSION_ID")) { fwrite(STDERR, "LSPHP " . PHP_VERSION . " is below the required minimum (PHP_VERSION_ID " . getenv("PHP_MIN_VERSION_ID") . ")\n"); exit(1); }'; \
	php -r 'echo "session.upload_progress.enabled=", var_export((bool) ini_get("session.upload_progress.enabled"), true), PHP_EOL;'


# ==========================================================================
# cli — ghcr.io/andrewshell/wp-ols:cli (drop-in for wordpress:cli, on LSPHP 8.5)
# ==========================================================================
# Forked from docker-library/wordpress cli/php8.5/alpine/Dockerfile; same
# wp-cli version, same GPG + SHA512 verification, same entrypoint contract.
FROM lsphp AS cli

# mariadb-client backs `wp db export` / `wp db import` / `wp db cli`
RUN set -eux; \
	apt-get update; \
	apt-get install -y --no-install-recommends default-mysql-client; \
	rm -rf /var/lib/apt/lists/*

# https://make.wordpress.org/cli/2018/05/31/gpg-signature-change/
# pub   rsa2048 2018-05-31 [SC]
#       63AF 7AA1 5067 C056 16FD  DD88 A3A2 E8F2 26F0 BC06
# uid           [ unknown] WP-CLI Releases <releases@wp-cli.org>
ENV WORDPRESS_CLI_GPG_KEY=63AF7AA15067C05616FDDD88A3A2E8F226F0BC06
ENV WORDPRESS_CLI_VERSION=3.0.1
ENV WORDPRESS_CLI_SHA512=1483f4d6e463633adf961044b8dee3d231e74a5b44351cc37705ae42d48314262bd8f026218347211fab8b515d270f678d9665b97359de90c050403c70b6b66d

RUN set -eux; \
	curl -o /usr/local/bin/wp.gpg -fL "https://github.com/wp-cli/wp-cli/releases/download/v${WORDPRESS_CLI_VERSION}/wp-cli-${WORDPRESS_CLI_VERSION}.phar.gpg"; \
	GNUPGHOME="$(mktemp -d)"; export GNUPGHOME; \
	gpg --batch --keyserver keyserver.ubuntu.com --recv-keys "$WORDPRESS_CLI_GPG_KEY"; \
	gpg --batch --decrypt --output /usr/local/bin/wp /usr/local/bin/wp.gpg; \
	gpgconf --kill all; \
	rm -rf "$GNUPGHOME" /usr/local/bin/wp.gpg; unset GNUPGHOME; \
	echo "${WORDPRESS_CLI_SHA512} */usr/local/bin/wp" | sha512sum -c -; \
	chmod +x /usr/local/bin/wp; \
	wp --allow-root --version

# wp-cli caches downloaded plugins/themes/core under $HOME, but www-data's home
# (/var/www) is root-owned — point it somewhere writable so `wp plugin install`
# works without a bind-mounted home.
ENV WP_CLI_CACHE_DIR=/tmp/wp-cli-cache
RUN set -eux; \
	mkdir -p /var/www/html /tmp/wp-cli-cache; \
	chown -R www-data:www-data /var/www/html; \
	chmod 1777 /tmp/wp-cli-cache

COPY docker-entrypoint-cli.sh /usr/local/bin/docker-entrypoint.sh
RUN chmod +x /usr/local/bin/docker-entrypoint.sh

VOLUME /var/www/html
WORKDIR /var/www/html

ENTRYPOINT ["docker-entrypoint.sh"]
USER www-data
CMD ["wp", "shell"]


# ==========================================================================
# server — ghcr.io/andrewshell/wp-ols:latest (default target)
# ==========================================================================
FROM lsphp AS server

# WordPress — kept in lockstep with the current docker-library/wordpress "latest" tag
ENV WORDPRESS_VERSION=7.2
ENV WORDPRESS_SHA1=c637150bf7f49be7027514ba96cc3ff5389caf40

RUN set -eux; \
	apt-get update; \
	apt-get install -y --no-install-recommends openlitespeed; \
	rm -rf /var/lib/apt/lists/*; \
	rm -rf /usr/local/lsws/Example

# --- OpenLiteSpeed config -------------------------------------------------
# Ship the main config as a template; ols-foreground renders it to
# httpd_config.conf at container start, injecting WORDPRESS_* env vars into
# the LSPHP extProcessor (OLS does not forward the container env otherwise).
COPY ols/httpd_config.conf /usr/local/lsws/conf/httpd_config.tpl
RUN mkdir -p /usr/local/lsws/conf/vhosts/wordpress
COPY ols/vhost.conf        /usr/local/lsws/conf/vhosts/wordpress/vhost.conf

# www-data exists in the Debian base image already; make LSWS runtime dirs writable by it.
RUN set -eux; \
	mkdir -p /usr/local/lsws/logs /usr/local/lsws/cachedata /usr/local/lsws/admin/tmp /tmp/lshttpd /tmp/lshttpd/swap; \
	chown -R www-data:www-data \
		/usr/local/lsws/logs \
		/usr/local/lsws/cachedata \
		/usr/local/lsws/admin/tmp \
		/usr/local/lsws/conf \
		/tmp/lshttpd

# --- WordPress install image (source of truth copied to /var/www/html on first boot) ---
WORKDIR /usr/src
RUN set -eux; \
	curl -o wordpress.tar.gz -fL "https://wordpress.org/wordpress-${WORDPRESS_VERSION}.tar.gz"; \
	echo "${WORDPRESS_SHA1} *wordpress.tar.gz" | sha1sum -c -; \
	tar -xzf wordpress.tar.gz -C /usr/src/; \
	rm wordpress.tar.gz; \
	[ ! -e /usr/src/wordpress/.htaccess ]; \
	# Same rewrite block the upstream image writes. OLS reads this via autoLoadHtaccess.
	{ \
		echo '# BEGIN WordPress'; \
		echo ''; \
		echo 'RewriteEngine On'; \
		echo 'RewriteRule .* - [E=HTTP_AUTHORIZATION:%{HTTP:Authorization}]'; \
		echo 'RewriteBase /'; \
		echo 'RewriteRule ^index\.php$ - [L]'; \
		echo 'RewriteCond %{REQUEST_FILENAME} !-f'; \
		echo 'RewriteCond %{REQUEST_FILENAME} !-d'; \
		echo 'RewriteRule . /index.php [L]'; \
		echo ''; \
		echo '# END WordPress'; \
	} > /usr/src/wordpress/.htaccess; \
	chown -R www-data:www-data /usr/src/wordpress; \
	mkdir -p /var/www/html; \
	(cd /var/www/html; \
		mkdir -p wp-content; \
		for dir in /usr/src/wordpress/wp-content/*/ cache; do \
			dir="$(basename "${dir%/}")"; \
			mkdir -p "wp-content/$dir"; \
		done; \
		chown -R www-data:www-data wp-content; \
		chmod -R 1777 wp-content)

COPY --chown=www-data:www-data wp-config-docker.php /usr/src/wordpress/
COPY docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
COPY ols-foreground       /usr/local/bin/ols-foreground
RUN set -eux; \
	chmod +x /usr/local/bin/docker-entrypoint.sh /usr/local/bin/ols-foreground; \
	ln -sfT docker-entrypoint.sh /usr/local/bin/docker-ensure-installed.sh

VOLUME /var/www/html
WORKDIR /var/www/html

EXPOSE 80

ENTRYPOINT ["docker-entrypoint.sh"]
CMD ["ols-foreground"]
