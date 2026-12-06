# Traefik

## Installation
1. Create external Docker network once:

```bash
docker network create traefik
```

2. Fill `.env` values:
- `LETSENCRYPT_ACME_EMAIL`
- `TRUSTED_IPS` (default is the Cloudflare IP ranges; change it if you use another CDN or none)
- `IP_WHITELIST` (optional, only used by the commented `ipallowlist` labels)

Existing deployments: `TRAEFIK_LOG_LEVEL` was removed (hardcoded to `INFO`); the stack now has a healthcheck based on the ping endpoint. `TRAEFIK_DASHBOARD_HOST` and `TRAEFIK_DASHBOARD_AUTH` were removed: the dashboard is no longer published on a public domain, so leftover `TRAEFIK_DASHBOARD_*` variables in the stack are ignored and can be deleted. See [Dashboard (SSH tunnel)](#dashboard-ssh-tunnel). See [Security](#security) for the socket proxy and the security headers added to the stack.

3. Deploy stack via Portainer.

4. Verify:
- HTTP redirects to HTTPS
- certificate issuance works
- dashboard is reachable only through the SSH tunnel, see [Dashboard (SSH tunnel)](#dashboard-ssh-tunnel)

## Dashboard (SSH tunnel)
The dashboard and API are served on the internal port `8080` (`--api.insecure=true`), published only on `127.0.0.1` of the host. From your workstation:

```bash
ssh -L 8080:127.0.0.1:8080 <user>@<server>
# then open http://localhost:8080/dashboard/ on your workstation
```

Trade-off: the API has no authentication (read-only), and it is reachable from the host and from any container on the `traefik` network. Never publish port `8080` on a public interface.

### Optional public dashboard
To serve the dashboard on a public domain instead, remove `--api.insecure=true` and the `127.0.0.1:8080:8080` port, and add a router with basic auth to the labels of the Traefik container (set `TRAEFIK_DASHBOARD_HOST` and `TRAEFIK_DASHBOARD_AUTH` in `.env` and reference them in the compose):

```yaml
- traefik.http.routers.traefik-dashboard.rule=Host(`${TRAEFIK_DASHBOARD_HOST}`)
- traefik.http.routers.traefik-dashboard.entrypoints=websecure
- traefik.http.routers.traefik-dashboard.tls.certresolver=letsencrypt
- traefik.http.routers.traefik-dashboard.service=api@internal
- traefik.http.routers.traefik-dashboard.middlewares=traefik-dashboard-auth
- traefik.http.middlewares.traefik-dashboard-auth.basicauth.users=${TRAEFIK_DASHBOARD_AUTH:?TRAEFIK_DASHBOARD_AUTH is required}
```

Generate the user with `htpasswd -nbB admin '<password>'`. Warning: in a compose file written by hand every `$` of the hash must be doubled (`$$`), otherwise Compose treats it as a variable; when the hash comes from a `.env` file or from the Portainer stack variables, paste it as-is.

## Security
- **Docker socket proxy**: Traefik is the only container exposed to the Internet, so it no longer mounts `/var/run/docker.sock` (a `:ro` mount does not limit the Docker API: with it, a Traefik compromise is root on the host). It reads the Docker API through the `socket-proxy` service, which allows only `GET` requests on containers, events, version and ping, on an `internal` network reachable only by Traefik. It is a real reduction of the attack surface (no container creation, no exec, no bind mounts of the host), not a full isolation: `GET /containers/{id}/json` still returns the environment variables of every container, so a compromised Traefik can read the secrets of every stack.
- **Security headers**: every router on `websecure` gets the `security-headers` middleware (HSTS for one year, `X-Content-Type-Options: nosniff`) through the entrypoint. The middleware is defined in the labels of the Traefik container, which carries `traefik.docker.allownonrunning=true`: without it Traefik ignores its own labels until its healthcheck is `healthy`, and every HTTPS router fails with `middleware "security-headers@docker" does not exist`. Keep that label if you edit the compose. HSTS is sent without `includeSubDomains`/`preload`, so other subdomains of your zone that are not served by this host are not affected. Once a browser has seen HSTS for a host, it refuses plain HTTP and certificate errors for it for a year: keep certificates valid.
- **TLS**: Traefik's default TLS options (TLS 1.2 minimum) are used; no change needed.
- **`ipallowlist` behind Cloudflare**: by default the middleware matches the TCP source address, which is the Cloudflare edge, not the client. Add `ipstrategy.depth=1` (commented in the compose) so it uses the client IP from `X-Forwarded-For`, which Traefik accepts only from `TRUSTED_IPS`.
- **Origin exposure**: with a CDN in front, also consider allowing `80`/`443` only from the CDN ranges in UFW, so the origin cannot be reached directly (bypassing the CDN's protections).

### Deploying the socket proxy on an existing stack
1. Update the stack in Portainer with the new compose (it creates the `socket-proxy` container and network, and recreates Traefik: every site is unavailable while Traefik restarts, usually a few seconds; do it in a quiet window).
2. Check: `docker logs <traefik-container> 2>&1 | grep -i -E 'provider|middleware|error'` shows no Docker provider or missing-middleware errors, `curl -sI https://<any-site>` answers and contains `strict-transport-security`, and every site still loads.
3. Rollback: redeploy the previous compose (raw socket mount, no `--providers.docker.endpoint`).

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
- The `ipwhitelist` middleware is now `ipallowlist` (optional restriction for a public dashboard router; the `IP_WHITELIST` env var name is unchanged).
- Router rules use the v3 syntax by default: `Headers`/`HeadersRegexp` are now `Header`/`HeaderRegexp`, `HostHeader` is removed (use `Host`), `PathPrefix` is no longer a regex, and `{name}` placeholders in `Path`/`PathPrefix` need `PathRegexp`. Plain `Host(...)` rules (used by all recipes) are unaffected.
- Docker provider requires Docker Engine 19.03 or later.
- The v2 setup (`--api.insecure` with port `8080` reachable on all interfaces, and `insecureSkipVerify`) is intentionally gone: `--api.insecure` is now paired with a loopback-only publish (`127.0.0.1:8080`, see [Dashboard (SSH tunnel)](#dashboard-ssh-tunnel)), and backend certificates are verified.
- Any other recipe still using `ipwhitelist` must be renamed to `ipallowlist`, or its router will fail to resolve the middleware.
