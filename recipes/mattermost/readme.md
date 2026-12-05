# Mattermost

## Installation
1. Create data folders under `/var/docker/mattermost/volumes`.
2. Fill `.env` values (`TRAEFIK_HOST`, `DATABASE_PASSWORD`, `TZ`). `DATABASE_USER` and `DATABASE_NAME` are no longer in `.env`: the compose defaults both to `mattermost`; stacks that still define them in Portainer keep working (never change them on an initialised database). Port `8443/udp` is published for Mattermost Calls (its default port): open it in UFW if you use calls.
3. Deploy `docker-compose.yml` via Portainer.
4. Verify `https://<TRAEFIK_HOST>` and complete first admin setup.

## Upgrading from 11.1 to 12.1
Mattermost 12 requires PostgreSQL 15 or newer (v14 is no longer supported and is EOL), so the `postgres` image moves from `14-alpine` to `16.16-alpine`. The data directory is not compatible, so migrate with a dump/restore **before** deploying the new stack:

1. Back up `/var/docker/mattermost/volumes/{config,data,postgres}` and stop the stack (keep `postgres` running only for the dump).
2. Dump with the old image: `docker exec <postgres-container> pg_dump -U <DATABASE_USER> -d <DATABASE_NAME> --no-owner > /var/docker/mattermost/dump.sql`, then stop it.
3. Move the old data aside: `sudo mv /var/docker/mattermost/volumes/postgres /var/docker/mattermost/volumes/postgres-14`, then create an empty `postgres` folder owned like the old one.
4. Deploy only `postgres` with the new image (`DATABASE_USER`/`DATABASE_PASSWORD`/`DATABASE_NAME`, default `mattermost`, initialise it), then restore: `docker exec -i <postgres-container> psql -U <DATABASE_USER> -d <DATABASE_NAME> < /var/docker/mattermost/dump.sql`.
5. Deploy the full stack. Mattermost 12 runs the schema migrations on first start.

Also review the v12 breaking changes (plugins must be compatible with v12, `atmos/camo` image proxy removed, Slack import API removed): <https://docs.mattermost.com/administration-guide/upgrade/important-upgrade-notes.html>. Keep `postgres-14` until everything is verified.

## Security
`8443/udp` is only used by Mattermost Calls. Hosts using the UFW + DOCKER-USER firewall scheme block published ports by default: run `sudo ufw allow 8443/udp` to use Calls, otherwise remove the `ports:` block from the compose.
