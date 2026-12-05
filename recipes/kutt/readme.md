# Kutt

## Installation
1. Fill `.env` with domain, site name, JWT secret, DB password, and SMTP values (`MAIL_PORT=587` + `MAIL_SECURE=false` for STARTTLS, or `465` + `true` for implicit TLS).
2. Create host folders for Kutt and MariaDB under `/var/docker/kutt/volumes`.
3. Deploy via Portainer.
4. Verify HTTPS access and mail delivery for auth flows.

Existing deployments: `DEFAULT_DOMAIN`, `LINK_LENGTH` and `LINK_CUSTOM_ALPHABET` are no longer variables (the domain is taken from `TRAEFIK_HOST`; link settings are fixed in the compose, edit it to change them); remove them from Portainer. If you used `MAIL_PORT=587` with `MAIL_SECURE=true`, set `MAIL_SECURE=false`. MariaDB now uses `MARIADB_RANDOM_ROOT_PASSWORD`, which only applies when the data directory is initialised; an existing database keeps the root password it already has (the former `DB_PASSWORD`). The app uses the dedicated `kutt` user.

## Upgrading from v3.2.3
- No required config changes (v3.2.4-v3.2.6 add optional OIDC settings and security fixes).
- MariaDB is pinned to `10.11.20` (the 10.11 LTS that `mariadb:10` resolved to), so the existing data directory stays compatible. Redis was bumped to 8.12.1 (it holds no persistent data here).
