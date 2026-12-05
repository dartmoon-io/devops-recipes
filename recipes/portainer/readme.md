# Portainer

## Installation
Portainer is started on the host (not via Portainer): copy `docker-compose.yml` and `.env`, set `TRAEFIK_HOST` (e.g. `portainer.yourdomain.ext`), create `/var/docker/portainer/volumes/data`, then run `docker compose up -d`.

## Resources
- [https://www.portainer.io/blog/using-the-edge-agent-on-your-local-docker-instance](https://www.portainer.io/blog/using-the-edge-agent-on-your-local-docker-instance)

## Emergency access (SSO not working)
- `https://localhost:9443/#!/internal-auth`

## Versions
- Pinned to `2.45.4`, the latest LTS release (Portainer publishes LTS and STS tracks; LTS is the one used here).
- Keep `portainer-agent` on the same version as the server.
- Back up `/var/docker/portainer/volumes/data` before upgrading; the database is migrated automatically on first start.
- Upgrading from 2.25: first upgrade the server, then every agent to the same version.
