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
| [drone](drone/) | Drone CI server, authenticated with GitHub OAuth |
| [harbor](harbor/) | Harbor container registry |
| [kutt](kutt/) | Kutt URL shortener |
| [mattermost](mattermost/) | Mattermost team chat |
| [n8n](n8n/) | n8n workflow automation, with Postgres, Redis and a worker |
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
