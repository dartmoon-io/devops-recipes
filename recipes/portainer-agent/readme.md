# Portainer Agent (Edge)

## Installation
1. Generate Edge agent credentials in Portainer.
2. Fill `.env` (`EDGE_ID`, `EDGE_KEY`) with the values from the Portainer Edge setup.
   Existing deployments: `EDGE` and `EDGE_INSECURE_POLL` are now hardcoded to `1` in the compose and can be removed from the stack variables.
3. Deploy stack on the target host.
4. Confirm host appears as connected in Portainer.

## Versions
- Pinned to `2.45.4`; it must always match the Portainer server version (`recipes/portainer`). Upgrade the server first, then the agents.
