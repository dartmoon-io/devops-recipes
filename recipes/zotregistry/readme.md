# Registry

# Installation
Simply feed the `docker-compose.yml` to Portainer and define all the environment variables that you will find inside the `.env` file.

Fill `.env` (`TRAEFIK_HOST`).

Before starting the stack copy the files `config.json` and `htpasswd` inside the directory `/var/docker/zotregistry` on the host machine, then replace all `[PLACEHOLDER]` values in `config.json` (S3, admin users, GitHub OAuth) and set `externalUrl` to `https://<TRAEFIK_HOST>`. Keep the http port at `5000` (the Traefik backend port).

Note: `storage.rootDirectory` (`/tmp/zot`) is not persisted; with the S3 driver it only holds the local dedupe cache DB, and `dedupe` is `false` (the zot default is `true`), so losing it on container recreation is harmless. Keep `dedupe` `false` while `rootDirectory` is not persisted. Health: the image ships a built-in `HEALTHCHECK` (`zot healthcheck`), no compose healthcheck is needed.

The image's built-in default config enables `"compat": ["docker2s2"]` under `http`, the mounted `config.json` does not: if pushes of Docker-format (v2 schema 2) images are rejected, add it there and restart.

# Configuration
The `config.json` file is used to configure the registry. You can find more information about the configuration options [here](https://zotregistry.dev/).

# Basic Auth Authentication
Generate the htpasswd file using the following command:

```bash
htpasswd -bBn <username> <password>
```

Copy all users to the `htpasswd` file, one user per line.

# Upgrading from v2.1.1
The image is now the multi-arch `ghcr.io/project-zot/zot` (previously the arch-specific `zot-linux-amd64`), pinned to `v2.1.23`. The `config.json` keys are unchanged except that `storage.gc` (`true` is the zot default) and `storage.commit` (`false` is the default; it only applies to the local filesystem driver, not S3) were removed: no behaviour change, you can delete them from your live `config.json` or leave them. No manual steps are required. Back up the S3 bucket / `/var/docker/zotregistry` before upgrading.

# Security
- Access control: `config.json` no longer grants `read/create/update` on every repository to any authenticated user (`defaultPolicy` is now `[]`). Only the identities listed in the `policies` entry (`[RW_USER1]`, `[RW_USER2]`) get `read`, `create` and `update`; `adminPolicy` is unchanged (same identity format). Identities that are not listed cannot access any repository. Use the **htpasswd username** for local users and the **primary e-mail of the GitHub account** for GitHub OpenID users (zot identifies GitHub users by e-mail, not by username; their organisations are mapped to zot groups, so `"groups": ["<github-org>"]` in a policy grants the whole organisation). Accounts that only pull (deploy hosts, CI) need their own entry with `"actions": ["read"]`, otherwise pulls fail.
- Existing deployments: the repo does not change the live `/var/docker/zotregistry/config.json` on the host. Review it, replace the `"**"` `defaultPolicy` with an explicit `policies` list of every identity that pushes or pulls, restart the stack, and test a push and a pull with each account type. Rollback: restore the previous `config.json` and restart.
- With GitHub OpenID and no organisation restriction, any GitHub account can log in: restrict the GitHub OAuth app to your organisation.
- `storage.storageDriver.skipverify` must stay `false` (the default, kept explicit as a guard; TLS verification of the S3 endpoint). If the endpoint uses a private CA, mount the CA certificate into the container instead of disabling verification.
- `config.json` contains the S3 and OAuth secrets: keep it `chmod 600` on the host (same for `htpasswd`). Both files are mounted read-only.
- Log level is `info` (`debug` is too verbose for production).
