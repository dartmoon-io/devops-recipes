# Docker mailserver

## Installation
1. Point the DNS `A` record of `MAIL_HOSTNAME` to the server in Cloudflare as **DNS only (grey cloud)**: SMTP/IMAP cannot go through the Cloudflare proxy, and the `MX` record must point to this DNS-only name (never to a proxied one). Traefik validates the certificate with the HTTP-01 challenge, which here reaches the server directly: keep port `80` open to the Internet (do not restrict it to the Cloudflare ranges).
2. Fill the variables from `.env` (`MAIL_HOSTNAME`, `POSTMASTER_ADDRESS`, optional `RELAY_*`) in Portainer.
3. Create the host folders under `/var/docker/docker-mailserver/volumes` (`data`, `state`, `logs`, `config`). The Traefik stack must already be running (`/var/docker/traefik/volumes/letsencrypt/acme.json` must exist).
4. Deploy the stack. Traefik requests the certificate for `MAIL_HOSTNAME` through the small `whoami` helper service and the Traefik `letsencrypt` resolver (HTTP-01; the `acme.json` format is the same for every challenge, official approach: <https://docker-mailserver.github.io/docker-mailserver/latest/config/security/ssl/>). DMS reads it from the read-only `acme.json` mount (`SSL_TYPE=letsencrypt`, matched by the container `hostname`). The certificate is picked up a few minutes after it is issued (or restart the mailserver).
5. Execute a shell inside the container and create the first email address

```bash
setup email add <NEW ADDRESS>
```
6. Set DMARC, DKIM, SPF records

Only the settings that differ from the image defaults are set in the compose `environment:` (`SSL_TYPE=letsencrypt`). For any other option see <https://docker-mailserver.github.io/docker-mailserver/latest/config/environment/> and add it to `environment:`.

## Existing deployments
Compose no longer uses `env_file: stack.env` and the old 660-line upstream copy of `mailserver.env`: all those values equalled the image defaults except `SSL_TYPE=letsencrypt`, now set in compose. In Portainer you can reduce the variables to the new `.env` set: add `MAIL_HOSTNAME` (set it to your current FQDN, previously `OVERRIDE_HOSTNAME`/container hostname) and `POSTMASTER_ADDRESS`, and remove the others. If you had customised any other variable, re-add it under `environment:` in the compose. `RELAY_*` are optional.

Existing deployments, after the Traefik migration to HTTP-01: nothing changes in this stack. Check that `MAIL_HOSTNAME` is DNS only and verify the certificate with `openssl s_client -connect <MAIL_HOSTNAME>:993 -servername <MAIL_HOSTNAME> </dev/null 2>/dev/null | openssl x509 -noout -issuer -dates` (Let's Encrypt issuer, not expired). If it still shows an old or self-signed certificate, restart the mailserver once so it reloads `acme.json`.

## Upgrading from 15.0
Take a backup of `/var/docker/docker-mailserver/volumes` before upgrading and read the [changelog](https://github.com/docker-mailserver/docker-mailserver/blob/v17.0.0/CHANGELOG.md).

Breaking changes (v16 and v17):
- Base image is Debian 13 and Dovecot is 2.4: a custom `dovecot.cf` / LDAP overrides written for Dovecot 2.3 will not load (check `volumes/config`).
- `SA_SPAM_SUBJECT` removed (use `SPAM_SUBJECT`); `DMS_DEBUG` removed from the template (use `LOG_LEVEL`).
- `dhparams.pem` is ignored (DHE ciphers no longer offered on authenticated ports); SpamAssassin Pyzor/Razor removed.
- Rspamd uses Valkey instead of Redis: `ENABLE_RSPAMD_REDIS` is now `ENABLE_RSPAMD_VALKEY`. Existing Redis state in `volumes/state` is kept only if it came from v15 or older; otherwise Rspamd data (Bayes) must be relearned.
- `setup config dkim` (Rspamd) writes keys as `<domain>-<selector>.private`; existing `dkim_signing.conf` and keys keep working.
- `dovecot-fts-xapian` removed (use Flatcurve; indexes cannot be reused).
- LDAP: `LDAP_QUERY_FILTER_{USER,GROUP,ALIAS,DOMAIN}` renamed to `POSTFIX_{USERS,GROUPS,ALIASES,DOMAINS}_QUERY_FILTER`, no default query filters anymore.
- The compose healthcheck override was removed (the image provides one).

## Security
- Firewall (UFW + DOCKER-USER, rules match the container port): allow the published ports explicitly: `sudo ufw allow 25/tcp`, `465/tcp`, `587/tcp`, `993/tcp` and `143/tcp` (only if kept). Port `143` (STARTTLS IMAP) can be removed from `ports:` if no client uses it (Roundcube uses 993).
- Brute force protection: DMS fail2ban (`ENABLE_FAIL2BAN=1` plus `cap_add: NET_ADMIN`, see the commented block in the compose) is available but not enabled. Trade-off: it needs an extra capability on the container and, behind Docker NAT, it must see real client IPs.
- The container reads Traefik's whole `acme.json`, which holds the private keys of all certificates (official DMS approach). To limit the blast radius consider dumping only the mail certificate (for example with `traefik-certs-dumper`) and mounting that instead.
