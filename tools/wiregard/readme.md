# WireGuard

## Installation
1. Install WireGuard following Pi-hole guidance:
   <https://docs.pi-hole.net/guides/vpn/wireguard/server/>

2. Install UFW:

```bash
sudo apt install -y ufw
```

3. Allow WireGuard and SSH through the firewall:

```bash
sudo ufw allow 47111/udp
sudo ufw allow OpenSSH
```

4. Enable the firewall:

```bash
sudo ufw enable
```

5. Use `wg-clients.sh` (included in this folder) to create and manage clients automatically.

## Client management script
Copy the script to your server and make it executable:

```bash
sudo cp wg-clients.sh /usr/local/sbin/wg-clients.sh
sudo chmod +x /usr/local/sbin/wg-clients.sh
```

Usage:

```bash
sudo /usr/local/sbin/wg-clients.sh add <client_name>
sudo /usr/local/sbin/wg-clients.sh remove <client_name>
sudo /usr/local/sbin/wg-clients.sh list
```

Notes:

- Before the first `add`, set `SERVER_PUBLIC_IP` (and check `DNS_SERVER`, `ALLOWED_IPS`) at the top of the script; `add` refuses to run while it is still the placeholder.
- `CLIENT_DIR` and `CLIENT_OWNER` (defaults `/home/raspberry` and `raspberry`) are where a copy of the client `.conf` is delivered after a successful `add`: set them to an existing directory and user, otherwise `add` fails at that last step (the peer is already live, the client files are in `/etc/wireguard`).
- Client names must match `^[A-Za-z0-9_-]{1,32}$` (`wg0`, `server`, `backups` are reserved).
- Peer changes are validated (`wg-quick strip`) and applied live with `wg syncconf`, so existing sessions are not dropped. If validation fails, `wg0.conf` is restored from the backup in `/etc/wireguard/backups`. The interface is restarted only if it is down.
- The script must run as root; mutating commands are serialized with a lock (`/run/lock/wg-clients.lock`).
- **The server keeps each client's private key**, in `/etc/wireguard/<name>.key` and inside `/etc/wireguard/<name>.conf` (`PrivateKey =`), both mode 0600, plus the copy in the client directory. After handing the `.conf` to the client, delete `/etc/wireguard/<name>.key`, `/etc/wireguard/<name>.conf` and the copy: the server only needs the public key and preshared key already in `wg0.conf`. `remove` deletes all of them.
- `wg syncconf` does not add routes: this works as long as the server `Address` in `wg0.conf` covers the client subnet (for example `/24`), not a `/32`.

## Firewall notes

- Only the WireGuard UDP port (`47111/udp`) must be allowed from the Internet.
- To route VPN clients to other networks the host needs `net.ipv4.ip_forward=1` (already enabled by Docker on Docker hosts) plus UFW route rules, for example `sudo ufw route allow in on wg0 out on <ext_if>`. Prefer these over raw iptables `PostUp`/`PostDown` rules, which bypass UFW.
- Ports published by Docker containers bypass plain UFW rules (Docker writes its own iptables rules) unless the `DOCKER-USER` block of the [root README](../../README.MD#firewall-ufw--docker) is installed.
- Never expose admin services (SSH, dashboards, databases) on the VPN interface without explicit UFW rules for `wg0`.
