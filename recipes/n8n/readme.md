# n8n

## Installation
1. Copy `docker-compose.yml`, `.env`, and `init-data.sh` to host (`init-data.sh` must be at `/var/docker/n8n/init-data.sh`, it is mounted by absolute path).
2. Fill `.env`: `TRAEFIK_HOST`, `POSTGRES_PASSWORD`, `POSTGRES_NON_ROOT_PASSWORD`, `ENCRYPTION_KEY` (generate each secret with the `openssl` command in the comment above it) and `GENERIC_TIMEZONE`.
3. Ensure host folders exist under `/var/docker/n8n/volumes` (`n8n`, `postgres`, `redis`).
4. Deploy via Portainer and wait for `postgres`, `redis`, `n8n`, and `n8n-worker` to become healthy.

Database identifiers (`POSTGRES_USER`, `POSTGRES_DB`, `POSTGRES_NON_ROOT_USER`) are no longer in `.env`: the compose defaults them to `n8nuroot`, `n8n` and `n8nu`. Existing stacks that still define them in Portainer keep working (the variables override the defaults); never change them on an initialised database.

## Upgrading from 2.x to 3.x
- Back up Postgres and `/var/docker/n8n/volumes/n8n` first. Before upgrading, run `Settings > Migration Report` on the 2.x instance and fix what it lists (removed nodes such as Function/Item Lists/Cron, Slack signing secret, etc.). Full list: <https://docs.n8n.io/changelog/v30-breaking-changes/>.
- Removed the no-op `N8N_RUNNERS_ENABLED` (task runners are always on in 2.x+, n8n flags it as safe to remove) and `links:` from the compose.
- Removed `OFFLOAD_MANUAL_EXECUTIONS_TO_WORKERS` from the compose: in queue mode manual executions now always run on workers (size worker memory accordingly).
- New defaults in 3.x (set explicitly if you rely on the old behaviour): `N8N_RUNNERS_TASK_TIMEOUT` 300 -> 60 seconds, `N8N_UNVERIFIED_PACKAGES_ENABLED` true -> false, Content Security Policy enforced (`N8N_CONTENT_SECURITY_POLICY`), Compression node limits lowered.
- `~/.n8n/binaryData` is renamed to `~/.n8n/storage` on first start (inside the existing `/var/docker/n8n/volumes/n8n` mount, nothing to do).
- Redis was bumped from 6 to 8 (RDB is forward compatible, but you cannot roll back to 6 afterwards). PostgreSQL stays on 16.

## Security
- Complete the owner account setup immediately after the first deploy (the first visitor can claim it).
- `N8N_BLOCK_ENV_ACCESS_IN_NODE=false` lets every workflow editor read all container environment variables (including `N8N_ENCRYPTION_KEY` and the database password) with `$env`. Set it to `true` if no workflow uses `$env`: check the existing workflows first, the change can break them.

## Upgrading the database image
After any PostgreSQL minor or base-image change, follow [Upgrading database images](../README.md#upgrading-database-images).
