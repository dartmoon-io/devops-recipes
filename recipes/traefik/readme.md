# Traefik

## Installation
1. Create external Docker network once:

```bash
docker network create traefik
```

2. In every Cloudflare zone served by this host, turn off *Always Use HTTPS* (see [Certificates (HTTP-01 through Cloudflare)](#certificates-http-01-through-cloudflare)), then fill `.env` values:
- `LETSENCRYPT_ACME_EMAIL`
- `TRUSTED_IPS` (default is the Cloudflare IP ranges; change it if you use another CDN or none)
- `IP_WHITELIST` (optional, only used by the commented `ipallowlist` labels)

Existing deployments: certificates are now issued with the HTTP-01 challenge (the TLS challenge never worked behind the Cloudflare proxy): see [Migrating from the TLS challenge](#migrating-from-the-tls-challenge). `TRAEFIK_LOG_LEVEL` was removed (hardcoded to `INFO`); the stack now has a healthcheck based on the ping endpoint. `TRAEFIK_DASHBOARD_HOST` and `TRAEFIK_DASHBOARD_AUTH` were removed: the dashboard is no longer published on a public domain, so leftover `TRAEFIK_DASHBOARD_*` variables in the stack are ignored and can be deleted. See [Dashboard (SSH tunnel)](#dashboard-ssh-tunnel). See [Security](#security) for the socket proxy and the security headers added to the stack.

3. Deploy stack via Portainer.

4. Verify:
- HTTP redirects to HTTPS
- certificate issuance works and the origin serves a Let's Encrypt certificate, see [Certificates (HTTP-01 through Cloudflare)](#certificates-http-01-through-cloudflare)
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

## Certificates (HTTP-01 through Cloudflare)
All web domains are proxied by Cloudflare (orange cloud), possibly in different Cloudflare accounts. Cloudflare terminates TLS, so the TLS-ALPN-01 challenge (the previous `tlschallenge=true`) never reaches the origin: issuance fails and Traefik serves its self-signed default certificate (Cloudflare SSL/TLS mode "Full" accepts it and "Flexible" never uses it, so the failure goes unnoticed). The `letsencrypt` resolver therefore uses the HTTP-01 challenge on the `web` entrypoint (port 80):
- Let's Encrypt requests `http://<host>/.well-known/acme-challenge/<token>`; Cloudflare forwards plain-HTTP requests to the origin over HTTP (Full and Full (strict) use the visitor's scheme, Flexible always uses HTTP); Traefik answers the challenge with a router whose priority is higher than the `web` to `websecure` redirect.
- No API token and no DNS change: it works for zones in any Cloudflare account. The resolver name `letsencrypt` is unchanged, so no other recipe needs changes.

### Cloudflare requirements (every zone, every account)
- SSL/TLS > Edge Certificates > **Always Use HTTPS: Off**. If Cloudflare redirects the challenge to HTTPS, Let's Encrypt follows the redirect to port 443, where Traefik does not serve the challenge, and validation fails. Visitors are still redirected to HTTPS by Traefik (one extra hop, same security).
- No Page Rule, Redirect Rule or Worker that forces HTTPS or rewrites `/.well-known/acme-challenge/*`.
- Nothing that blocks automated clients on that path: "I'm Under Attack" mode, Bot Fight Mode, WAF custom rules or country blocks. Skip them for `/.well-known/acme-challenge/` if you use them.
- Port `80` stays published and allowed in UFW. If you restrict `80`/`443` to the Cloudflare ranges, DNS-only (grey cloud) hosts such as the mail hostname can no longer be validated.

### Behaviour
- Certificates and the ACME account are stored in `/var/docker/traefik/volumes/letsencrypt/acme.json` (bind mount, so it is writable although the container is `read_only`). Traefik creates it with mode `600`; keep it that way and keep it in the backups. The file is kept across redeploys, existing certificates are reused.
- One certificate per host (HTTP-01 cannot issue wildcards). Certificates last 90 days, Traefik renews them automatically starting 30 days before expiry, with the same challenge: the Cloudflare requirements above must stay in place.
- `LETSENCRYPT_ACME_EMAIL` is still required by Traefik for the ACME account registration (Let's Encrypt no longer sends expiry emails, so do not rely on it for alerts: monitor the certificate expiry instead).
- Test without hitting the production rate limits: uncomment the `caserver` staging flag in the compose, stop the stack, move `acme.json` away, deploy, check the logs, then comment the flag again and delete `acme.json` (staging certificates are not trusted).
- Need wildcards, or a host whose port 80 Let's Encrypt cannot reach? Use the DNS-01 challenge instead (`--certificatesresolvers.letsencrypt.acme.dnschallenge.provider=cloudflare` plus a `CF_DNS_API_TOKEN` with Zone:Read and DNS:Edit, see the [lego Cloudflare provider](https://go-acme.github.io/lego/dns/cloudflare/)). One token only covers zones its Cloudflare user can access, which is why it is not the default here.

### Cloudflare SSL/TLS mode
The target is `Full (strict)` for every zone (SSL/TLS > Overview): Cloudflare connects to Traefik over HTTPS and validates the Let's Encrypt certificate. HTTP-01 is not affected, because it runs on port 80.
- `Full` encrypts but does not validate the origin certificate, so it accepts Traefik's self-signed default certificate and hides issuance failures.
- `Flexible` is not supported by these recipes and is insecure: Cloudflare sends every request to the origin over plain HTTP (passwords, vault and session cookies cross the Internet unencrypted). All traffic then lands on the `web` entrypoint, whose only router is the HTTPS redirect; because Cloudflare sends `X-Forwarded-Proto: https` from a trusted IP, Traefik does not redirect and answers with its internal no-op service (HTTP `418`, empty page). HTTP-01 still works in `Flexible`, so certificates can be issued before switching.
- **Automatic SSL/TLS** (Cloudflare's default for most zones): Cloudflare probes the origin about once a month and moves the zone to the most secure mode the origin supports; the mode currently applied is shown on SSL/TLS > Overview. It never downgrades: once on `Full (strict)`, an expired origin certificate means `526` errors, not a silent fallback. With the self-signed default certificate it can reach only `Full`; with valid Let's Encrypt certificates it upgrades to `Full (strict)` by itself on a later scan, gradually (1% of the traffic first, with automatic rollback on errors).
- From `Flexible`, `Full` or Automatic: deploy the HTTP-01 resolver and verify every host with the `openssl` check below. Then either wait for Automatic SSL/TLS to upgrade, or select *Custom SSL/TLS* > `Full (strict)` to apply it immediately and stop the scans. In both cases monitor the certificate expiry (for example an Uptime Kuma HTTPS monitor with certificate expiry notification): renewals depend on the Cloudflare requirements above staying in place. Never use `Off`. Optional hardening: Authenticated Origin Pulls (Cloudflare presents a client certificate that the origin verifies).

### Migrating from the TLS challenge
Applies to existing deployments (resolver `letsencrypt` with `tlschallenge=true`).
1. Prerequisites: *Always Use HTTPS* is off and nothing blocks `/.well-known/acme-challenge/` in every zone (see above); port `80` is open. Back up `/var/docker/traefik/volumes/letsencrypt/acme.json` (for example `cp -p acme.json /root/acme.json.bak`: it holds the private keys, keep the copy private).
2. Update the stack in Portainer with the new compose (no new variable).
3. Downtime: Traefik is recreated, every site is unavailable for a few seconds.
4. Issuance: Traefik requests a certificate for every router host without a valid one (the self-signed default certificate is not stored in `acme.json`). Check `docker logs <traefik-container> 2>&1 | grep -i -E 'acme|error'`: no `unable to obtain ACME certificate` errors. A `403`/`404` or a redirect in the error points to a Cloudflare setting from the list above.
5. Verify the origin directly, bypassing Cloudflare: `openssl s_client -connect <origin-ip>:443 -servername <host> </dev/null 2>/dev/null | openssl x509 -noout -issuer -dates` must show a Let's Encrypt issuer (not `TRAEFIK DEFAULT CERT`), for every host. Then switch each zone to `Full (strict)` and check the sites load.
6. Rollback: redeploy the previous compose (TLS challenge: it fails again behind Cloudflare and the self-signed certificate is served), and set the zones back to their previous mode first if you had enabled `Full (strict)`. `acme.json` is untouched by the migration, restore the backup only if it was damaged.

## Security
- **Docker socket proxy**: Traefik is the only container exposed to the Internet, so it no longer mounts `/var/run/docker.sock` (a `:ro` mount does not limit the Docker API: with it, a Traefik compromise is root on the host). It reads the Docker API through the `socket-proxy` service, which allows only `GET` requests on containers, events, version and ping (the only endpoints Traefik's Docker provider calls; no networks or info access is needed), on an `internal` network reachable only by Traefik. It is a real reduction of the attack surface (no container creation, no exec, no bind mounts of the host), not a full isolation: `GET /containers/{id}/json` still returns the environment variables of every container, so a compromised Traefik can read the secrets of every stack.
- **Security headers**: every router on `websecure` gets the `security-headers` middleware (HSTS for one year, `X-Content-Type-Options: nosniff`) through the entrypoint. The middleware is defined in the labels of the Traefik container, which carries `traefik.docker.allownonrunning=true`: without it Traefik ignores its own labels until its healthcheck is `healthy`, and every HTTPS router fails with `middleware "security-headers@docker" does not exist`. Keep that label if you edit the compose. HSTS is sent without `includeSubDomains`/`preload`, so other subdomains of your zone that are not served by this host are not affected. Once a browser has seen HSTS for a host, it refuses plain HTTP and certificate errors for it for a year: keep certificates valid.
- **TLS**: Traefik's default TLS options (TLS 1.2 minimum) are used; no change needed. Set Cloudflare to `Full (strict)`, see [Certificates (HTTP-01 through Cloudflare)](#certificates-http-01-through-cloudflare).
- **`ipallowlist` behind Cloudflare**: by default the middleware matches the TCP source address, which is the Cloudflare edge, not the client. Add `ipstrategy.depth=1` (commented in the compose) so it uses the client IP from `X-Forwarded-For`, which Traefik accepts only from `TRUSTED_IPS`.
- **Origin exposure**: with a CDN in front, also consider allowing `80`/`443` only from the CDN ranges in UFW, so the origin cannot be reached directly (bypassing the CDN's protections). Not compatible with DNS-only hosts served by Traefik (for example the mail hostname certificate), whose HTTP-01 validation arrives directly.

### Deploying the socket proxy on an existing stack
1. Update the stack in Portainer with the new compose (it creates the `socket-proxy` container and network, and recreates Traefik: every site is unavailable while Traefik restarts, usually a few seconds; do it in a quiet window).
2. Check: `docker logs <traefik-container> 2>&1 | grep -i -E 'provider|middleware|error'` shows no Docker provider or missing-middleware errors, `curl -sI https://<any-site>` answers and contains `strict-transport-security`, and every site still loads.
3. Rollback: redeploy the previous compose (raw socket mount, no `--providers.docker.endpoint`).

## Standard labels pattern (copy/paste)
Use this pattern for every web-exposed service. Only the HTTPS router is needed: the `web` entrypoint redirects every HTTP request to HTTPS with a generated router whose priority is higher than any service router, and the backend scheme defaults to `http`.

Existing deployments: the recipes used to define a second router per service on `web` with the `https-redirect` middleware, plus `loadbalancer.server.scheme=http`. Those routers never matched (the entrypoint redirect wins) and the scheme is the default, so they were removed; updating a stack with the new compose changes nothing in its behaviour. The `https-redirect` middleware is still defined in the Traefik labels so stacks that were not updated keep resolving it; once every stack is updated, remove its two labels.

```yaml
labels:
  - "traefik.enable=true"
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
- Pinned to `traefik:v3.8.0`; the static flags used here are unchanged in v3, except the ACME challenge (HTTP-01, see above).
- The `ipwhitelist` middleware is now `ipallowlist` (optional restriction for a public dashboard router; the `IP_WHITELIST` env var name is unchanged).
- Router rules use the v3 syntax by default: `Headers`/`HeadersRegexp` are now `Header`/`HeaderRegexp`, `HostHeader` is removed (use `Host`), `PathPrefix` is no longer a regex, and `{name}` placeholders in `Path`/`PathPrefix` need `PathRegexp`. Plain `Host(...)` rules (used by all recipes) are unaffected.
- Docker provider requires Docker Engine 19.03 or later.
- The v2 setup (`--api.insecure` with port `8080` reachable on all interfaces, and `insecureSkipVerify`) is intentionally gone: `--api.insecure` is now paired with a loopback-only publish (`127.0.0.1:8080`, see [Dashboard (SSH tunnel)](#dashboard-ssh-tunnel)), and backend certificates are verified.
- Any other recipe still using `ipwhitelist` must be renamed to `ipallowlist`, or its router will fail to resolve the middleware.
