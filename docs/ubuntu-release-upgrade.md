# Ubuntu release upgrade (LTS to the next LTS)
Generic checklist to move a host from one Ubuntu LTS release to the next with `do-release-upgrade`, on a host hardened as described in the [README](../README.MD). Do it in a maintenance window, with the provider's web console available. `<codename>` is the codename of the release you are upgrading **to**.

1. **Pause automation and take a safe copy.**
   - Pause the backup cron and disable the apt timers with `systemctl disable --now`, so the pause survives a power-cycle:

   ```bash
   sudo systemctl disable --now apt-daily.timer apt-daily-upgrade.timer
   ```

   - Copy `/etc`, the package list (`dpkg -l`), the iptables state (`iptables-save`, `ip6tables-save`) and fresh database dumps off the host.
   - Stop the stacks, power off the host and take a provider snapshot. Power it on again.

2. **Test the break-glass root password in the provider's web console** (see [Important](../README.MD#important)). Without it, a failed SSH or sudo change leaves no way in.

3. **Unhold the Docker packages** as a precaution, and hold them again afterwards:

   ```bash
   sudo apt-mark unhold docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin docker-ce-rootless-extras
   ```

4. **Temporary fallback SSH access.** Allow an extra port in UFW and in the provider firewall, and optionally start a second sshd on it. Test it from a new terminal, and remove everything afterwards:

   ```bash
   sudo ufw allow 1022/tcp
   sudo /usr/sbin/sshd -p 1022
   ```

5. **Package mirror.** `do-release-upgrade` may reject a provider package mirror ("unsupported mirror") and fall back to `archive.ubuntu.com` / `security.ubuntu.com`. Afterwards, restore `/etc/apt/sources.list.d/ubuntu.sources` to the mirror:

   ```txt
   Types: deb
   URIs: <mirror>/ubuntu/packages
   Suites: <codename> <codename>-updates <codename>-backports
   Components: main universe restricted multiverse
   Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

   Types: deb
   URIs: <mirror>/ubuntu/security
   Suites: <codename>-security
   Components: main universe restricted multiverse
   Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
   ```

6. **IPv6 hang.** The upgrader can hang on one unreachable `archive.ubuntu.com` IPv6 address (connection stuck in `SYN-SENT`, no fallback to IPv4). Temporarily prefer IPv4 by appending this line to `/etc/gai.conf`, and revert it afterwards:

   ```txt
   precedence ::ffff:0:0/96  100
   ```

7. **Keep the local configuration files.** Answer "keep" to every conffile question, or create a temporary `/etc/apt/apt.conf.d/99confold` and remove it afterwards:

   ```txt
   Dpkg::Options { "--force-confdef"; "--force-confold"; };
   ```

   Then check that the hardening files are byte-identical to the pre-upgrade copy (sshd drop-in, UFW rules, sysctl, journald, auditd, daemon.json), and review any `*.dpkg-dist` / `*.ucf-dist` files.

8. **Finish the upgrade without rebooting.** Review the "Remove obsolete packages" list (`d` shows the details) before confirming. Answer **N** to "restart now", then test from a **new** session: `sudo -n true`, `sudo visudo -c`, `sudo sshd -t` and `sudo sshd -T`. Fix anything that fails before rebooting.

9. **After the reboot:**
   - recreate `/etc/apt/sources.list.d/docker.sources` for the new codename (see [Docker repository and hold](../README.MD#docker-repository-and-hold));
   - install the same Docker versions built for that codename, pinned (`apt-get install <package>=<exact version>`), and hold them;
   - run a guarded `ufw reload` check: keep the provider console open and verify that `sudo iptables -S DOCKER-USER` still shows the jump and `ufw status` lists all rules (the `before.init` hook in the README [firewall section](../README.MD#firewall-ufw--docker) must be intact);
   - check the unattended-upgrades origins: `sudo unattended-upgrade --dry-run --debug 2>&1 | grep -i 'allowed origins'` must list the new codename and `<codename>-security`;
   - test outgoing mail.

10. **Clean up.** Lock the break-glass password (`sudo passwd -l root`), remove the temporary UFW and provider firewall rules, the extra sshd and the temporary files (`99confold`, the `gai.conf` line). Restore the backup cron and the apt timers (`sudo systemctl enable --now apt-daily.timer apt-daily-upgrade.timer`), and run one backup manually.
