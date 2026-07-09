# andrewshell/wp-ols

WordPress Docker image using **OpenLiteSpeed + LSPHP 8.4** under the hood, built as
a drop-in replacement for the [official `wordpress`](https://hub.docker.com/_/wordpress)
image.

## Drop-in compatibility

Everything that works against `wordpress:latest` works against `andrewshell/wp-ols`:

- Same exposed port: `80`
- Same volume: `/var/www/html`
- Same environment variables: `WORDPRESS_DB_HOST`, `WORDPRESS_DB_USER`,
  `WORDPRESS_DB_PASSWORD`, `WORDPRESS_DB_NAME`, `WORDPRESS_DB_CHARSET`,
  `WORDPRESS_DB_COLLATE`, `WORDPRESS_TABLE_PREFIX`, `WORDPRESS_DEBUG`,
  `WORDPRESS_CONFIG_EXTRA`, and all 8 `WORDPRESS_AUTH_*` / `WORDPRESS_*_SALT` keys.
- Same Docker-secret `*_FILE` variants for every `WORDPRESS_*` variable.
- Same `.htaccess` handling (OpenLiteSpeed `autoLoadHtaccess` reads the
  WordPress-generated file).
- Same reverse-proxy HTTPS detection (`HTTP_X_FORWARDED_PROTO`).

To swap an existing Apache-based WordPress container, change just one line in
your `docker-compose.yml`:

```yaml
  wordpress:
-   image: wordpress:latest
+   image: andrewshell/wp-ols:latest
```

## Quick start

A ready-to-go `docker-compose.yml` is included in this repo:

```sh
./build.sh --local         # build local image andrewshell/wp-ols:test
docker compose up
open http://localhost:8088
```

To test a published tag instead of the local build:

```sh
WP_OLS_IMAGE=andrewshell/wp-ols:latest docker compose up
```

## Why OpenLiteSpeed?

- LSAPI is significantly faster than Apache mod_php for PHP workloads.
- HTTP/2 + HTTP/3 (QUIC) built in.
- First-class integration with the LiteSpeed Cache plugin (LSCache) —
  install it from the WordPress admin the same way you would any plugin.
- Drops the `.htaccess` performance penalty of Apache while still reading
  `.htaccess` files (so all your plugins' rewrite rules keep working).

## What's different from the upstream image

| Piece | Upstream `wordpress:latest` | `andrewshell/wp-ols:latest` |
| --- | --- | --- |
| Base OS | `php:8.4-apache` (Debian) | `debian:bookworm-slim` |
| Web server | Apache 2.4 + mod_php | OpenLiteSpeed |
| PHP runtime | mod_php 8.4 | LSPHP 8.4 (LSAPI) |
| CMD | `apache2-foreground` | `ols-foreground` |
| WordPress version | 7.0.1 | 7.0.1 |
| WP SHA1 | `716e3fe4cd…` | `716e3fe4cd…` |
| PHP extensions | bcmath, exif, gd, intl, mysqli, zip, imagick | same, **plus `redis` + `igbinary`** (for Redis object caching) |

Nothing else changes. `wp-config-docker.php` and `docker-entrypoint.sh` are
forked verbatim from upstream (the entrypoint's CMD detection recognizes
`ols-foreground` in addition to `apache2*`/`php-fpm`).

## Building locally

```sh
# one-time setup
docker login
docker buildx create --name wp-ols --use --driver docker-container

# build for local arch and load into docker
./build.sh --local

# run against test compose
docker run --rm -p 8080:80 andrewshell/wp-ols:test
```

## Publishing to Docker Hub

Tags are derived from the WordPress version tracked in the `Dockerfile`
(`ENV WORDPRESS_VERSION=`), so each release pushes three tags:

- `andrewshell/wp-ols:latest`
- `andrewshell/wp-ols:<WP_VERSION>` — e.g. `7.0`
- `andrewshell/wp-ols:<WP_VERSION>-php<PHP_VERSION>` — e.g. `7.0-php8.4`

```sh
./build.sh              # multi-arch (amd64+arm64), push all three tags
```

## WP-Cron (optional)

WordPress's default "pseudo-cron" only fires when a visitor loads a page,
which can cause Site Health to warn that scheduled events (e.g.
`action_scheduler_run_queue`) are late on low-traffic sites. Same behavior
as upstream `wordpress:latest`.

This image adds an opt-in real-cron tick. Set `WORDPRESS_CRON_INTERVAL` to
the number of seconds between runs:

```yaml
  wordpress:
    image: andrewshell/wp-ols:latest
    environment:
      WORDPRESS_CRON_INTERVAL: "60"
```

When set, the container runs `php wp-cron.php` as `www-data` on that
interval alongside OpenLiteSpeed, and `DISABLE_WP_CRON` is auto-defined so
WordPress's pseudo-cron stops firing on page loads (avoids running both).
To keep pseudo-cron on anyway, add `define('DISABLE_WP_CRON', false);` to
`WORDPRESS_CONFIG_EXTRA` — an explicit define always wins.

Leave `WORDPRESS_CRON_INTERVAL` unset for full parity with
`wordpress:latest`.

> **Note:** `wp-config.php` is generated from `wp-config-docker.php` only
> on first boot (same behavior as upstream). Existing volumes won't pick up
> the auto-define — delete `wp-config.php` from the volume and restart, or
> add `define('DISABLE_WP_CRON', true);` to `WORDPRESS_CONFIG_EXTRA`
> manually.

## Caveats

- **OpenLiteSpeed WebAdmin (port 7080)** is disabled in this image. This is
  a headless application container, not an OLS admin appliance — manage the
  running image via environment variables and config volumes, not the web
  admin UI.
- **LSCache plugin** is _not_ bundled. Install it from the WordPress plugin
  directory (or via `wp plugin install litespeed-cache --activate`) for
  full-page caching.
- **HTTPS / Let's Encrypt** is not handled inside the image, same as
  upstream. Terminate TLS at a reverse proxy (Caddy, nginx, Traefik,
  Cloudflare, etc.).

## License

MIT — same as upstream `docker-library/wordpress`. This image reuses
`docker-entrypoint.sh` and `wp-config-docker.php` from that project.
