# Uptime Kuma

## Installation
1. Fill `.env` (`TRAEFIK_HOST`, e.g. `uptime-kuma.yourdomain.ext`).
2. Create `/var/docker/uptime-kuma/volumes/data`.
3. Deploy stack via Portainer.
4. Complete first-user setup at `https://<TRAEFIK_HOST>`.

## Upgrading from 2.0.2
- Pinned to `2.5.13` (latest stable 2.x; 3.0 is still beta). Back up `/var/docker/uptime-kuma/volumes/data` first.
- Since 2.3.0, status page sorting was removed. On Raspberry Pi-class hosts with SQLite locking issues, set `UPTIME_KUMA_SQLITE_SINGLE_CONNECTION=true`.

## Security
Create the admin account immediately after the deploy: until then the first visitor can claim it.
