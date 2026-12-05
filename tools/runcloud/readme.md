# Handling RunCloud with Self-Hosted Recipes

## Installation

>Assumptions:
>	- Root filesystem / is ext4 (e.g. /dev/sda1).
>	- You can schedule a short maintenance window (reboot + offline filesystem change).

1. Install quota tools and kernel extras

```bash
sudo apt update
sudo apt install -y quota linux-modules-extra-$(uname -r)
```

>Note: linux-modules-extra-$(uname -r) ensures quota support is available for ext4 on cloud/virtual kernels.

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

Apply changes:

```bash
sudo systemctl daemon-reload
sudo mount -o remount /
```

Verify that / is mounted with quota options:

```bash
grep " / " /proc/mounts
# -> should contain usrquota,grpquota
```

4. Initialize and enable quotas

Initialize quota accounting and enable user/group quotas on /:

```bash
sudo quotacheck -augm
sudo quotaon -vug /
```

Check status:

```bash
sudo quotaon -p /
```


Enable quota modules:
```bash
sudo modprobe quota_v1
sudo modprobe quota_v2
lsmod | grep quota
```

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

User names must match `^[a-z_][a-z0-9_-]{0,31}$`; quota values are limited to 1-999999 GB. The script must run as root, refuses to apply quotas if user quotas are not enabled on the filesystem, continues past per-user failures and exits non-zero if any failed, and never purges a config if the user lookup fails for a transient reason.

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