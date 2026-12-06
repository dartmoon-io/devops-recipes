# Roundcube

## Installation
1. Fill `.env`: `TRAEFIK_HOST`, `ROUNDCUBEMAIL_DEFAULT_HOST` (`ssl://<imap host>`, port 993) and `ROUNDCUBEMAIL_SMTP_SERVER` (`tls://<smtp host>`). The IMAP port is fixed to `993` in the compose (the image default is `143`); the SMTP port is the image default `587`. The `ssl://`/`tls://` prefixes select implicit TLS / STARTTLS.
2. Create host folders under `/var/docker/roundcube/volumes`.
3. Deploy stack via Portainer.
4. Verify login and outbound email from webmail.

Existing deployments: `ROUNDCUBEMAIL_DEFAULT_PORT` and `ROUNDCUBEMAIL_SMTP_PORT` are no longer read from Portainer (IMAP hardcoded `993`, SMTP uses the image default `587`); remove them from Portainer. If your servers use other ports, edit the compose (add `ROUNDCUBEMAIL_SMTP_PORT` for a non-587 SMTP port). The `des_key` needs no variable: the image generates a random one once (only when `config.inc.php` does not exist) into `volumes/config/config.inc.php` and it persists across container recreation.

## Upgrading from 1.6.2
Back up `/var/docker/roundcube/volumes` first. The image updates the application and the SQLite schema automatically on start (check the container logs for `Failed to initialize/update the database`).
Roundcube `1.7` breaking changes (<https://github.com/roundcube/roundcubemail/releases/tag/1.7.0>) that may affect custom files in `volumes/config`: PHP 8.1+, `apc` cache driver removed (use `apcu`), `contact_search_name` replaced by `contactlist_name_template`, `smtp_log` now defaults to `false`, virtualmin password driver removed. Environment variables are unchanged.
If a custom plugin/config breaks, pin `1.6.22-apache` (1.6.x LTS, security fixes only).
