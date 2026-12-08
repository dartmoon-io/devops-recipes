# Solidtime (Time tracking)

## Installation
1. Execute commands to generate the keys

```bash
sudo docker run -it --rm solidtime/solidtime:0.23.0 php artisan self-host:generate-keys
```
This command should be executed outside portainer. Copy `APP_KEY`, `PASSPORT_PRIVATE_KEY` and `PASSPORT_PUBLIC_KEY` inside the `.env` file. By default the PEM keys are printed on a single line, wrapped in double quotes with literal `\n` sequences: paste them as printed (quotes included) in the Portainer variable editor or `.env`; do not add real line breaks.

Fill the rest of `.env`: `TRAEFIK_HOST`, `SUPER_ADMINS`, `APP_ENABLE_REGISTRATION` (see [Security](#security)), `DB_PASSWORD` (`openssl rand -hex 24`) and the `MAIL_*` settings. Everything else (app mode, database host, queue, logging, `APP_URL`) is fixed in the compose file (`x-solidtime-env`). `app`, `scheduler` and `queue` read the personal values from `stack.env`, which Portainer generates from the stack variables.

2. Create storage directories

```bash
sudo mkdir -p /var/docker/solidtime/volumes/storage/app
sudo mkdir -p /var/docker/solidtime/volumes/storage/logs
```

Then fix the permissions:

```bash
sudo chown -R 1000:1000 /var/docker/solidtime/volumes/storage
```

## Resources
- [Docs](https://docs.solidtime.io/)

## Upgrading from 0.8.0
- `DB_SSLMODE` was renamed to `DB_SSL_MODE` (0.22.0). The compose sets `DB_SSL_MODE=prefer` (the default) because the bundled PostgreSQL has no SSL; `require` would break the connection.
- `scheduler` and `queue` healthchecks now use `healthcheck` (0.9.0).
- `AUTO_DB_MIGRATE=true` is set on `app` so database migrations run on startup (0.10.0+ ships migrations). Back up PostgreSQL before upgrading.
- Since 0.19.0 only the host of `APP_URL` (and its subdomains) is accepted: `APP_URL` is derived from `TRAEFIK_HOST`, add other hostnames to `TRUSTED_HOSTS` if needed.
- PostgreSQL stays on 15 (15.20), Gotenberg is pinned to 8.40.0.

## Changes for existing deployments
- Remove the static variables from the Portainer stack: `APP_DOMAIN` (unused by solidtime, it was only needed by the upstream Traefik labels), `APP_NAME`, `VITE_APP_NAME`, `APP_ENV`, `APP_DEBUG`, `APP_URL`, `APP_FORCE_HTTPS`, `TRUSTED_PROXIES`, `LOG_CHANNEL`, `LOG_LEVEL`, `DB_CONNECTION`, `DB_HOST`, `DB_PORT`, `DB_SSL_MODE`, `QUEUE_CONNECTION`, `FILESYSTEM_DISK`, `PUBLIC_FILESYSTEM_DISK`, `GOTENBERG_URL`, `MAIL_MAILER`. The compose sets the ones it needs in `x-solidtime-env` (which overrides `stack.env`). `DB_CONNECTION`, `DB_PORT`, `FILESYSTEM_DISK`, `PUBLIC_FILESYSTEM_DISK` and `MAIL_MAILER` are no longer set by the compose because they equal the application defaults (`pgsql`, `5432`, `local`, `public`, `smtp`), and `VITE_APP_NAME` is front-end build-time only: a stale stack variable with a **different** value would now take effect, so remove them from the stack. `APP_ENV`, `APP_DEBUG` and `DB_SSL_MODE` stay in the compose as guards against stale stack variables.
- The `PGPASSWORD` variable on `database` was removed: it only affects PostgreSQL client tools, the server uses `POSTGRES_PASSWORD`.
- `APP_URL` is now `https://${TRAEFIK_HOST}`.
- `LOG_LEVEL` is now `info` (the upstream example uses `debug`, too verbose for production). Edit `x-solidtime-env` if you need `debug`.
- `DB_DATABASE` and `DB_USERNAME` default to `solidtime`; if your stack still defines them they keep working (never change them on an initialised database).
- `DB_PASSWORD` is now mandatory: the insecure `secret` fallback was removed. Keep the value your database was initialised with.
- `gotenberg` now has `restart: unless-stopped`; `app`, `scheduler` and `queue` wait for the database healthcheck.

## Security
- `TRUSTED_PROXIES` trusts any source. Only containers on the shared `traefik` network can reach the app, so the impact is limited (low), but do not publish the app ports.
- Registration is controlled by `APP_ENABLE_REGISTRATION` (<https://docs.solidtime.io/self-hosting/configuration>). The compose does not set it; add it to `.env` / the Portainer stack variables:
  - `off` (default): every sign-up is rejected with "Registration is disabled.", **including people you invited** to an organization. Only accounts created by an admin can log in (see below). Invitations work only for users who already have an account.
  - `invite-only` (recommended for teams): only an email address with an organization invitation can register; everyone else gets "Registration is only available to invited users.". The `/register` page is still shown, but sign-ups without an invitation are refused.
  - `on`: anyone can register. Do not use it on an internet-facing instance.
- Create the first (super admin) account from the command line, with the email listed in `SUPER_ADMINS`; the command prints a random password:

```bash
sudo docker exec -it <stack>-scheduler-1 php artisan admin:user:create "Firstname Lastname" "admin@yourdomain.ext" --verify-email
```

## Upgrading the database image
After any PostgreSQL minor or base-image change, follow [Upgrading database images](../README.md#upgrading-database-images).
