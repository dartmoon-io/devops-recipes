# Vaultwarden

## Installation
1. Fill `.env`:
- `TRAEFIK_HOST`
- `ADMIN_TOKEN` (optional, empty disables the admin panel; use an Argon2 PHC string from `docker run --rm -it vaultwarden/server:1.37.5 /vaultwarden hash`, pasted as-is in Portainer without doubling `$`)
- `ORG_CREATION_USERS` (optional, empty = all users, `none` = nobody)
- SMTP: `SMTP_HOST`, `SMTP_FROM`, `SMTP_USERNAME` and `SMTP_PASSWORD` are required (the stack refuses to deploy without them). `SMTP_SECURITY` (`starttls`, default; `force_tls`; `off`) and `SMTP_PORT` (default `587`; use `465` with `force_tls`, `25` with `off`) fall back to their defaults when empty.
- Without email, or with an SMTP relay that needs no login: delete the corresponding `SMTP_*` lines from the compose (all of them, or only `SMTP_USERNAME` and `SMTP_PASSWORD`). Do not leave them empty: Vaultwarden treats an empty value as set, so an empty `SMTP_HOST` enables the mail checks and the container exits with "Both `SMTP_HOST` and `SMTP_FROM` need to be set".
2. Create `/var/docker/vaultwarden/volumes/data`.
3. Deploy stack via Portainer.
4. Validate admin panel access and SMTP configuration.

## Upgrading from 1.35.0
- Pinned to `1.37.5`. Back up `/var/docker/vaultwarden/volumes/data` first; the web vault is bundled (v2026.10.1) and database migrations run automatically.
- Since 1.37, invalid config values stop startup with an error (numeric options are range-checked, an unrecognised `DATABASE_URL` is no longer ignored). The compose now gives `SMTP_PORT` and `SMTP_SECURITY` safe defaults, so stack variables left empty no longer break startup.
- SMTP variables are now required (see Installation). Prerequisite: have the values at hand; if the stack currently has an empty `SMTP_HOST`, either fill them or delete the `SMTP_*` lines from the compose before redeploying. Downtime: a container restart. Rollback: previous compose and image tag (the data directory is migrated automatically, so restore the backup to go back to an older image).
- Verify: `docker logs <container>` shows no `[ERROR]`, `/alive` returns `200`, and the admin panel SMTP test sends an email.
- Recent clients (2026.7.0+) require Vaultwarden 1.37.0+.

## Notes
- WebSocket notifications are served on the same port (`80`) as the web vault (since 1.29), so no extra Traefik router or port is needed.
- The image ships its own `HEALTHCHECK`, so the compose does not define one.
- `SIGNUPS_ALLOWED` defaults to `true`, so the compose keeps `false`; users are added through invitations (admin panel or organizations).
- `DOMAIN` is required for correct links in emails and for WebAuthn.

## Security
- When `ADMIN_TOKEN` is set, `/admin` is reachable from the internet. Use an Argon2id PHC hash (`docker run --rm -it vaultwarden/server:1.37.5 /vaultwarden hash --preset owasp`) and optionally restrict `/admin` with a higher-priority Traefik router (`PathPrefix(`/admin`)`) using an `ipallowlist` middleware.
- `INVITATIONS_ALLOWED` defaults to `true`; set it to `false` if admins should be the only ones inviting users.
