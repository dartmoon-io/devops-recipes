# n8n

## Installation
1. Copy `docker-compose.yml`, `.env`, and `init-data.sh` to host (`init-data.sh` must be at `/var/docker/n8n/init-data.sh`, it is mounted by absolute path).
2. Fill `.env`: `TRAEFIK_HOST`, `POSTGRES_PASSWORD`, `POSTGRES_NON_ROOT_PASSWORD`, `ENCRYPTION_KEY`, `RUNNERS_AUTH_TOKEN` (generate each secret with the `openssl` command in the comment above it) and `GENERIC_TIMEZONE` (falls back to `UTC` when empty).
3. Ensure host folders exist under `/var/docker/n8n/volumes` (`n8n`, `postgres`, `redis`).
4. Deploy via Portainer and wait for `postgres`, `redis`, `n8n`, `n8n-worker` and `n8n-runner` to become healthy (they start in that order).

Database identifiers (`POSTGRES_USER`, `POSTGRES_DB`, `POSTGRES_NON_ROOT_USER`) are no longer in `.env`: the compose defaults them to `n8nuroot`, `n8n` and `n8nu`. Existing stacks that still define them in Portainer keep working (the variables override the defaults); never change them on an initialised database.

## Upgrading from 2.x to 3.x
- Back up Postgres and `/var/docker/n8n/volumes/n8n` first. Before upgrading, run `Settings > Migration Report` on the 2.x instance and fix what it lists (removed nodes such as Function/Item Lists/Cron, Slack signing secret, etc.). Full list: <https://docs.n8n.io/changelog/v30-breaking-changes/>.
- Removed the no-op `N8N_RUNNERS_ENABLED` (task runners are always on in 2.x+, n8n flags it as safe to remove) and `links:` from the compose.
- Removed `OFFLOAD_MANUAL_EXECUTIONS_TO_WORKERS` from the compose: in queue mode manual executions now always run on workers (size worker memory accordingly).
- New defaults in 3.x (set explicitly if you rely on the old behaviour): `N8N_RUNNERS_TASK_TIMEOUT` 300 -> 60 seconds, `N8N_UNVERIFIED_PACKAGES_ENABLED` true -> false, Content Security Policy enforced (`N8N_CONTENT_SECURITY_POLICY`), Compression node limits lowered.
- `~/.n8n/binaryData` is renamed to `~/.n8n/storage` on first start (inside the existing `/var/docker/n8n/volumes/n8n` mount, nothing to do).
- Redis was bumped from 6 to 8 (RDB is forward compatible, but you cannot roll back to 6 afterwards). PostgreSQL stays on 16.

## Task runners (external mode)
Code nodes (JavaScript and Python) run in a dedicated `n8n-runner` container (`n8nio/runners`, non-root, internal network only) instead of a child process of n8n. In queue mode only the worker executes Code nodes (the main instance starts no runner or broker), so there is one runner per worker: if you add a worker, add a runner pointing to it with `N8N_RUNNERS_TASK_BROKER_URI`.
- The image tag must match the n8n version: bump `n8nio/n8n` and `n8nio/runners` together.
- The worker's task broker (port 5679) listens on all interfaces of the `n8n` network only, is never published, and requires `RUNNERS_AUTH_TOKEN` (mapped to `N8N_RUNNERS_AUTH_TOKEN`).
- The runner receives no n8n or database environment variables, only the broker URI, the token and `GENERIC_TIMEZONE`. Defaults are kept: task timeout 60 s, 10 concurrent tasks, runner idle shutdown after 15 s (the launcher restarts it on demand), JavaScript allows only `crypto` and `moment`, Python allows no imports.
- To allow more modules, extend the image as described in <https://docs.n8n.io/hosting/configuration/task-runners/> (the launcher config in the image overrides `NODE_FUNCTION_ALLOW_*` set on the container).

## Existing deployments (task runners, proxy hops, `$env`)
Reasons: internal task runners are deprecated since 3.0 and give no isolation from n8n (same user, same filesystem and environment); `$env` was open to all editors; the client IP seen by n8n was the Cloudflare edge instead of the visitor.
- Prerequisites: new required variable `RUNNERS_AUTH_TOKEN` in the Portainer stack (`openssl rand -hex 32`); stack update (pulls `n8nio/runners:3.5.4`, same version as n8n).
- Backup: Postgres and `/var/docker/n8n/volumes/n8n`.
- Steps: add `RUNNERS_AUTH_TOKEN`, replace the compose, update the stack. Expected downtime: about 1-2 minutes (n8n and worker are recreated).
- Behaviour changes: `N8N_BLOCK_ENV_ACCESS_IN_NODE` is no longer set to `false`, so n8n uses its default `true`: `$env` raises an access-denied error in expressions and Code nodes (check for `$env` first: Settings > Migration Report or search workflows; prefer credentials or workflow variables, or set `N8N_BLOCK_ENV_ACCESS_IN_NODE=false` on the worker again, which exposes the worker environment to every editor). `WEBHOOK_URL` is renamed `N8N_WEBHOOK_URL` (the old name is deprecated in 3.x; webhook URLs are unchanged, the editor base URL falls back to it). `N8N_PROXY_HOPS` is now `2` (Cloudflare and Traefik): `X-Forwarded-For` is `client, cloudflare-edge`, so with `1` n8n saw the Cloudflare address; rate limits and logged IPs now use the visitor address. Removed variables equal the 3.4.4 defaults: `DB_POSTGRESDB_PORT`, `N8N_GIT_NODE_DISABLE_BARE_REPOS`, `N8N_ENFORCE_SETTINGS_FILE_PERMISSIONS`. `QUEUE_HEALTH_CHECK_ACTIVE` stays on the worker for its healthcheck. `n8n` and `n8n-worker` now have a healthcheck (`/healthz/readiness`), and the worker waits for a healthy `n8n`.
- Verification: `n8n-runner` logs show the launcher connecting to `n8n-worker:5679`, and the startup log has no "Internal task runner mode is deprecated" warning. Run a workflow with a manual trigger and two Code nodes, one JavaScript (`return [{json:{ok:1+1}}]`) and one Python (`return [{"json": {"ok": 2}}]`), and check both succeed.
- Rollback: remove the `n8n-runner` service, `N8N_RUNNERS_AUTH_TOKEN`, `N8N_RUNNERS_BROKER_LISTEN_ADDRESS` and `N8N_RUNNERS_MODE` (internal mode is the default), update the stack. No data changes are involved.
- Workflows whose Code nodes import modules other than `crypto`/`moment` (JavaScript) or any module (Python) fail until the runner image is extended.

## Security
- Complete the owner account setup immediately after the first deploy (the first visitor can claim it).
- `$env` is blocked (n8n default `N8N_BLOCK_ENV_ACCESS_IN_NODE=true`). Setting it to `false` lets every workflow editor read all worker environment variables (including `N8N_ENCRYPTION_KEY` and the database password).
- Only the worker publishes the task broker port (5679), on the internal `n8n` network, protected by the shared token. Code node isolation is the runner container: do not mount host paths or add secrets to it.
- The Traefik trust of Cloudflare IPs is what makes `N8N_PROXY_HOPS=2` correct; if the domain is not proxied by Cloudflare, use `1`.

## Upgrading the database image
After any PostgreSQL minor or base-image change, follow [Upgrading database images](../README.md#upgrading-database-images).
