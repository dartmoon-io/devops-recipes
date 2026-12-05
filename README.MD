# Dartmoon Devops Recipes
This is a collection of recipes we use. We'll keep this repo updated, so stay tuned for more!

We love to use [Portainer](https://www.portainer.io/) to maintain our selfhost software inside our cluster nodes. Here is a collection of Docker compose stacks, ready to be deployed! If you want to use them remember to secure your nodes (and define a good backup policy)!

Enjoy!

## Repository structure
- [`recipes/`](recipes/): Docker Compose stacks, one per folder, deployed with Portainer.
- [`tools/`](tools/): host scripts (backups, disk quotas, VPN) that run outside Portainer.

## Important
Do not run Docker or public services as root. Always create a dedicated user where possible.

```bash
sudo adduser ubuntu
sudo usermod -aG sudo ubuntu
```

## Prerequisites
- Install Docker: <https://docs.docker.com/engine/install/ubuntu/>
- Store persistent data under `/var/docker/<service>/volumes/` to simplify backups.
- Use named Docker volumes only for data that can be recreated (for example cache).
- Enable UFW:

```bash
sudo apt-get update
sudo apt-get install -y ufw
sudo ufw allow OpenSSH
sudo ufw enable
```

- Put Docker behind UFW by appending this block to `/etc/ufw/after.rules`:

```txt
# Put Docker behind UFW
*filter
:DOCKER-USER - [0:0]
:ufw-user-input - [0:0]

-A DOCKER-USER -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
-A DOCKER-USER -m conntrack --ctstate INVALID -j DROP
-A DOCKER-USER -i eth0 -j ufw-user-input
-A DOCKER-USER -i eth0 -j DROP
COMMIT
```

Then reload UFW:

```bash
sudo ufw reload
```

## Docker Compose standard (mandatory)
Use this standard for every `docker-compose.yml` in `recipes/`.
Apply these rules to all recipes in `recipes/`.

### Global rules
- Do not use `version:`.
- Keep section order: `services` → `networks` → `volumes`.
- Use `restart: unless-stopped` by default.
- Keep names clean and consistent (service name must match product name).

### Service field order
Inside each service, keep this order when applicable:
1. `image`
2. `container_name` (only when needed)
3. `env_file` / `environment`
4. `volumes`
5. `ports`
6. `labels`
7. `depends_on`
8. `healthcheck`
9. `restart`
10. `networks`

### Traefik exposure pattern
For web-exposed services:
- Always set `traefik.enable=true`.
- Always define both routers:
  - `<service>` on `web` + `https-redirect`
  - `<service>-secure` on `websecure` + TLS certresolver
- Always define backend port:
  - `traefik.http.services.<service>-secure.loadbalancer.server.port=<internal_port>`
- Attach service to external `traefik` network.

Use the Traefik templates in:
- `recipes/traefik/readme.md`

### `.env` rules
The recipe `.env` is the template of the variables to define in Portainer.
- Keep only values the operator must personalize: domains (`TRAEFIK_HOST`), secrets, external endpoints/credentials (SMTP, S3, OAuth) and deployment-specific choices (timezone, admin emails).
- Static values (internal hosts/ports, app mode, log level, feature flags, values derived from `TRAEFIK_HOST`) are hardcoded in `docker-compose.yml`.
- Internal DB names/users are set in the compose as `${VAR:-default}`, so existing stacks that still define them keep working.
- Placeholders: `<service>.yourdomain.ext` for domains; secrets are left empty with a comment explaining how to generate them.
- Comments go on their own line (no inline `KEY=value # comment`); avoid quotes unless required.
- Do not use relative bind mounts (`./file`): Portainer web-editor stacks cannot resolve them. Use absolute paths under `/var/docker/<service>/`.

## Installation
### Install Portainer
1. Copy `recipes/portainer/docker-compose.yml` and `.env` to the host.
2. Fill `.env` with the domain for this Portainer instance (for example `portainer.yourdomain.io`).
3. Create the Traefik network (required by multiple stacks):

```bash
docker network create traefik
```

4. Start Portainer:

```bash
docker compose up -d
```

### Install Portainer Agent (where stacks run)
1. Follow: <https://www.portainer.io/blog/using-the-edge-agent-on-your-local-docker-instance>
2. Copy `recipes/portainer-agent/docker-compose.yml` and `.env` to the target host.
3. Fill `.env` using values from Portainer Edge setup.
4. Start the agent:

```bash
docker compose up -d
```

### Launch Traefik stack
1. Open Portainer at `https://localhost:9443/#!/internal-auth`.
2. Create a new stack and paste `recipes/traefik/docker-compose.yml`.
3. Fill all environment variables from `recipes/traefik/.env`.
4. Deploy the stack.

## Usage
Each folder in `recipes/` contains `docker-compose.yml` and usually a `.env` template.
- Use the compose file in Portainer stack deployment.
- Define all required environment variables.
- Create required host directories under `/var/docker/<service>/volumes` before deployment.

## Resources
- <https://github.com/DoTheEvo/selfhosted-apps-docker/>

## License

This project is licensed under the MIT License - see the LICENSE.md file for details
