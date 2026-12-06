# Portainer Agent (Edge)

## Installation
1. Generate Edge agent credentials in Portainer.
2. Fill `.env` (`EDGE_ID`, `EDGE_KEY`) with the values from the Portainer Edge setup. The stack refuses to start if they are empty.
   Existing deployments: `EDGE` is hardcoded to `1` in the compose and can be removed from the stack variables. `EDGE_INSECURE_POLL` is now a variable (default `1`, unchanged behaviour): see [Security](#security).
3. Deploy stack on the target host.
4. Confirm host appears as connected in Portainer.

## Security
The agent is root-equivalent on its host: it mounts the Docker socket and the whole host filesystem (`/:/host`), and it runs whatever the Portainer server sends. Whoever controls the Portainer server, or can impersonate it, controls every host running the agent.

- **`EDGE_INSECURE_POLL`**: with `1` the agent does not verify the Portainer server's TLS certificate. It is needed only when the Portainer API URL in *Settings → Edge Compute* points to the self-signed port 9443 (for example `https://host.docker.internal:9443`, reachable from this host only; it requires the UFW rule for Docker bridges described in [Firewall (UFW + Docker)](../../README.MD#firewall-ufw--docker), otherwise the connection is blocked). If the URL is the public Traefik domain (valid Let's Encrypt certificate), set `EDGE_INSECURE_POLL=0`, redeploy, and confirm the environment is still connected; rollback: set it back to `1` and redeploy. Never keep `1` with an Internet URL.
- **Why `1` is the kept default**: the recipe's setup uses the self-signed `https://host.docker.internal:9443` URL, which never leaves the host (Docker bridge only, UFW-restricted), so a man-in-the-middle would need local root. Changing the default would stop existing local agents from connecting after a redeploy, so it stays opt-out per the rule above. Portainer's own docs require `EDGE_INSECURE_POLL=1` for a self-signed server certificate (<https://docs.portainer.io/admin/environments/add/docker/edge>).
- **`/:/host`**: needed only by Portainer's host management features (browse the host filesystem from the UI). If you do not use them, remove the line to shrink what a compromised agent can touch directly. It is not a hard boundary: the Docker socket already gives root on the host.
- **Edge credentials** (`EDGE_KEY`) authenticate the agent to the server: treat them as secrets, and revoke the environment in Portainer if they leak.

## Versions
- Pinned to `2.45.4`; it must always match the Portainer server version (`recipes/portainer`). Upgrade the server first, then the agents.
