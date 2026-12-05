# Drone CI

## Installation
1. Create a GitHub OAuth app with callback URL `https://<TRAEFIK_HOST>/login`, then fill `.env`:
- `TRAEFIK_HOST`
- `DRONE_GITHUB_CLIENT_ID`, `DRONE_GITHUB_CLIENT_SECRET`
- `DRONE_RPC_SECRET` (`openssl rand -hex 16`)
- `DRONE_USER_CREATE` (`username:<github-user>,admin:true`)
- `DRONE_USER_FILTER` (comma separated GitHub users/orgs)

   Existing deployments: `DRONE_RUNNER_NAME` is now hardcoded to `drone-runner` and can be removed.
2. Create `/var/docker/drone/volumes/data`.
3. Deploy stack in Portainer.
4. Open `https://<TRAEFIK_HOST>` and complete initial authorization.

## Upgrading from 2.26.0 / runner 1.8.4
Drone `2.28.3` and runner `1.8.5` (security/dependency fixes, no config changes; the SQLite/Postgres schema migrates automatically on start). The runner now uses Docker client API 1.44, so the host needs Docker Engine 25+.

## Project status
Drone is still maintained by Harness (`harness/drone`, formerly `drone/drone`) with infrequent releases; new development goes to Gitness / Harness Open Source. Keep the pinned tags and check <https://github.com/harness/harness/releases> for updates.
