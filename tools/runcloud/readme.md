# Handling RunCloud with Self-Hosted Recipes

## Installation

>Assumptions:
>	- Root filesystem / is ext4 (e.g. /dev/sda1).
>	- You can schedule a short maintenance window (reboot + offline filesystem change).

1. Install quota tools

```bash
sudo apt update
sudo apt install -y quota
```

>Note: on Ubuntu 26.04 there is no `linux-modules-extra-*` package any more (it was merged into `linux-modules`, which is always installed), and the quota kernel modules (`quota_v1`, `quota_v2`) are part of the regular `linux-modules` of the generic and cloud kernels. On older releases (24.04 and earlier) install `linux-modules-extra-$(uname -r)` if `modprobe quota_v2` fails.

2. Enable ext4 native quota feature on the filesystem

> Take a provider snapshot/backup of the server before changing filesystem features. Rollback: restore the snapshot (or, from rescue mode, `tune2fs -O ^quota /dev/sda1` and `e2fsck -f /dev/sda1`).

From your provider’s rescue/live environment:

```bash
# Identify the root device (example: /dev/sda1)
lsblk

# Make sure it is not mounted
mount | grep sda1
sudo umount /dev/sda1    # only if it is mounted

# Enable ext4 "quota" feature and user/group quota types
sudo tune2fs -O quota /dev/sda1
sudo tune2fs -Q usrquota,grpquota /dev/sda1

# Run a full filesystem check after changing features
sudo e2fsck -f /dev/sda1
```
Then reboot the server normally from disk.

3. Configure /etc/fstab for quotas
With the native `quota` feature the kernel tracks usage from the first mount (hidden quota inodes) and no `quotacheck` run is needed, because `tune2fs`/`e2fsck` already built the quota inodes. The `usrquota,grpquota` mount options are still added: they make the kernel also **enforce the limits** at mount, so no `quotaon` is needed after each boot ([ext4(5)](https://man7.org/linux/man-pages/man5/ext4.5.html)).

On the normal system, back up and edit /etc/fstab and add usrquota,grpquota to the root filesystem options:

```bash
sudo cp -a /etc/fstab /etc/fstab.bak.$(date +%F)
sudo nano /etc/fstab
```

Example line:

```fstab
UUID=xxxx-xxxx  /  ext4  defaults,usrquota,grpquota  0  1
```

Validate the file before applying changes or rebooting (a broken fstab can leave the server unbootable):

```bash
sudo findmnt --verify
```

Rollback: restore the backup (`sudo cp -a /etc/fstab.bak.<date> /etc/fstab`) or the provider snapshot.

Apply the changes by rebooting (the reliable way to get the quota options applied to the root filesystem):

```bash
sudo systemctl daemon-reload
sudo reboot
```

Verify that / is mounted with quota options:

```bash
grep " / " /proc/mounts
# -> should contain usrquota,grpquota
```

4. Verify quotas

Check status (user and group quotas must be reported `is on`):

```bash
sudo quotaon -p /
```

Only if they are reported off, enable them by hand: `sudo quotaon -vug /`.

Do not run `quotacheck -augm` with the native feature: it scans the filesystem to create the legacy `aquota.user`/`aquota.group` files, which the native feature does not use, and it must not run while quotas are active ([quotacheck(8)](https://man7.org/linux/man-pages/man8/quotacheck.8.html)).

The quota format module is loaded by the kernel on demand, so `modprobe` is normally not needed. Check with `lsmod | grep quota` (`quota_v2` is the format used by the ext4 hidden quota inodes, `quota_v1` is only for the obsolete v1 format).

>Without the native feature (plain `usrquota,grpquota` mounts) the legacy procedure applies instead: `quotacheck -augm` once, then `quotaon -vug /`.

## Managing quotas

We will store all quota configuration in:

```bash
/etc/hosting
```

1. Create the directory with safe permissions

```bash
sudo mkdir -p /etc/hosting
sudo chown root:root /etc/hosting
sudo chmod 750 /etc/hosting
```

2. Copy the script into /usr/local/sbin/hosting.sh and give it executable permissions:

```bash
sudo nano /usr/local/sbin/hosting.sh
sudo chmod +x /usr/local/sbin/hosting.sh
```

3. File naming and format

For each client user (e.g. `c034_verdi`) there is a config file:

```text
/etc/hosting/c034_verdi.ini
```

Format (simple INI-like, one key of interest for now):

```ini
disk_quota=10GB
```

Meaning: **10 GB hard limit**.

Unlimited quota is expressed as:

```ini
disk_quota=-1
```

Meaning: **unlimited** (no disk quota limit is applied for that user).

Permissions for each file:

```bash
sudo chown root:root /etc/hosting/c034_verdi.ini
sudo chmod 640 /etc/hosting/c034_verdi.ini
```


## Excluded users (important)

The default quota (2GB) applies to **every** user with uid >= 1000 and a home under `/home`, including administrative users such as the `ubuntu` sudo user. Add them to `EXCLUDED_USERS` at the top of `hosting.sh` before the first `sync`/`apply`, otherwise they get a hard 2GB limit:

```bash
EXCLUDED_USERS=("root" "runcloud" "ubuntu")
```

User names must match `^[A-Za-z_][A-Za-z0-9_.-]{0,31}$`; quota values are limited to 1-999999 GB. The script must run as root, refuses to apply quotas if user quotas are not enabled on the filesystem, continues past per-user failures and exits non-zero if any failed, and never purges a config if the user lookup fails for a transient reason.

## Cron job to enforce quotas

- Removes quota files for deleted users,
- Scans all “client” users (uid ≥ 1000, home under `/home`),
- Creates `/etc/hosting/<user>.ini` with `disk_quota=2GB` if missing,
- Applies the quotas (including `disk_quota=-1` for unlimited).


```bash
sudo nano /etc/cron.d/hosting
```

```bash
*/15 * * * * root /usr/local/sbin/hosting.sh sync >> /etc/hosting/cron.log 2>&1
```

`sync` prints one block of lines per user every run, so rotate the cron log. File `/etc/logrotate.d/hosting`:

```txt
/etc/hosting/cron.log {
    weekly
    rotate 8
    compress
    delaycompress
    missingok
    notifempty
}
```
