# Kutt

## Installation
1. Fill `.env` with domain, site name, JWT secret, DB password, and SMTP values (`MAIL_PORT=587` + `MAIL_SECURE=false` for STARTTLS, or `465` + `true` for implicit TLS).
2. Create host folders for Kutt and MariaDB under `/var/docker/kutt/volumes`.
3. Deploy via Portainer.
4. Verify HTTPS access and mail delivery for auth flows.

Existing deployments: `DEFAULT_DOMAIN` is optional and defaults to `TRAEFIK_HOST`; set it only if the short-link domain differs from the admin host, otherwise remove it from Portainer. `LINK_LENGTH` and `LINK_CUSTOM_ALPHABET` are no longer variables: they are fixed in the compose, and changing them alters the format of new links (remove them from Portainer). If you used `MAIL_PORT=587` with `MAIL_SECURE=true`, set `MAIL_SECURE=false`. MariaDB now uses `MARIADB_RANDOM_ROOT_PASSWORD`, which only applies when the data directory is initialised; an existing database keeps the root password it already has (the former `DB_PASSWORD`). The app uses the dedicated `kutt` user.

Existing deployments (config cleanup): the compose no longer sets values equal to Kutt's defaults at `v3.2.6` (`PORT`, `LINK_LENGTH`, `LINK_CUSTOM_ALPHABET`, `TRUST_PROXY`, `DISALLOW_REGISTRATION`, `DISALLOW_ANONYMOUS_LINKS`, `DB_SSL`, `DB_POOL_*`, `REDIS_PORT`, `REDIS_DB`), so behaviour is unchanged; re-check them when bumping the Kutt version (registration and anonymous links are disabled by default). `MAIL_HOST` is now required (empty it made Kutt try `localhost`, so mail never worked) and `MAIL_PORT`/`MAIL_SECURE` fall back to `587`/`false` when empty (an empty value makes Kutt refuse to start). `mariadb` and `redis` now have healthchecks and Kutt waits for them (`service_healthy`): the first start after the change can take a few seconds longer, no data change; rollback = previous compose.

## Extra domains
To serve the short links on another domain, point its DNS to the host, set `DEFAULT_DOMAIN` if it is the main short-link domain, and extend the Traefik router rule in the compose (`kutt-secure` router) with ``Host(`${TRAEFIK_HOST}`) || Host(`short.yourdomain.ext`)``.

## Upgrading from v3.2.3
- No required config changes (v3.2.4-v3.2.6 add optional OIDC settings and security fixes).
- MariaDB is pinned to `10.11.20` (the 10.11 LTS that `mariadb:10` resolved to), so the existing data directory stays compatible. Redis was bumped to 8.12.1 (it holds no persistent data here).
