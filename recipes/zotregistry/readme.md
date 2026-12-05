# Registry

# Installation
Simply feed the `docker-compose.yml` to Portainer and define all the environment variables that you will find inside the `.env` file.

Fill `.env` (`TRAEFIK_HOST`).

Before starting the stack copy the files `config.json` and `htpasswd` inside the directory `/var/docker/zotregistry` on the host machine, then replace all `[PLACEHOLDER]` values in `config.json` (S3, admin users, GitHub OAuth) and set `externalUrl` to `https://<TRAEFIK_HOST>`. Keep the http port at `5000` (the Traefik backend port).

Note: `storage.rootDirectory` (`/tmp/zot`) is not persisted; with the S3 driver it only holds the local cache DB.

# Configuration
The `config.json` file is used to configure the registry. You can find more information about the configuration options [here](https://zotregistry.dev/).

# Basic Auth Authentication
Generate the htpasswd file using the following command:

```bash
htpasswd -bBn <username> <password>
```

Copy all users to the `htpasswd` file, one user per line.

# Upgrading from v2.1.1
The image is now the multi-arch `ghcr.io/project-zot/zot` (previously the arch-specific `zot-linux-amd64`), pinned to `v2.1.23`. The `config.json` keys are unchanged, no manual steps are required. Back up the S3 bucket / `/var/docker/zotregistry` before upgrading.
