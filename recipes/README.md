# Recipes

Docker Compose stacks, ready to be deployed with Portainer. Each folder contains a `docker-compose.yml`, usually a `.env` template, and a `readme.md` with recipe-specific installation steps.

Before deploying any recipe, follow the prerequisites, the Docker Compose standard and the installation steps in the [root README](../README.MD). Portainer, Portainer Agent and Traefik must be running first.

## Core

| Recipe | Description |
| --- | --- |
| [portainer](portainer/) | Portainer, used to deploy and manage all the other stacks |
| [portainer-agent](portainer-agent/) | Portainer Edge agent, installed on each host where stacks run |
| [traefik](traefik/) | Reverse proxy with automatic HTTPS, shared by every web-exposed stack |

## Services

| Recipe | Description |
| --- | --- |
| [docker-mailserver](docker-mailserver/) | Mail server (SMTP/IMAP) |
| [harbor](harbor/) | Harbor container registry |
| [kaneo](kaneo/) | Kaneo project management, with PostgreSQL |
| [kutt](kutt/) | Kutt URL shortener |
| [mattermost](mattermost/) | Mattermost team chat, Mostlymatter build (user limit raised to millions, no message-history limit) with Google SSO through the mattermost-oidc plugin and its mobile proxy |
| [n8n](n8n/) | n8n workflow automation, with Postgres, Redis, a worker and an external task runner |
| [outline](outline/) | Outline knowledge base, with S3 storage |
| [roundcube](roundcube/) | Roundcube webmail |
| [solidtime](solidtime/) | Solidtime time tracking |
| [uptime-kuma](uptime-kuma/) | Uptime Kuma uptime monitoring |
| [vaultwarden](vaultwarden/) | Vaultwarden password manager (Bitwarden compatible) |
| [zotregistry](zotregistry/) | Zot container registry |

## Usage
1. Read the recipe's `readme.md`.
2. Create the required host directories under `/var/docker/<service>/volumes`.
3. In Portainer, create a new stack from the recipe's `docker-compose.yml`.
4. Define every environment variable listed in the recipe's `.env`.
5. Deploy the stack.

## Upgrading database images
For every recipe with a PostgreSQL database:
1. Take a dump first (`pg_dumpall` through the [borg hook](../tools/borg/readme.md#database-consistency-pre-backup-hooks) or by hand).
2. After any PostgreSQL minor or base-image change, REINDEX and refresh the collation version in **every** connectable database, because a new base image can ship a different glibc and invalidate the index ordering.

Worked examples: [Outline](outline/readme.md#upgrading-postgresql--base-image) (REINDEX loop) and [Mattermost](mattermost/readme.md#upgrading-from-111-to-121) (major upgrade with dump and restore).
