# Traefik

## Installation
1. Create external Docker network once:

```bash
docker network create traefik
```

2. Fill `.env` values:
- `LETSENCRYPT_ACME_EMAIL`
- `TRAEFIK_DASHBOARD_HOST`
- `TRAEFIK_DASHBOARD_AUTH` (required, htpasswd format: `htpasswd -nbB admin '<password>'`; in Portainer paste it as-is, do not double the `$`)
- `TRUSTED_IPS` (default is the Cloudflare IP ranges; change it if you use another CDN or none)
- `IP_WHITELIST` (optional, only used by the commented `ipallowlist` labels)

Existing deployments: `TRAEFIK_LOG_LEVEL` was removed (hardcoded to `INFO`); the stack now has a healthcheck based on the ping endpoint.

3. Deploy stack via Portainer.

4. Verify:
- HTTP redirects to HTTPS
- certificate issuance works
- dashboard is reachable only at `https://<TRAEFIK_DASHBOARD_HOST>` with auth

## Standard labels pattern (copy/paste)
Use this pattern for every web-exposed service:

```yaml
labels:
  - "traefik.enable=true"
  - "traefik.http.routers.<service>.rule=Host(`${TRAEFIK_HOST}`)"
  - "traefik.http.routers.<service>.entrypoints=web"
  - "traefik.http.routers.<service>.middlewares=https-redirect"
  - "traefik.http.routers.<service>-secure.rule=Host(`${TRAEFIK_HOST}`)"
  - "traefik.http.routers.<service>-secure.entrypoints=websecure"
  - "traefik.http.routers.<service>-secure.tls.certresolver=letsencrypt"
  - "traefik.http.services.<service>-secure.loadbalancer.server.port=<internal_port>"
```

## Sample service behind Traefik (standard)

```yaml
services:
  my-app:
    image: traefik/whoami:v1.12.0
    labels:
      - "traefik.enable=true"
      - "traefik.http.routers.my-app.rule=Host(`${TRAEFIK_HOST}`)"
      - "traefik.http.routers.my-app.entrypoints=web"
      - "traefik.http.routers.my-app.middlewares=https-redirect"
      - "traefik.http.routers.my-app-secure.rule=Host(`${TRAEFIK_HOST}`)"
      - "traefik.http.routers.my-app-secure.entrypoints=websecure"
      - "traefik.http.routers.my-app-secure.tls.certresolver=letsencrypt"
      - "traefik.http.services.my-app-secure.loadbalancer.server.port=80"
    restart: unless-stopped
    networks:
      - traefik

networks:
  traefik:
    external: true
```

See the root `README.MD` for the global Docker Compose standard.

## Upgrading from v2.9 (v3)
- Pinned to `traefik:v3.8.0`; the static flags used here are unchanged in v3.
- The `ipwhitelist` middleware is now `ipallowlist` (optional dashboard restriction; the `IP_WHITELIST` env var name is unchanged).
- Router rules use the v3 syntax by default: `Headers`/`HeadersRegexp` are now `Header`/`HeaderRegexp`, `HostHeader` is removed (use `Host`), `PathPrefix` is no longer a regex, and `{name}` placeholders in `Path`/`PathPrefix` need `PathRegexp`. Plain `Host(...)` rules (used by all recipes) are unaffected.
- Docker provider requires Docker Engine 19.03 or later.
- Any other recipe still using `ipwhitelist` must be renamed to `ipallowlist`, or its router will fail to resolve the middleware.
