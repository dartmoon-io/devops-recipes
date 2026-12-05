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
- Upgrade the system and enable unattended upgrades on the first installation of the server: see [Unattended upgrades](#unattended-upgrades).
- Configure outgoing mail through an external SMTP server, so the host can send reports: see [Outgoing mail](#outgoing-mail-msmtp--msmtpq).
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
// Only the main and security repositories (keep the block for your distro)
#clear Unattended-Upgrade::Origins-Pattern;
#clear Unattended-Upgrade::Allowed-Origins;

// Debian
Unattended-Upgrade::Origins-Pattern {
    "origin=Debian,codename=${distro_codename},label=Debian";
    "origin=Debian,codename=${distro_codename},label=Debian-Security";
    "origin=Debian,codename=${distro_codename}-security,label=Debian-Security";
};

// Ubuntu
// Unattended-Upgrade::Allowed-Origins {
//     "${distro_id}:${distro_codename}";
//     "${distro_id}:${distro_codename}-security";
//     "${distro_id}ESMApps:${distro_codename}-apps-security";
//     "${distro_id}ESM:${distro_codename}-infra-security";
// };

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
Unattended-Upgrade::Automatic-Reboot-Time "04:00";
```

Docker packages come from the Docker repository, which is not in the allowed origins: Docker Engine is not upgraded automatically, upgrade it manually during a maintenance window.

5. Run the upgrades every night around 02:00 (before the 04:00 reboot):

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
