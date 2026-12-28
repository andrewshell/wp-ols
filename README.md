# andrewshell/wp-ols

WordPress Docker image using **OpenLiteSpeed + LSPHP 8.5** under the hood, built as
a drop-in replacement for the [official `wordpress`](https://hub.docker.com/_/wordpress)
image. A matching [WP-CLI image](#wp-cli-ghcrioandrewshellwp-olscli) —
`ghcr.io/andrewshell/wp-ols:cli`, built from the same Dockerfile — replaces
`wordpress:cli`.

## Drop-in compatibility

Everything that works against `wordpress:latest` works against `ghcr.io/andrewshell/wp-ols`:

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

One deliberate exception: a few paths upstream serves are denied here — see
[Security hardening](#security-hardening). `xmlrpc.php` is not among them.

To swap an existing Apache-based WordPress container, change just one line in
your `docker-compose.yml`:

```yaml
  wordpress:
-   image: wordpress:latest
+   image: ghcr.io/andrewshell/wp-ols:latest
```

## Quick start

A ready-to-go `docker-compose.yml` is included in this repo:

```sh
./build.sh --local         # builds ghcr.io/andrewshell/wp-ols:test and :cli-test
docker compose up -d
open http://localhost:8088 # WordPress install screen

# Or install from WP-CLI instead, against the same volume:
docker compose run --rm wpcli wp core install \
  --url=http://localhost:8088 --title="wp-ols test" \
  --admin_user=admin --admin_password=admin \
  --admin_email=you@example.com --skip-email

docker compose run --rm wpcli plugin list
```

To test published tags instead of the local build:

```sh
WP_OLS_IMAGE=ghcr.io/andrewshell/wp-ols:latest \
WP_OLS_CLI_IMAGE=ghcr.io/andrewshell/wp-ols:cli \
  docker compose up
```

## WP-CLI (`ghcr.io/andrewshell/wp-ols:cli`)

A companion image that runs [WP-CLI](https://wp-cli.org/) on the *same* LSPHP 8.5
build as the web container. It's a drop-in for `wordpress:cli`, and it exists
because the upstream CLI image is stock `php-alpine`:

| | `wordpress:cli-php8.5` | `ghcr.io/andrewshell/wp-ols:cli` |
| --- | --- | --- |
| PHP | php:8.5-alpine | LSPHP 8.5 — same binary as the web container |
| `redis` / `igbinary` extensions | absent | present — same as the web container |
| Redis object cache client | Predis (userland fallback) | PhpRedis — same as the web container |
| `www-data` uid | 82 (needs `user: "33:33"`) | 33 — matches, no override needed |

The upstream image isn't broken here — it runs. But without `phpredis` the
Redis Object Cache drop-in quietly falls back to Predis, so WP-CLI reaches your
object cache through a different client than your site does.

Point it at the same volume and give it the same `WORDPRESS_*` environment —
`wp-config.php` resolves those variables on every WP-CLI run, not just at
container start, so a CLI container without them falls back to the defaults and
can't reach your database:

```yaml
services:
  wp:
    image: ghcr.io/andrewshell/wp-ols:latest
    volumes:
      - wp_data:/var/www/html
    environment: &wpenv
      WORDPRESS_DB_HOST: db
      WORDPRESS_DB_USER: wordpress
      WORDPRESS_DB_PASSWORD: wordpress
      WORDPRESS_DB_NAME: wordpress

  wpcli:
    image: ghcr.io/andrewshell/wp-ols:cli
    profiles: [cli]
    volumes:
      - wp_data:/var/www/html
    environment: *wpenv
    depends_on: [db, wp]

volumes:
  wp_data:
```

```sh
docker compose run --rm wpcli plugin list
docker compose run --rm wpcli db export -
docker compose run --rm wpcli wp core update-db   # explicit "wp" works too
```

The entrypoint prepends `wp` for you when the first argument is a flag or a
valid subcommand — the same contract as `wordpress:cli`. That check bootstraps
WordPress, so on a site that isn't installed yet it can't resolve the
subcommand; write `wp` explicitly there (e.g.
`docker compose run --rm wpcli wp core install ...`).

## Why OpenLiteSpeed?

- LSAPI keeps persistent PHP worker processes instead of embedding an
  interpreter in every Apache child, which generally means lower memory per
  concurrent request than mod_php. (No benchmark of this image is published
  here — measure your own workload before treating it as a speed claim.)
- HTTP/2 support, and HTTP/3 (QUIC) available in the server. The image ships a
  single plain-HTTP listener on `:80` (see `ols/httpd_config.conf`), so using
  HTTP/3 means terminating TLS in front of it or supplying your own listener
  config — it is not on by default.
- First-class integration with the LiteSpeed Cache plugin (LSCache) —
  install it from the WordPress admin the same way you would any plugin.
- Reads `.htaccess` files (`autoLoadHtaccess 1`), so plugin-generated rewrite
  rules keep working, without Apache's per-directory `.htaccess` lookup on
  every request.

## What's different from the upstream image

| Piece | Upstream `wordpress:latest` | `ghcr.io/andrewshell/wp-ols:latest` |
| --- | --- | --- |
| Base image | `php:8.3-apache` (Debian) | `debian:trixie-slim` |
| Web server | Apache 2.4 + mod_php | OpenLiteSpeed |
| PHP runtime | mod_php 8.3 | LSPHP 8.5 (LSAPI) |
| CMD | `apache2-foreground` | `ols-foreground` |
| WordPress version | 7.2 | 7.2 |
| WP SHA1 | `c637150bf7…` | `c637150bf7…` |
| PHP extensions | bcmath, exif, gd, intl, mysqli, zip, imagick, opcache | same, **plus `redis` + `igbinary`** (for Redis object caching) |
| opcache ini | `opcache-recommended.ini` | same four settings, same values |

Three files are forked from upstream, and each diff is small enough to state
exactly:

- **`docker-entrypoint.sh`** — upstream's file plus `ols-foreground` and
  `openlitespeed` in the CMD-matching line (so the WordPress-copy and
  `wp-config.php` generation still run for this image's CMD).
- **`wp-config-docker.php`** — upstream's file plus a seven-line block that
  auto-defines `DISABLE_WP_CRON` when `WORDPRESS_CRON_INTERVAL` is set (see
  [WP-Cron](#wp-cron-optional)). With that variable unset — the default — the
  block is inert and the config behaves exactly like upstream's.
- **`docker-entrypoint-cli.sh`** (cli image) — upstream's `cli` entrypoint with
  `bash` instead of `/bin/sh`, since Debian's `sh` is dash and has no
  `set -o pipefail`. Same auto-`wp`-prefix behavior.

Everything else in the image (`ols-foreground`, the OpenLiteSpeed config
templates, the `redis`/`igbinary` extensions) is additive.

The one place this image intentionally serves *less* than upstream is the
hardening rules below.

## Security hardening

`ols/vhost.conf` denies a few paths that upstream `wordpress:latest` serves.
These live in the web server because nothing inside WordPress can close them —
by the time PHP runs, the request has already been handled.

| Path | Why |
| --- | --- |
| `wp-content/uploads/**.php`, `.phtml`, `.phar` | The standard post-upload RCE path: a plugin flaw that lets an attacker write into `uploads` otherwise becomes remote code execution. |
| `readme.html`, `license.txt` | Both name the exact WordPress release. |
| `**/*.log` | `WP_DEBUG_LOG` writes `wp-content/debug.log`, world-readable by default. |
| `**/.git/`, `.svn/`, `.hg/` | `.git/config` leaks remote URLs and credentials; `.git/` often exposes full source history. |
| `wp-config.php`, `.htaccess` | Pre-existing denies. |

Verified against a live install: the paths above return `403`, while
`wp-content/uploads/photo.jpg`, `/`, and `wp-login.php` return `200`.

**`xmlrpc.php` is deliberately left open** — Jetpack and the WordPress mobile
apps require it (a `POST` returns a normal XML-RPC response; a `GET` returns
`405`, which is WordPress's own behavior). To block it anyway, add a deny to
the `.htaccess` in your volume rather than patching the image.

There is no blanket dotfile deny on purpose: it would break
`/.well-known/acme-challenge/`, so a future move of TLS termination onto this
container would silently break certificate renewal.

### PHP2Shell (CVE-2026-109618 / CVE-2026-109619)

- The build fails if LSPHP is older than 8.5.12, the first fixed 8.5 release
  (`ARG PHP_MIN_VERSION_ID` in the `Dockerfile`). If it trips on a stale apt
  layer, rebuild with `--no-cache --pull`. `./check-lsphp.sh [--watch SECONDS]`
  reports whether LiteSpeed's repo has a build that clears it yet.
- `session.upload_progress.enabled = 0` closes one confirmed exploit path;
  WordPress doesn't use the feature.
- lsphp runs with no address-space rlimit (`memSoftLimit`/`memHardLimit 0`),
  since a hard rlimit produces the allocation failures the exploits depend on.
  Cap memory with the container's `mem_limit` instead.

Left to other layers, because they need context the image doesn't have: 2FA,
login rate limiting, audit logging and malware scanning (plugins); WAF rules,
bot filtering and TLS (your reverse proxy or CDN). Also worth adding to your
compose file, at no cost:

```yaml
    security_opt:
      - no-new-privileges:true
    cap_drop:
      - ALL
```

Note that WordPress core, plugins and themes are all owned by `www-data`, the
same user PHP runs as — so a PHP-level compromise can rewrite them. That
matches upstream, and changing it would disable admin-side plugin installs and
auto-updates.

## Building locally

```sh
# one-time setup
gh auth refresh -s write:packages
gh auth token | docker login ghcr.io -u andrewshell --password-stdin
docker buildx create --name wp-ols --use --driver docker-container

# build both images for the local arch and load them into docker
# (ghcr.io/andrewshell/wp-ols:test and ghcr.io/andrewshell/wp-ols:cli-test)
./build.sh --local

# build just one target
docker buildx build --load --target server --tag ghcr.io/andrewshell/wp-ols:test .
docker buildx build --load --target cli    --tag ghcr.io/andrewshell/wp-ols:cli-test .
```

The full stack (WordPress + MariaDB + Redis + WP-CLI) is `docker compose up`
from this repo — see [Quick start](#quick-start).

## Publishing to ghcr.io

Tags are derived from the versions tracked in the `Dockerfile`
(`ENV WORDPRESS_VERSION=` and `ENV WORDPRESS_CLI_VERSION=`), so each release
pushes six tags — three for the web image (`--target server`):

- `ghcr.io/andrewshell/wp-ols:latest`
- `ghcr.io/andrewshell/wp-ols:<WP_VERSION>` — e.g. `7.2`
- `ghcr.io/andrewshell/wp-ols:<WP_VERSION>-php<PHP_VERSION>` — e.g. `7.2-php8.5`

...and three for the WP-CLI image (`--target cli`):

- `ghcr.io/andrewshell/wp-ols:cli`
- `ghcr.io/andrewshell/wp-ols:cli-php<PHP_VERSION>` — e.g. `cli-php8.5`
- `ghcr.io/andrewshell/wp-ols:cli-<CLI_VERSION>-php<PHP_VERSION>` — e.g. `cli-3.0.1-php8.5`

```sh
./build.sh              # multi-arch (amd64+arm64), push both images
```

A new ghcr.io package starts out private. After the first push, make it public
under the package's settings on GitHub so it can be pulled without logging in.

The old `andrewshell/wp-ols` images on Docker Hub no longer receive updates.

## WP-Cron (optional)

WordPress's default "pseudo-cron" only fires when a visitor loads a page,
which can cause Site Health to warn that scheduled events (e.g.
`action_scheduler_run_queue`) are late on low-traffic sites. Same behavior
as upstream `wordpress:latest`.

This image adds an opt-in real-cron tick. Set `WORDPRESS_CRON_INTERVAL` to
the number of seconds between runs:

```yaml
  wordpress:
    image: ghcr.io/andrewshell/wp-ols:latest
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

MIT — same as upstream `docker-library/wordpress`. These images reuse
`docker-entrypoint.sh` and `wp-config-docker.php` from that project's Apache
variant, and `docker-entrypoint-cli.sh` from its `cli` variant.
