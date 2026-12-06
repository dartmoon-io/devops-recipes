# Ubuntu release upgrade (LTS to the next LTS)
Generic checklist to move a host from one Ubuntu LTS release to the next with `do-release-upgrade`, on a host hardened as described in the [README](../README.MD). Do it in a maintenance window, with the provider's web console available. `<codename>` is the codename of the release you are upgrading **to**.

1. **Pause automation and take a safe copy.**
   - Pause the backup cron and disable the apt timers with `systemctl disable --now`, so the pause survives a power-cycle:

   ```bash
   sudo systemctl disable --now apt-daily.timer apt-daily-upgrade.timer
   ```

   - Copy `/etc`, the package list (`dpkg -l`), the iptables state (`iptables-save`, `ip6tables-save`) and fresh database dumps off the host.
   - Stop the stacks, power off the host and take a provider snapshot. Power it on again.

2. **Check sudo-rs compatibility (upgrade from a release that still uses classic sudo).** Ubuntu 26.04 replaces `sudo` with sudo-rs. Rules like `ubuntu ALL=(ALL) NOPASSWD:ALL` work; settings sudo-rs does not support (for example `Defaults !authenticate`) lock everyone out of `sudo`. Grep `/etc/sudoers` and `/etc/sudoers.d/` for `Defaults` lines and replace them with `NOPASSWD:` rules before upgrading. Recovery from an open session: `sudo.ws -i`.

3. **Test the break-glass root password in the provider's web console** (see [Important](../README.MD#important)). Without it, a failed SSH or sudo change leaves no way in.

4. **Unhold the Docker packages** as a precaution, and hold them again afterwards:

   ```bash
   sudo apt-mark unhold docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin docker-ce-rootless-extras
   ```

5. **Temporary fallback SSH access.** Over SSH, `do-release-upgrade` starts its own backup sshd on port 1022 and does not open the firewall. Allow that port in UFW and in the provider firewall (same source restriction as SSH) and test it from a new terminal once the upgrader has started it (`ss -tlnp | grep 1022`). Do not start a second sshd on 1022 yourself: the upgrader would fail to bind the port. Remove the rules afterwards:

   ```bash
   sudo ufw allow 1022/tcp
   ```

6. **Package mirror.** `do-release-upgrade` may reject a provider package mirror ("unsupported mirror") and fall back to `archive.ubuntu.com` / `security.ubuntu.com`. Afterwards, restore `/etc/apt/sources.list.d/ubuntu.sources` to the mirror:

   ```txt
   Types: deb
   URIs: <mirror-archive-url>
   Suites: <codename> <codename>-updates <codename>-backports
   Components: main universe restricted multiverse
   Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

   Types: deb
   URIs: <mirror-security-url>
   Suites: <codename>-security
   Components: main universe restricted multiverse
   Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
   ```

7. **IPv6 hang.** The upgrader can hang on one unreachable `archive.ubuntu.com` IPv6 address (connection stuck in `SYN-SENT`, no fallback to IPv4). Temporarily prefer IPv4 by appending this line to `/etc/gai.conf`, and revert it afterwards:

   ```txt
   precedence ::ffff:0:0/96  100
   ```

8. **Keep the local configuration files.** Answer "keep" to every conffile question, or create a temporary `/etc/apt/apt.conf.d/99confold` and remove it afterwards:

   ```txt
   Dpkg::Options { "--force-confdef"; "--force-confold"; };
   ```

   Then check that the hardening files are byte-identical to the pre-upgrade copy (sshd drop-in, UFW rules, sysctl, journald, auditd, daemon.json), and review any `*.dpkg-dist` / `*.ucf-dist` files.

9. **Finish the upgrade without rebooting.** The upgrader disables third-party sources (including `docker.sources`), so the Docker packages can appear in the "Remove obsolete packages" list: review it (`d` shows the details) and do not remove them. Answer **N** to "restart now", then test from a **new** session: `sudo -n true`, `sudo visudo -c`, `sudo sshd -t` and `sudo sshd -T`. Fix anything that fails before rebooting.

10. **After the reboot:**
    - re-enable `/etc/apt/sources.list.d/docker.sources` (the upgrader disables it) and set `Suites` to the new codename (see [Docker repository and hold](../README.MD#docker-repository-and-hold));
    - install the same Docker versions built for that codename, pinned (`apt-get install <package>=<exact version>`), and hold them;
    - run a guarded `ufw reload` check: keep the provider console open and verify that `sudo iptables -S DOCKER-USER` still shows the jump and `ufw status` lists all rules (the `before.init` hook in the README [firewall section](../README.MD#firewall-ufw--docker) must be intact);
    - check the unattended-upgrades origins: `sudo unattended-upgrade --dry-run --debug 2>&1 | grep -i 'allowed origins'` must list the new codename and `<codename>-security`;
    - test outgoing mail.

11. **Clean up.** Lock the break-glass password (`sudo passwd -l root`), remove the temporary UFW and provider firewall rules (port `1022`) and the temporary files (`99confold`, the `gai.conf` line). Restore the backup cron and the apt timers (`sudo systemctl enable --now apt-daily.timer apt-daily-upgrade.timer`), and run one backup manually.
