# Tools

Shell scripts and setup guides that run directly on the host, outside Portainer. Each folder contains the script and a `readme.md` with installation and usage steps.

| Tool | Script | Description |
| --- | --- | --- |
| [borg](borg/) | `backup.sh` | Scheduled Borg backups of Docker data directories and volumes, with restore steps |
| [runcloud](runcloud/) | `hosting.sh` | Per-user disk quota management (ext4 quotas) for servers managed with RunCloud |
| [wiregard](wiregard/) | `wg-clients.sh` | WireGuard VPN server setup and client management |

These tools change host configuration and most steps need root: read each tool's `readme.md` before using it.
