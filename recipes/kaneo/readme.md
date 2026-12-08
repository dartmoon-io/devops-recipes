# Kaneo (Project management)

Kaneo, open-source project management (boards, lists, Gantt): a single bundled container plus PostgreSQL 16.

Differences from the upstream example: PostgreSQL bind mount under `/var/docker/kaneo` instead of a named volume, no published port (Traefik instead of `127.0.0.1:5173`), image pinned to `2.50.0` (the upstream doc example still pins 2.28.3), `postgres:16.16-alpine` pinned instead of `16-alpine`, explicit environment in the compose instead of an `.env` file.

## Installation
1. Generate the secrets: `openssl rand -hex 32` for `AUTH_SECRET` and `openssl rand -hex 24` for `POSTGRES_PASSWORD`. Store `AUTH_SECRET` in the company password manager (needed to restore).
2. Build `TRUSTED_PROXIES`. Get the subnet of the `traefik` network:
```bash
sudo docker network inspect traefik -f '{{range .IPAM.Config}}{{.Subnet}} {{end}}'
```
The value is `127.0.0.0/8,::1/128,<traefik subnet>,<TRUSTED_IPS of the Traefik stack>`, for example:
```txt
TRUSTED_PROXIES=127.0.0.0/8,::1/128,172.18.0.0/16,173.245.48.0/20,103.21.244.0/22,...
```
`172.18.0.0/16` is an example: use your own output. Paste the full Cloudflare list from [`recipes/traefik/.env`](../traefik/.env) (or the `TRUSTED_IPS` defined in your Traefik stack). Invalid entries stop Kaneo at startup.
3. Fill the rest of `.env` (`TRAEFIK_HOST`, optional SMTP, Google and S3). Everything else (registration policy, API URL, database host) is fixed in the compose.
4. Create the data folder: `sudo mkdir -p /var/docker/kaneo/volumes/postgres` (the postgres image sets the ownership on first start).
5. DNS: proxied (orange cloud) A/AAAA record for `TRAEFIK_HOST` to the server. The certificate comes from the Traefik HTTP-01 resolver, see [Certificates (HTTP-01 through Cloudflare)](../traefik/readme.md#certificates-http-01-through-cloudflare). WebSockets (realtime updates) pass through Cloudflare and Traefik with no extra configuration.
6. Deploy via Portainer (new stack from `docker-compose.yml`, define the `.env` variables). The first start runs the database migrations: wait for both containers to be healthy (the Kaneo healthcheck has a 60 s start period).
7. Immediately open `https://<TRAEFIK_HOST>` and create the first account: it becomes the instance administrator (the first visitor can claim it, like n8n). Then invite users from the workspace: with SMTP the invitation is emailed, otherwise share the invitation link.

## Configuration
- Single hostname: the web app and the API share the origin. `/api` is proxied to the API inside the container, so Traefik routes only port 5173 (one `kaneo-secure` router) and port 1337 is never exposed. `KANEO_API_URL` is derived by the entrypoint from `KANEO_CLIENT_URL`: do not set it.
- `KANEO_CLIENT_URL` must exactly match the browser origin (scheme + host, no trailing slash): CORS, the WebSocket origin and the auth cookies depend on it. Cookies are `Secure` because the URL is https.
- These URLs are written into the web app at container start: changing `TRAEFIK_HOST` needs the container to be recreated (Portainer *Update the stack* does it when the variable changes), a plain restart keeps the old values.
- Registration: `DISABLE_REGISTRATION=true` (no public sign-up, also via SSO; invited users can join; the instance setting in the admin UI is locked) and `DISABLE_GUEST_ACCESS=true` (no anonymous guest accounts). Remove them from the compose only for a public instance.
- SMTP: enabled when `SMTP_HOST` and `SMTP_FROM` are set. With SMTP, sign-in defaults to emailed one-time codes (Kaneo default): add `DISABLE_EMAIL_OTP_SIGN_IN: "true"` to the compose to keep email + password. Without SMTP there are no password reset emails and invitations are shared as links. `SMTP_SECURE=false` with port 587 uses STARTTLS, which Kaneo requires by default (`SMTP_REQUIRE_TLS`); port 465 needs `SMTP_SECURE=true`. The admin console can send a test email.
- Google: redirect URI `https://<TRAEFIK_HOST>/api/auth/callback/google`. With registration disabled, Google sign-in works for existing and invited users only.
- Uploads (S3): without S3 Kaneo works, but users cannot attach files to tasks and comments. Browser uploads go straight to the bucket with signed URLs, so `S3_ENDPOINT` must be a public HTTPS endpoint (not a Docker hostname). Use a dedicated key limited to the bucket with GetObject/PutObject/DeleteObject, and keep the bucket private. Apply this CORS policy (replace the origin): save it as `cors.json` and apply it e.g. with `aws s3api put-bucket-cors --bucket <bucket> --cors-configuration file://cors.json`, as in the [Outline recipe](../outline/readme.md#s3-bucket).
```json
[
  {
    "AllowedHeaders": ["*"],
    "AllowedMethods": ["GET", "PUT", "HEAD"],
    "AllowedOrigins": ["https://kaneo.yourdomain.ext"],
    "ExposeHeaders": ["ETag"]
  }
]
```
The default upload limit is 10 MiB (`S3_MAX_IMAGE_UPLOAD_BYTES`, covers all attachments).
- Not configured by this recipe (available upstream, see the environment variables reference): Redis (only for several Kaneo instances), other SSO providers (GitHub, Discord, custom OIDC), Turnstile, plugins, and `NOTIFICATION_SECRET_ENCRYPTION_KEY` (needed only to store personal notification tokens; if you add it, keep it stable and back it up with `AUTH_SECRET`).

## Verification
1. `docker ps --filter name=<stack>-` shows both containers `healthy`.
2. `curl -fsS https://<TRAEFIK_HOST>/api/health` returns HTTP 200.
3. `docker logs <stack>-kaneo-1 2>&1 | grep -E 'KANEO_API_URL|WARNING|ERROR'` shows `KANEO_API_URL not set — derived from KANEO_CLIENT_URL: https://<TRAEFIK_HOST>/api` and no `WARNING: AUTH_SECRET not set`.
4. Sign in, open a board in two browsers and check that a task change appears in the other without reload (WebSockets).
5. Client IP: in the admin console, the *Sessions* of your user (or the audit log) show your public IP, not a Cloudflare or Docker address. A Cloudflare address means the CDN ranges are missing from `TRUSTED_PROXIES`; a 172.x address means the traefik subnet is missing.
6. If configured: send a test email; attach an image to a task, reload and open it.

## Security
- Only `kaneo` is on the shared `traefik` network; PostgreSQL stays on the private `kaneo` network, no ports are published and the API port 1337 is internal to the container.
- The container runs as UID 1001 (non-root, image default) with `no-new-privileges` and all capabilities dropped. These two settings are derived from the image (non-root user, unprivileged port) and were not tested on a running stack: if Kaneo does not start, remove them and report it.
- `TRUSTED_PROXIES`: Kaneo walks `X-Forwarded-For` from the right and stops at the first address it does not trust. Behind Cloudflare and Traefik the chain is `client, cloudflare-edge, traefik`, so loopback, the traefik subnet and the Cloudflare ranges are all needed to get the visitor IP (used for sign-in rate limits, session records and the audit log). Without them every visitor shares the Traefik address, and a rate limit triggered by one client blocks everyone. Trusting the whole `traefik` subnet means any container on that network could forge the header when calling Kaneo directly: low impact, only the stacks of this host are attached (same trade-off as Solidtime's `TRUSTED_PROXIES`). Kaneo upstream discourages broad shared ranges. If the `traefik` network is recreated its subnet may change: update the variable. Without a CDN, drop the Cloudflare ranges. Kaneo ignores `CF-Connecting-IP`.
- `AUTH_SECRET` signs sessions: rotating it signs everyone out. `POSTGRES_PASSWORD` is applied only when the data directory is first initialised: changing it later in Portainer breaks the connection (change it in PostgreSQL first with `ALTER USER`).
- The first account becomes the instance administrator: create it right after the first deploy.
- Outbound webhooks and integrations to private addresses are blocked by default (`KANEO_ALLOW_PRIVATE_WEBHOOK_DESTINATIONS=false`): keep it.
- The bundled nginx limits request bodies to 25 MB and already sets `X-Content-Type-Options` and `X-Frame-Options`; HSTS comes from the Traefik `security-headers` middleware.

## Backup
Back up PostgreSQL with a pre-backup hook of the [borg tool](../../tools/borg/readme.md#database-consistency-pre-backup-hooks) with these values: `CONTAINER=<stack>-postgres-1` and `DIR=/var/docker/kaneo/dumps` (`pg_dumpall` run as `$POSTGRES_USER` inside the container, as in the hook example). The dump is a consistent snapshot taken while Kaneo runs (upstream recommends stopping Kaneo only for its manual `pg_dump` procedure). The data directory `/var/docker/kaneo/volumes/postgres` is backed up too, but restore from the dump.

A complete backup (upstream: database, files and configuration) includes:
- the dump;
- the S3 bucket if uploads are enabled: the database only holds the attachment records, so enable bucket versioning or a provider backup;
- the stack configuration and secrets: `AUTH_SECRET`, `POSTGRES_PASSWORD` and the S3/SMTP/Google credentials live only in the Portainer stack variables. Keep a copy in the company password manager, together with the image tag in use.

## Restore
1. Restore `/var/docker/kaneo` from borg, see [Restore from backup](../../tools/borg/readme.md#restore-from-backup).
2. Move the restored data directory aside and recreate it empty, so PostgreSQL initialises a fresh cluster. Never delete the old directory until the restore is verified.
```bash
sudo mv /var/docker/kaneo/volumes/postgres /var/docker/kaneo/volumes/postgres.old
sudo mkdir -p /var/docker/kaneo/volumes/postgres
```
3. Recreate the stack with the same image tag and the same `AUTH_SECRET` and `POSTGRES_PASSWORD`, with the `kaneo` service temporarily commented out in Portainer (as in the Mattermost recipe): if Kaneo started against the empty database it would run the migrations and create an empty schema that conflicts with the restore. Wait for `postgres` to be healthy.
4. Load the dump ("already exists" errors for the bootstrap role and database are expected):
```bash
docker exec -i <stack>-postgres-1 sh -c 'psql -U "$POSTGRES_USER" -d postgres' < /var/docker/kaneo/dumps/dump.sql
```
5. On a copy or test host, isolate outbound email, webhooks and integrations before starting Kaneo: their credentials are inside the database (upstream advice).
6. Uncomment `kaneo`, update the stack, run the Verification checks and open existing attachments. Changes made after the dump are lost.

Test a restore every quarter, see the [borg tool](../../tools/borg/readme.md#restore-from-backup).

## Upgrading
- Read the release notes between the current and the target version ([releases](https://github.com/usekaneo/kaneo/releases)). Image tags have no `v` prefix (`2.50.0`; the git tag is `v2.50.0`).
- Take a fresh dump, readable by root only (run the borg hook by hand, or `sudo sh -c 'umask 077; mkdir -p /var/docker/kaneo/dumps; docker exec <stack>-postgres-1 sh -c "pg_dumpall -U \$POSTGRES_USER" > /var/docker/kaneo/dumps/pre-upgrade.sql'`), record the current tag, change the `image` tag in the compose and update the stack in Portainer (*Re-pull image and redeploy*). Migrations run automatically at startup: check the logs and the Verification section.
- Rollback: database migrations are not reversible. Unless the release notes state that a downgrade is supported, go back by restoring the pre-upgrade dump (see Restore) with the previous image tag; changing only the tag back is not safe. Never remove the data directory of the running stack.
- Do not change the PostgreSQL major version as part of a Kaneo upgrade (upstream examples use PostgreSQL 16). A PostgreSQL minor or base-image change follows [Upgrading database images](../README.md#upgrading-database-images) (REINDEX + refresh collation).
- Known upstream breaking changes: since 2.26.0 `AUTH_SECRET` is required (at least 32 characters), already the case in this recipe; `SMTP_IGNORE_TLS=true` is rejected (removed option).

## Troubleshooting
- Kaneo restarts with `TRUSTED_PROXIES must contain valid IP addresses or CIDR ranges`: fix the list (comma separated, IPs or CIDRs only, no hostnames).
- Login loops, `403` on sign-in or WebSocket errors: `KANEO_CLIENT_URL` origin mismatch. Open the site exactly at `https://<TRAEFIK_HOST>` and recreate the container after changing the variable.
- `password authentication failed`: `POSTGRES_PASSWORD` differs from the one the data directory was initialised with.
- Uploads fail: check the bucket CORS origin and methods, that the browser can reach `S3_ENDPOINT`, and the key permissions.
- Traefik 404 / 502: the container is not healthy yet (60 s start period) or is not attached to the `traefik` network.

## Resources
- [Docker Compose installation](https://kaneo.app/docs/core/installation/docker-compose)
- [Environment variables](https://kaneo.app/docs/core/installation/environment-variables)
- [Reverse proxy](https://kaneo.app/docs/core/reverse-proxy/nginx)
- [Backups](https://kaneo.app/docs/core/operations/backups), [Upgrades](https://kaneo.app/docs/core/operations/upgrades)
- [Source and releases](https://github.com/usekaneo/kaneo)
