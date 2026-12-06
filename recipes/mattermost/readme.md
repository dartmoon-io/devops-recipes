# Mattermost

## Installation
1. Create data folders under `/var/docker/mattermost/volumes`.
2. Fill `.env` values (`TRAEFIK_HOST`, `DATABASE_PASSWORD`, `TZ`). `DATABASE_USER` and `DATABASE_NAME` are no longer in `.env`: the compose defaults both to `mattermost`; stacks that still define them in Portainer keep working (never change them on an initialised database). `TZ` falls back to `UTC` when empty. Port `8443/udp` is published for Mattermost Calls (its default RTC port): open it in UFW if you use calls (UDP cannot go through the Cloudflare proxy; clients must reach the host directly, otherwise set the Calls plugin "ICE Host Override" to the server's public hostname or IP).
3. Deploy `docker-compose.yml` via Portainer.
4. Verify `https://<TRAEFIK_HOST>` and complete first admin setup.

## Upgrading from 11.1 to 12.1
Mattermost 12 requires PostgreSQL 15 or newer (v14 is no longer supported and is EOL), so the `postgres` image moves from `14-alpine` to `16.16-alpine`. The data directory is not compatible, so the database is migrated with a dump/restore. Do it in stages and validate after each one:

1. **Move PostgreSQL 14 to 16 while the app stays on its old pin (11.1.x).**
   1. Back up `/var/docker/mattermost/volumes/{config,data,postgres}` and stop the app (keep `postgres` running only for the dump).
   2. Dump everything with the old image: `docker exec <stack>-postgres-1 sh -c 'pg_dumpall -U "$POSTGRES_USER"' > /var/docker/mattermost/dump.sql`, then stop it.
   3. Move the old data directory aside, do not delete it: `sudo mv /var/docker/mattermost/volumes/postgres /var/docker/mattermost/volumes/postgres-14`, then create an empty `postgres` folder owned like the old one.
   4. Deploy only `postgres` with the new image and let it initialise (default user and database `mattermost`). The target container must be initialised before the restore.
   5. Restore into it: `docker exec -i <stack>-postgres-1 psql -U <user> -d postgres < /var/docker/mattermost/dump.sql`. "Already exists" errors for bootstrap objects are expected.
   6. Start the app on the old pin and check that it works. Alpine to Alpine means no collation change, so no REINDEX is needed.
2. **Upgrade the app to 11.1.2, validate, then to 12.1.1.** The 12.x schema migration is irreversible, while the dump and restore of step 1 is not: take a fresh backup before the 12.1.1 start.
3. Keep `postgres-14` until everything is verified.

Also review the v12 breaking changes (plugins must be compatible with v12, `atmos/camo` image proxy removed, Slack import API removed): <https://docs.mattermost.com/administration-guide/upgrade/important-upgrade-notes.html>.

## Versions and support
- `12.1.1` is the latest 12.1 patch. 12.1 is a feature release (support until 2027-02-15), not an ESR: the current ESR is 11.7 (until 2027-05-15). Plan a bump to the next feature release (or stay on ESR if you prefer fewer upgrades) before the support end date. Sources: <https://docs.mattermost.com/product-overview/mattermost-server-releases.html>.
- PostgreSQL 15+ is required; `16.16-alpine` is the current 16 patch. The `postgres` service runs `read_only` with `tmpfs` on `/tmp` and `/var/run/postgresql` (the data directory is the only writable volume).
- The `mattermost` image is distroless (no shell) and ships its own healthcheck (`mmctl system status --local`).
- Removed in this recipe, because the pinned version no longer uses them: `MM_SQLSETTINGS_DRIVERNAME` (PostgreSQL is the default and only driver) and `MM_BLEVESETTINGS_INDEXDIR` plus the `bleve-indexes` volume (Bleve search was retired in v11). The old `/var/docker/mattermost/volumes/bleve-indexes` folder can be deleted after the upgrade; no other action is needed and a stack redeploy restarts the container only.

## Logging
The compose sets `MM_LOGSETTINGS_CONSOLELEVEL=INFO`. Mattermost defaults to DEBUG on the console, which can grow the container logs to several GB; the variable also makes the setting read-only in the System Console. Remove it from the compose to manage the level from the System Console.

## Backup
Back up PostgreSQL with a pre-backup hook of the [borg tool](../../tools/borg/readme.md#database-consistency-pre-backup-hooks) with these values: `CONTAINER=<stack>-postgres-1`, and `pg_dumpall` run as `$POSTGRES_USER` inside the container (the hook example already does this).

## Security
`8443/udp` is only used by Mattermost Calls. Hosts using the UFW + DOCKER-USER firewall scheme block published ports by default: run `sudo ufw allow 8443/udp` to use Calls, otherwise remove the `ports:` block from the compose.
