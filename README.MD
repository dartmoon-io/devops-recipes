# Dartmoon Devops Recipes
This is a collection of recipes we use. We'll keep this repo updated, so stay tuned for more!

We love to use [Portainer](https://www.portainer.io/) to maintain our selfhost software inside our cluster nodes. Here is a collection of Docker compose stacks, ready to be deployed! If you want to use them remember to secure your nodes (and define a good backup policy)!

Enjoy!

## Repository structure
- [`recipes/`](recipes/): Docker Compose stacks, one per folder, deployed with Portainer.
- [`tools/`](tools/): host scripts (backups, disk quotas, VPN) that run outside Portainer.

## Important
Do not log in as root and do not run public services as root. Create a dedicated admin user `ubuntu` with no password (login with SSH keys only) and passwordless sudo. Run these commands from the provider console or the first root/admin session, and keep that session open until the checks pass.

1. Create the user without a password (SSH key login still works; press Enter at the name prompts). On cloud images where `ubuntu` already exists, skip `adduser` and lock its password with `sudo passwd -l ubuntu`:

```bash
sudo adduser --disabled-password ubuntu
sudo usermod -aG sudo ubuntu
```

2. Install your SSH public key (`ssh-copy-id` cannot be used: it needs password login). Paste your public key (the `.pub` file), or copy root's keys if the provider installed them there (`sudo cp /root/.ssh/authorized_keys /home/ubuntu/.ssh/authorized_keys` instead of `nano`):

```bash
sudo install -d -m 700 -o ubuntu -g ubuntu /home/ubuntu/.ssh
sudo nano /home/ubuntu/.ssh/authorized_keys
sudo chown ubuntu:ubuntu /home/ubuntu/.ssh/authorized_keys
sudo chmod 600 /home/ubuntu/.ssh/authorized_keys
```

3. Allow sudo without password. The rule is validated with `visudo` before it is installed: a syntax error in `/etc/sudoers.d/` breaks `sudo` for everyone. The file name must not contain dots:

```bash
echo 'ubuntu ALL=(ALL) NOPASSWD:ALL' > /tmp/90-ubuntu
sudo visudo -cf /tmp/90-ubuntu && sudo install -m 0440 -o root -g root /tmp/90-ubuntu /etc/sudoers.d/90-ubuntu
rm /tmp/90-ubuntu
```

4. From a **second terminal**, check before closing the first session:

```bash
ssh ubuntu@<server>
sudo -n true && echo "passwordless sudo OK"
sudo passwd -S ubuntu   # second field must be L (locked) or NP (no password)
```

Rollback: from the open session, set a password first (`sudo passwd ubuntu`), then `sudo rm /etc/sudoers.d/90-ubuntu`. Removing the rule while the user has no password leaves `ubuntu` without sudo.

On Ubuntu 26.04 `sudo` is provided by sudo-rs (`/usr/lib/cargo/bin/sudo`); classic sudo is available as the `sudo.ws` alternative. `/etc/sudoers.d/90-ubuntu` and `visudo -c` work unchanged. After an OS upgrade, re-test `sudo -n true` and `visudo -c` from a new session **before rebooting**. Fallback (if the classic `sudo` package is installed): `sudo update-alternatives --set sudo /usr/bin/sudo.ws`, or `sudo.ws -i` for a root shell. sudo-rs rejects some classic settings (for example `Defaults !authenticate`): use `NOPASSWD:` rules, as above.

**Break-glass access:** with every account password-locked, the provider's web console cannot log in. Before any maintenance that touches sshd, UFW, sudo or the OS release, set a temporary strong root password (`sudo passwd root`), store it offline and test it in the console. Afterwards, once `sudo -n true` works from a fresh session, lock it again with `sudo passwd -l root`.

With passwordless sudo, whoever holds the SSH private key is root on the host: protect the key with a passphrase, or better, use a hardware-backed key (`ssh-keygen -t ed25519-sk`). Apply [SSH hardening](#ssh-hardening) right after.

Do not add users to the `docker` group: access to the Docker socket is equivalent to passwordless root on the host. Use `sudo docker ...` instead. For the same reason, every container that mounts `/var/run/docker.sock` (Portainer, Portainer Agent, the Traefik socket proxy) is root-equivalent: keep that list short and justify every addition.

## Prerequisites
Tested on **Ubuntu 26.04 LTS**. To move an existing host to the next LTS release, see [Ubuntu release upgrade](docs/ubuntu-release-upgrade.md).

Apply these steps, in this order, on the first installation of the server. Keep a provider console (VNC/serial/rescue) available while you change SSH and the firewall.

1. Upgrade the system and enable unattended upgrades: see [Unattended upgrades](#unattended-upgrades).
2. Configure outgoing mail through an external SMTP server, so the host can send reports: see [Outgoing mail](#outgoing-mail-msmtp--msmtpq).
3. Harden SSH: see [SSH hardening](#ssh-hardening).
4. Enable the firewall and put Docker behind it: see [Firewall (UFW + Docker)](#firewall-ufw--docker).
5. Install Docker from the Docker repository and hold the packages: see [Docker repository and hold](#docker-repository-and-hold), then configure the daemon: see [Docker daemon](#docker-daemon).
6. Apply the kernel settings: see [Kernel hardening (sysctl)](#kernel-hardening-sysctl).
7. Cap the logs and enable auditing: see [Logging and auditing](#logging-and-auditing).
8. Store persistent data under `/var/docker/<service>/volumes/` to simplify backups, and schedule the backups: see [`tools/borg`](tools/borg/).
9. Use named Docker volumes only for data that can be recreated (for example cache).

### Unattended upgrades
Do this once, during the first installation/configuration of the server.

1. Upgrade the freshly installed system:

```bash
sudo apt update && sudo apt dist-upgrade -y && sudo apt autoremove -y
```

2. Install and enable unattended-upgrades:

```bash
sudo apt install -y unattended-upgrades
sudo dpkg-reconfigure --priority=low unattended-upgrades
sudo systemctl enable --now unattended-upgrades
sudo systemctl status unattended-upgrades
```

3. Check that `/etc/apt/apt.conf.d/20auto-upgrades` contains:

```txt
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
```

4. Create an override file instead of editing (or copying) `50unattended-upgrades`. APT merges the files in `/etc/apt/apt.conf.d/` in order and lists are appended, so a later copy cannot remove the origins enabled in `50unattended-upgrades`: the `#clear` lines below reset them. The override also survives package updates of `50unattended-upgrades`.

```bash
sudo nano /etc/apt/apt.conf.d/52unattended-upgrades-local
```

```txt
// Only the main and security repositories
#clear Unattended-Upgrade::Origins-Pattern;
#clear Unattended-Upgrade::Allowed-Origins;
Unattended-Upgrade::Allowed-Origins {
    "${distro_id}:${distro_codename}";
    "${distro_id}:${distro_codename}-security";
    "${distro_id}ESMApps:${distro_codename}-apps-security";
    "${distro_id}ESM:${distro_codename}-infra-security";
};

// Recover from an interrupted dpkg run
Unattended-Upgrade::AutoFixInterruptedDpkg "true";

// Mail report (requires outgoing mail, see "Outgoing mail"; root is forwarded by /etc/aliases)
Unattended-Upgrade::Mail "root";
Unattended-Upgrade::MailReport "only-on-error";

// Clean up old kernels and dependencies
Unattended-Upgrade::Remove-Unused-Kernel-Packages "true";
Unattended-Upgrade::Remove-New-Unused-Dependencies "true";
Unattended-Upgrade::Remove-Unused-Dependencies "true";

// Reboot automatically when required (containers come back thanks to `restart: unless-stopped`)
Unattended-Upgrade::Automatic-Reboot "true";
Unattended-Upgrade::Automatic-Reboot-WithUsers "true";
Unattended-Upgrade::Automatic-Reboot-Time "05:30";
```

The reboot must not overlap a backup run (for example the 04:00 backup run, including any off-site sync, see [`tools/borg`](tools/borg/)), so keep it after the longest expected backup.

Docker packages come from the Docker repository, which is not in the allowed origins: Docker Engine is not upgraded automatically, upgrade it manually during a maintenance window (see [Docker repository and hold](#docker-repository-and-hold)).

5. Run the upgrades every night around 02:00 (before the 05:30 reboot):

```bash
sudo systemctl edit apt-daily-upgrade.timer
```

Add this snippet. The empty `OnCalendar=` is required: it removes the default schedule, otherwise both schedules apply.

```ini
[Timer]
OnCalendar=
OnCalendar=*-*-* 02:00
RandomizedDelaySec=60m
Persistent=true
```

```bash
sudo systemctl daemon-reload
sudo systemctl restart apt-daily-upgrade.timer
```

6. Verify:

```bash
# Next scheduled run
systemctl list-timers apt-daily-upgrade.timer

# Simulate a run: check the allowed origins and the packages it would upgrade
sudo unattended-upgrade --dry-run --debug

# The allowed origins must list o=Ubuntu,a=resolute and a=resolute-security
sudo unattended-upgrade --dry-run --debug 2>&1 | grep -i 'allowed origins'
```

### Outgoing mail (msmtp + msmtpq)
Host reports (unattended-upgrades, cron) are sent through an external SMTP provider with [msmtp](https://marlam.de/msmtp/): no local mail daemon and no listening port (no conflict with the `docker-mailserver` recipe publishing port 25). `msmtpq` adds a local queue: when the SMTP server is unreachable the mail is kept and sent later instead of being lost.

Use dedicated credentials (send-only mailbox or provider API key), never a personal account, and a sender address allowed by the SPF/DKIM records of your domain. Do not relay through your own `docker-mailserver`: alerts about that server would never leave.

1. Install the packages (`msmtp-mta` provides `/usr/sbin/sendmail`, `bsd-mailx` provides the `mail` command). If asked, enabling the msmtp AppArmor profile is fine with the configuration below:

```bash
sudo apt install -y msmtp msmtp-mta bsd-mailx
```

2. Configure the SMTP account in `/etc/msmtprc`:

```txt
defaults
auth            on
tls             on
tls_trust_file  /etc/ssl/certs/ca-certificates.crt
syslog          LOG_MAIL
aliases         /etc/aliases

account         default
host            smtp.provider.ext
port            465
tls_starttls    off
from            server-alerts@yourdomain.ext
user            server-alerts@yourdomain.ext
password        <smtp-password-or-api-key>
```

Port `465` uses implicit TLS. For port `587` set `tls_starttls on` (with `tls on` msmtp refuses to send if STARTTLS is not offered). The file contains the password: only root can read it, so only root (unattended-upgrades, root cron jobs) can send mail.

```bash
sudo chown root:root /etc/msmtprc
sudo chmod 600 /etc/msmtprc
```

3. Forward local recipients (`root`, ...) to a real mailbox in `/etc/aliases`:

```txt
root: admin@yourdomain.ext
default: admin@yourdomain.ext
```

4. Create the queue wrapper `/usr/local/sbin/msmtpq-sendmail` (msmtpq is shipped in `/usr/libexec/msmtp/msmtpq/` and configured through environment variables):

```bash
sudo nano /usr/local/sbin/msmtpq-sendmail
```

```sh
#!/bin/sh
# sendmail replacement: send with msmtp, queue the mail when the SMTP server is unreachable
export MSMTP=/usr/bin/msmtp
export MSMTPQ_Q=/var/spool/msmtpq
export MSMTPQ_LOG=/var/log/msmtpq.log
# No connectivity test (the default pings debian.org): try to send, queue on failure
export EMAIL_CONN_TEST=x
export EMAIL_QUEUE_QUIET=1
exec /usr/libexec/msmtp/msmtpq/msmtpq "$@"
```

5. Make `/usr/sbin/sendmail` use the wrapper. `dpkg-divert` keeps the change when `msmtp-mta` is upgraded:

```bash
sudo chmod 755 /usr/local/sbin/msmtpq-sendmail
sudo dpkg-divert --local --rename --divert /usr/sbin/sendmail.msmtp --add /usr/sbin/sendmail
sudo ln -s /usr/local/sbin/msmtpq-sendmail /usr/sbin/sendmail
```

6. Flush the queue every 15 minutes (every successful send also flushes it):

```bash
sudo nano /etc/systemd/system/msmtpq-flush.service
```

```ini
[Unit]
Description=Send the mails queued by msmtpq
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/msmtpq-sendmail --q-mgmt -r
```

```bash
sudo nano /etc/systemd/system/msmtpq-flush.timer
```

```ini
[Unit]
Description=Flush the msmtpq queue every 15 minutes

[Timer]
OnBootSec=5min
OnUnitActiveSec=15min

[Install]
WantedBy=timers.target
```

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now msmtpq-flush.timer
```

7. Rotate the queue log with `/etc/logrotate.d/msmtpq`:

```txt
/var/log/msmtpq.log {
    monthly
    rotate 6
    compress
    missingok
    notifempty
}
```

8. Verify:

```bash
# Send a test mail (it goes to the address of root in /etc/aliases)
echo "Test from $(hostname)" | sudo mail -s "Mail test $(hostname)" root

# Delivery log (msmtp) and queue log (msmtpq)
sudo journalctl -t msmtp -n 20
sudo cat /var/log/msmtpq.log

# Show the queue / flush it manually
sudo /usr/local/sbin/msmtpq-sendmail --q-mgmt -d
sudo /usr/local/sbin/msmtpq-sendmail --q-mgmt -r

# Timer
systemctl list-timers msmtpq-flush.timer
```

The queue only covers temporary outages. A wrong password or a blocked sender also ends up in the queue and nobody is notified: periodically check the queue, or add an Uptime Kuma push monitor as a heartbeat for the host.

### SSH hardening
Key-only authentication, no root login. Brute force against SSH keys is not practical, so this (plus the `ufw limit` rule below) makes fail2ban unnecessary for SSH.

Prerequisites (do not skip, or you can lock yourself out):
- Your public key is in `~/.ssh/authorized_keys` of the admin user (see [Important](#important)), and logging in with it works.
- `sudo -n true` works for that user (passwordless sudo).
- Keep the current SSH session open until the new configuration is tested from a second terminal.

1. Create `/etc/ssh/sshd_config.d/00-hardening.conf`. The main `sshd_config` includes this directory first and sshd keeps the first value it reads for each option, so the `00-` prefix wins over drop-ins added by cloud images (for example `50-cloud-init.conf` with `PasswordAuthentication yes`):

```bash
sudo nano /etc/ssh/sshd_config.d/00-hardening.conf
```

```txt
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitEmptyPasswords no
PubkeyAuthentication yes
AuthenticationMethods publickey
LoginGraceTime 30
X11Forwarding no
AllowAgentForwarding no
# Local forwarding is used for the Portainer emergency access (ssh -L 9443:localhost:9443)
# and for the Traefik dashboard tunnel (ssh -L 8080:127.0.0.1:8080 <user>@<server>)
AllowTcpForwarding local
# Optional: only these users can log in (list every admin/deploy user first!)
# AllowUsers ubuntu
```

2. Validate and apply:

```bash
sudo sshd -t && sudo systemctl reload ssh
```

3. From a **second terminal**, log in again with your key, then check the effective values:

```bash
sudo sshd -T | grep -Ei '^(permitrootlogin|passwordauthentication|kbdinteractiveauthentication|authenticationmethods|allowtcpforwarding) '
ssh -o PubkeyAuthentication=no ubuntu@<server>   # must fail with "Permission denied (publickey)"
```

Rollback: `sudo rm /etc/ssh/sshd_config.d/00-hardening.conf && sudo sshd -t && sudo systemctl reload ssh` (from the open session or the provider console).

### Firewall (UFW + Docker)
Docker publishes container ports with its own iptables rules in the `nat`/`FORWARD` path: that traffic never goes through UFW's `INPUT` rules, so a plain `ufw deny` does not protect published ports. The `DOCKER-USER` block below sends the traffic arriving from the Internet interface to the containers through UFW's user rules, so only what you `ufw allow` is reachable.

1. Find the Internet-facing interface. It is often **not** `eth0` (for example `ens3`, `enp1s0`); if the name in the rules is wrong, the rules never match and **every published port stays open**:

```bash
ip route show default        # "default via ... dev ens3 ..." -> the interface is ens3
ip -6 route show default
```

2. Enable UFW. `limit` allows SSH but rate limits it (an IP that opens 6 or more connections in 30 seconds is dropped); if automation opens many SSH connections, use `allow` from its source IPs instead, or reuse one connection with SSH `ControlMaster`. `80` and `443` are required by Traefik.

```bash
sudo apt-get update
sudo apt-get install -y ufw
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw limit OpenSSH
sudo ufw allow 80/tcp
sudo ufw allow 443/tcp
sudo ufw enable
```

Restricting SSH by source IP is best done in the provider firewall, in front of the host. In-host alternative (instead of `ufw limit OpenSSH`): `sudo ufw allow from <admin-ip> to any port 22 proto tcp`.

3. Put Docker behind UFW by appending this block to `/etc/ufw/after.rules`, replacing `eth0` with your interface:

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

4. Same for IPv6 (Docker manages ip6tables too): append this block to `/etc/ufw/after6.rules`, with the same interface:

```txt
# Put Docker behind UFW (IPv6)
*filter
:DOCKER-USER - [0:0]
:ufw6-user-input - [0:0]

-A DOCKER-USER -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
-A DOCKER-USER -m conntrack --ctstate INVALID -j DROP
-A DOCKER-USER -i eth0 -j ufw6-user-input
-A DOCKER-USER -i eth0 -j DROP
COMMIT
```

5. Install the `before.init` hook. `DOCKER-USER` (owned by Docker) jumps into `ufw-user-input` / `ufw6-user-input`, and ufw cannot delete a chain that is still referenced. So on `stop` (run by `ufw reload`, `ufw disable` and package upgrades; ufw also calls the hook with `flush-all`) the user chains stay empty and every published port is dropped. The hook flushes `DOCKER-USER` before ufw stops; `after.rules`/`after6.rules` refill it on start. Create `/etc/ufw/before.init` with mode 755:

```bash
sudo nano /etc/ufw/before.init
sudo chmod 755 /etc/ufw/before.init
```

```sh
#!/bin/sh
# DOCKER-USER (owned by Docker) jumps into ufw-user-input / ufw6-user-input
# (see "Firewall (UFW + Docker)"). ufw cannot delete chains that are still referenced,
# so flush DOCKER-USER before ufw stops; after.rules/after6.rules refill it on start.
set -e
case "$1" in
stop|flush-all)
    iptables -F DOCKER-USER 2>/dev/null || true
    ip6tables -F DOCKER-USER 2>/dev/null || true
    ;;
esac
exit 0
```

Trade-off: published ports are unfiltered for well under a second between the flush and the refill.

6. Reload UFW and check that SSH is still allowed **before** closing your session. `DOCKER-USER` must still show the jump to `ufw-user-input` / `ufw6-user-input`, and `ufw status` must list all your rules:

```bash
sudo ufw reload
sudo ufw status verbose
sudo iptables -S DOCKER-USER
sudo ip6tables -S DOCKER-USER
```

How the rules match published ports:
- The traffic is already translated (DNAT) when it reaches `DOCKER-USER`, so the UFW rule must use the **container** port: for `"8443:8443/udp"` run `sudo ufw allow 8443/udp`; for `"8080:80"` you would allow `80/tcp`. Ports published on `127.0.0.1` are never reachable from outside and need no rule.
- Ports to allow, per recipe: Traefik `80/tcp`, `443/tcp`; docker-mailserver `25`, `465`, `587`, `993` (and `143` only if kept); Mattermost Calls `8443/udp`; WireGuard its UDP port (a host service, normal UFW rule). **Never** open Portainer's `8000` and `9443` to everyone. Edge agents on **other** hosts that use the tunnel need `8000` from their IP only: `sudo ufw allow from <agent-ip> to any port 8000 proto tcp`.
- Traffic between containers and from the host itself does not arrive on the Internet interface and is not affected.

Portainer's local agent connects to `host.docker.internal` (172.17.0.1). That traffic passes the host `INPUT` chain and is blocked by UFW's default deny, so public `8000`/`9443` stay closed but the Docker bridge networks need a rule, applied before the first stack deployment. Without it, stack deployments through the agent stall. Adjust the range if `default-address-pools` is customised:

```bash
sudo ufw allow from 172.16.0.0/12 to any port 8000,9443 proto tcp comment 'Portainer: local agent (Docker bridges only)'
```

Verify from a machine **outside** the server (IPv4 and IPv6): only the ports you allowed answer.

```bash
nmap -Pn -p 22,25,80,143,443,465,587,993,8000,8080,9443 <server-ipv4>
nmap -6 -Pn -p 22,80,443,8000,8080,9443 <server-ipv6>
sudo ss -tulpn   # on the server: review every listening service
```

Ports `8000`, `8080` (Traefik dashboard) and `9443` must be filtered or closed from outside.

These rules rely on Docker's default iptables firewall backend (`iptables` on Ubuntu is the nf_tables variant, `iptables -V` shows `(nf_tables)`; UFW and Docker use the same one). The nftables backend (`firewall-backend` in `daemon.json`) is experimental in Docker 29 and has no `DOCKER-USER` chain: if Docker is ever switched to it, published ports are public again; re-check with `nmap` after any Docker firewall change.

Rollback: remove the block(s) from `after.rules`/`after6.rules` and run `sudo ufw reload` (published ports become public again), or `sudo ufw disable` from the provider console. With the `before.init` hook, `ufw reload` is safe; without it, never reload while the `DOCKER-USER` block is present.

### Docker repository and hold
Install Docker Engine from the official Docker repository (<https://docs.docker.com/engine/install/ubuntu/>, which lists Ubuntu 26.04 `resolute`). Remove the conflicting distribution packages first (nothing is removed if none is installed), then download the repository key:

```bash
sudo apt remove $(dpkg --get-selections docker.io docker-compose docker-compose-v2 docker-doc docker-buildx podman-docker containerd runc | cut -f1)
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
```

Add the repository in deb822 format (`Architectures` is your `dpkg --print-architecture`):

```txt
# /etc/apt/sources.list.d/docker.sources
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: resolute
Components: stable
Architectures: amd64
Signed-By: /etc/apt/keyrings/docker.asc
```

```bash
sudo apt update
sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
```

`docker-ce` recommends `docker-ce-rootless-extras`, so apt installs it too (rootless Docker is not used, see below); that is why it is in the hold list. Hold the packages, so that a routine `apt upgrade` never changes the Docker Engine version:

```bash
sudo apt-mark hold docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin docker-ce-rootless-extras
```

To upgrade Docker, in a maintenance window: `sudo apt-mark unhold` the same packages, `sudo apt-get install <package>=<exact version>` for each, then hold them again.

### Docker daemon
Create (or merge into) `/etc/docker/daemon.json`:

```json
{
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "10m",
    "max-file": "3"
  },
  "live-restore": true
}
```

- `log-opts`: the default `json-file` driver keeps container logs forever (no rotation): a noisy container eventually fills the disk and takes every service down. Recipes that set their own `logging` (Harbor) are not affected.
- `live-restore`: containers keep running while the Docker daemon is restarted or upgraded to a patch release (Docker is upgraded manually, see [Docker repository and hold](#docker-repository-and-hold)). It is not supported across major (`YY.MM`) upgrades: plan downtime for those.

Options intentionally **not** set globally: `no-new-privileges` (breaks images that rely on setuid/setgid helpers, for example Postfix in docker-mailserver; set it per service instead), `userns-remap` and rootless Docker (break the ownership of the `/var/docker` bind mounts and Portainer's host management), `icc: false` (only affects the default bridge, the stacks use their own networks).

Apply:

```bash
sudo dockerd --validate --config-file=/etc/docker/daemon.json
sudo systemctl reload docker
docker info --format 'live-restore={{.LiveRestoreEnabled}} logging={{.LoggingDriver}}'
```

The reload enables `live-restore` without stopping containers. The log options require a daemon restart and apply only to containers created afterwards: in a maintenance window, once `live-restore` is active, run `sudo systemctl restart docker` (containers keep running), then recreate each stack's containers: the daemon defaults are not part of the compose configuration, so a plain update does not recreate them. Use `docker compose up -d --force-recreate` (Portainer: *Update the stack* with *Re-pull image and redeploy*, or the next image upgrade). Check a recreated container with `docker inspect -f '{{.HostConfig.LogConfig}}' <container>`. Rollback: restore the previous `daemon.json` and reload/restart Docker.

### Kernel hardening (sysctl)
Create `/etc/sysctl.d/60-hardening.conf`:

```txt
# Hide kernel pointers and the kernel log from unprivileged users (local exploit aids)
kernel.kptr_restrict = 2
kernel.dmesg_restrict = 1
# Unprivileged eBPF is a common local privilege escalation vector (cannot be re-enabled without a reboot)
kernel.unprivileged_bpf_disabled = 1
net.core.bpf_jit_harden = 2
# Ignore ICMP redirects and source routing, do not send redirects
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv6.conf.default.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.all.accept_source_route = 0
net.ipv6.conf.all.accept_source_route = 0
net.ipv4.tcp_syncookies = 1
```

Do **not** disable `net.ipv4.ip_forward`: Docker (and WireGuard) need it.

```bash
sudo sysctl --system
sysctl kernel.kptr_restrict kernel.dmesg_restrict kernel.unprivileged_bpf_disabled
```

Rollback: delete the file and reboot.

### Logging and auditing
1. Cap the systemd journal (persistent by default on Ubuntu 26.04 with `/var/log/journal`):

```bash
sudo mkdir -p /etc/systemd/journald.conf.d
printf '[Journal]\nSystemMaxUse=1G\nMaxRetentionSec=3month\n' | sudo tee /etc/systemd/journald.conf.d/00-size.conf
sudo systemctl restart systemd-journald
```

2. Record changes to the files that control access to the host, so a compromise or a mistake can be traced:

```bash
sudo apt install -y auditd
sudo nano /etc/audit/rules.d/50-host.rules
```

```txt
-w /etc/ssh/sshd_config -p wa -k sshd
-w /etc/ssh/sshd_config.d/ -p wa -k sshd
-w /etc/sudoers -p wa -k sudoers
-w /etc/sudoers.d/ -p wa -k sudoers
-w /etc/passwd -p wa -k identity
-w /etc/group -p wa -k identity
-w /etc/docker/ -p wa -k docker
-w /etc/ufw/ -p wa -k firewall
-w /usr/bin/dockerd -p x -k docker
-w /root/.ssh/authorized_keys -p wa -k sshkeys
-w /home/ubuntu/.ssh/authorized_keys -p wa -k sshkeys
```

With passwordless sudo, an SSH key is equivalent to root: the `sshkeys` watches record every change to the authorized keys.

```bash
sudo augenrules --load
sudo auditctl -l
sudo ausearch -k sshd --start today   # example query
```

3. Monitor the host from **outside** (an Uptime Kuma instance on another server): a monitor on this server cannot alert you when this server is down.

## Docker Compose standard (mandatory)
Use this standard for every `docker-compose.yml` in `recipes/`.

### Global rules
- Do not use `version:`.
- Keep section order: `services` → `networks` → `volumes`.
- Use `restart: unless-stopped` by default.
- Keep names clean and consistent (service name must match product name).

### Security rules
- Publish only ports that must be reachable from outside (`ports:`); everything web goes through Traefik. Host-only ports are bound to `127.0.0.1`.
- Databases, caches and workers stay on a per-stack network, never on the shared `traefik` network.
- Do not mount `/var/run/docker.sock` unless the product cannot work without it; document why in the recipe readme.
- Required secrets use `${VAR:?VAR is required}`, so a stack with an empty secret refuses to deploy instead of starting insecurely.
- Pin image versions (never `latest`).
- Add `security_opt: [no-new-privileges:true]` (and `cap_drop: [ALL]` with only the needed `cap_add`) when the image supports it; test before applying to an existing stack.
- Each recipe readme has a `Security` section for its trade-offs (exposed ports, privileges, admin endpoints).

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
- Define one router, `<service>-secure`, on `websecure` with `tls.certresolver=letsencrypt`. No HTTP router: the `web` entrypoint already redirects every request to HTTPS.
- Always define backend port (the scheme defaults to `http`, do not set it):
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
2. Fill `.env` with the domain for this Portainer instance (for example `portainer.yourdomain.ext`).
3. Create the Traefik network (required by multiple stacks):

```bash
sudo docker network create traefik
```

4. Start Portainer:

```bash
sudo docker compose up -d
```

### Install Portainer Agent (where stacks run)
1. Follow: <https://www.portainer.io/blog/using-the-edge-agent-on-your-local-docker-instance>
2. Copy `recipes/portainer-agent/docker-compose.yml` and `.env` to the target host.
3. Fill `.env` using values from Portainer Edge setup.
4. Start the agent:

```bash
sudo docker compose up -d
```

### Launch Traefik stack
1. Open Portainer at `https://localhost:9443/#!/internal-auth` through an SSH tunnel (`ssh -L 9443:localhost:9443 ubuntu@<server>`, see [`recipes/portainer`](recipes/portainer/)); port 9443 must never be opened in the firewall.
2. In every Cloudflare zone, turn off *Always Use HTTPS* so the HTTP-01 challenge reaches Traefik, see [Certificates (HTTP-01 through Cloudflare)](recipes/traefik/readme.md#certificates-http-01-through-cloudflare).
3. Create a new stack and paste `recipes/traefik/docker-compose.yml`.
4. Fill all environment variables from `recipes/traefik/.env`.
5. Deploy the stack, check that the origin serves Let's Encrypt certificates, then set the Cloudflare SSL/TLS mode to **Full (strict)**.

## Usage
Each folder in `recipes/` contains `docker-compose.yml` and usually a `.env` template.
- Use the compose file in Portainer stack deployment.
- Define all required environment variables.
- Create required host directories under `/var/docker/<service>/volumes` before deployment.

## Resources
- <https://github.com/DoTheEvo/selfhosted-apps-docker/>

## License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details
