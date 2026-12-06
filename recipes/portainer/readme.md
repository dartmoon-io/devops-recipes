# Portainer

## Installation
Portainer is started on the host (not via Portainer): copy `docker-compose.yml` and `.env`, set `TRAEFIK_HOST` (e.g. `portainer.yourdomain.ext`), create `/var/docker/portainer/volumes/data`, then run `docker compose up -d`.

Create the administrator account right after the first start: until then, anyone who reaches the UI can claim it (Portainer also closes the setup page after a few minutes; restart the container to reopen it).

## Resources
- [https://www.portainer.io/blog/using-the-edge-agent-on-your-local-docker-instance](https://www.portainer.io/blog/using-the-edge-agent-on-your-local-docker-instance)
- [Portainer behind Traefik (official)](https://docs.portainer.io/advanced/reverse-proxy/traefik)

## Emergency access (SSO not working)
- `https://localhost:9443/#!/internal-auth`
- From your workstation, through SSH (port 9443 is not reachable from the Internet, see [Security](#security)):

```bash
ssh -L 9443:localhost:9443 ubuntu@<server>
# then open https://localhost:9443/#!/internal-auth on your workstation
```

## Security
Portainer mounts the Docker socket: a Portainer administrator, or anyone who takes over the UI, is root on this host and on every host running an agent. Protect it accordingly.

- **Published ports `8000` (Edge tunnel) and `9443` (UI, self-signed certificate)** are published on all interfaces because the local Edge agent reaches them through `host.docker.internal`. They must NOT be reachable from the Internet: the firewall in the root README drops them as long as you never open them to the world. The local agent connects from a Docker bridge network, which UFW's default deny blocks, so allow only the Docker bridge range before the first stack deployment (without this rule, stack deployments through the agent stall; adjust the range if `default-address-pools` is customised; see [Firewall (UFW + Docker)](../../README.MD#firewall-ufw--docker)):

  ```bash
  sudo ufw allow from 172.16.0.0/12 to any port 8000,9443 proto tcp comment 'Portainer: local agent (Docker bridges only)'
  ```

  Port `8000` is the Edge tunnel (reverse tunnel for Edge agents in standard mode: it is opened on demand for console, logs and browsing); the local Edge agent reaches it as `host.docker.internal:8000` (set the tunnel server address in *Settings → Edge Compute*). It is not needed by agents in async mode or for the web UI. Keep it published while the local agent uses it. Source: <https://docs.portainer.io/admin/environments/add/docker/edge>.

  Use the Traefik domain (or the SSH tunnel above) instead of the published ports. Exception: Edge agents on *other* hosts that use the tunnel need `8000` from their IP only (`sudo ufw allow from <agent-ip> to any port 8000 proto tcp`). Verify from an external machine: `nc -vz <server-ip> 9443` and `nc -vz <server-ip> 8000` must time out.
- **Restrict the UI to known IPs** when possible: uncomment the `ipallowlist` labels here and define the `ipallowlist` middleware in `recipes/traefik` (behind Cloudflare also set `ipstrategy.depth`).
- **Enable 2FA / SSO** for every Portainer user and keep the number of administrators minimal; use the `internal-auth` page only for emergencies.
- **Traefik backend**: the Traefik labels send traffic to the internal port `9000` over plain HTTP on the private `traefik` network, which is never published. Traefik verifies backend certificates by default and Portainer's port `9443` certificate is self-signed, so pointing the labels at `9443` over HTTPS returns `502`. Port `9443` is used only for the SSH tunnel and the local agent; do not disable certificate verification globally.

## Mounts
- `/var/run/docker.sock`: required to manage the local Docker engine.
- `/var/docker:/var/docker`: only needed for Git stacks that use *relative path volumes* (Business Edition feature, the repository is cloned under the path you give); stacks created from the web editor do not use it. Remove the line if you do not use that feature (Portainer is recreated, no data impact). Source: <https://docs.portainer.io/advanced/relative-paths>.

## Backup
- Everything (users, settings, stacks, Edge keys) is in `/var/docker/portainer/volumes/data`, covered by the Borg backup (`tools/borg`). It contains secrets (stack variables, registry credentials): keep the Borg repository encrypted.
- Portainer can also produce an encrypted backup from *Settings → Backup Portainer*: take one before every upgrade.

## Versions
- Pinned to `2.45.4`, the latest LTS release (Portainer publishes LTS and STS tracks; LTS is the one used here).
- Keep `portainer-agent` on the same version as the server.
- Back up `/var/docker/portainer/volumes/data` before upgrading; the database is migrated automatically on first start.
- Upgrading from 2.25: first upgrade the server, then every agent to the same version.
- Rollback: stop the container, restore the data directory from the pre-upgrade backup, set the previous image tag, `docker compose up -d` (a migrated database cannot be opened by an older version).
