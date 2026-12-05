# Vaultwarden

## Installation
1. Fill `.env`:
- `TRAEFIK_HOST`
- `ADMIN_TOKEN` (optional, empty disables the admin panel; use an Argon2 PHC string from `docker run --rm -it vaultwarden/server:1.37.5 /vaultwarden hash`, pasted as-is in Portainer without doubling `$`)
- `ORG_CREATION_USERS` (optional, empty = all users, `none` = nobody)
- SMTP (optional): `SMTP_HOST` empty disables email; otherwise set `SMTP_FROM`, `SMTP_PORT` (default `587`), `SMTP_SECURITY` (`starttls`, `force_tls` or `off`), `SMTP_USERNAME`, `SMTP_PASSWORD`. `SMTP_PORT` and `SMTP_SECURITY` must never be empty.
2. Create `/var/docker/vaultwarden/volumes/data`.
3. Deploy stack via Portainer.
4. Validate admin panel access and SMTP configuration.

## Upgrading from 1.35.0
- Pinned to `1.37.5`. Back up `/var/docker/vaultwarden/volumes/data` first; the web vault is bundled (v2026.10.1) and database migrations run automatically.
- Since 1.37, invalid config values stop startup with an error (numeric options are range-checked, an unrecognised `DATABASE_URL` is no longer ignored). Make sure empty or malformed values (for example `SMTP_PORT`) are valid or the variable is removed.
- Recent clients (2026.7.0+) require Vaultwarden 1.37.0+.

## Security
- When `ADMIN_TOKEN` is set, `/admin` is reachable from the internet. Use an Argon2id PHC hash (`docker run --rm -it vaultwarden/server:1.37.5 /vaultwarden hash --preset owasp`) and optionally restrict `/admin` with a higher-priority Traefik router (`PathPrefix(`/admin`)`) using an `ipallowlist` middleware.
- `INVITATIONS_ALLOWED` defaults to `true`; set it to `false` if admins should be the only ones inviting users.
