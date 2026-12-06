# Backup Docker data directories and volumes

Execute the following steps as root.

0. Install borg
```bash
apt-get install borgbackup
```

On Ubuntu 26.04 this installs borg 1.4.x. The commands in this guide and in `backup.sh` are for **borg 1.x** (`REPO::ARCHIVE` syntax, `borg init`, `borg compact`, ...). Borg 2.x has an incompatible CLI and repository format and is packaged separately (`borgbackup2`, and `borgbackup-is-borgbackup2`, which provides an unversioned `borg` command): do not install them on these hosts.

1. Init the repo (**encrypted**)

Create the passphrase file (read by borg through `BORG_PASSCOMMAND`, never put the passphrase in the script, crontab or command line):
```bash
install -d -m 700 /root/.config/borg
(umask 077; openssl rand -base64 48 > /root/.config/borg/passphrase)
chmod 600 /root/.config/borg/passphrase
```

Init the repo and export the key:
```bash
mkdir -p /var/borg/repository
export BORG_PASSCOMMAND="cat /root/.config/borg/passphrase"
borg init --encryption=repokey-blake2 /var/borg/repository
borg key export /var/borg/repository /root/borg-key-backup.txt
```

**MANDATORY:** store the passphrase file content AND the exported key (`borg key export`) offline in the company password manager, then delete `/root/borg-key-backup.txt` from the host. Without them the backups are unrecoverable.

Existing hosts with an unencrypted repo (`--encryption=none`) keep working with the current script, see [Migrate an unencrypted repo](#migrate-an-unencrypted-repo).

2. Install and configure awscli as per [Amazon documentation](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html). Since AWS CLI 2.23 the CLI sends and validates integrity checksums by default, which many S3-compatible providers do not support yet (uploads fail or hang). Keep the current CLI and set the two options below in `~/.aws/config` (see [AWS data integrity protections](https://docs.aws.amazon.com/sdkref/latest/guide/feature-dataintegrity.html)). Note that the `awscli` package of Ubuntu 26.04 is already newer than 2.23.

Configure the bucket following your provider. We are using [Scaleway](https://www.scaleway.com/en/docs/storage/object/api-cli/object-storage-aws-cli/).

eg.
File `~/.aws/config`
```txt
[default]
region = fr-par
output = json
request_checksum_calculation = when_required
response_checksum_validation = when_required
services = scw-fr-par
s3 =
  max_concurrent_requests = 100
  max_queue_size = 1000
  multipart_threshold = 50 MB
  # Edit the multipart_chunksize value according to the file sizes that you
  # want to upload. The present configuration allows to upload files up to
  # 10 GB (1000 requests * 10 MB). For example, setting it to 5 GB allows you
  # to upload files up to 5 TB.
  multipart_chunksize = 10 MB
[services scw-fr-par]
s3 =
  endpoint_url = https://s3.fr-par.scw.cloud
```

File `~/.aws/credentials`
```txt
[default]
aws_access_key_id = XXXXXXXXXXXXXXXXXXXX
aws_secret_access_key = XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX
```


3. Copy the script inside `/var/borg`, make it executable (`chmod 700 /var/borg/backup.sh`) and set the variables `S3_BUCKET` and `S3_PROFILE` inside the script itself. The script fails if `S3_BUCKET` is empty.

The script requires borg >= 1.2 and < 2 (`borg compact`; it sets `BORG_EXIT_CODES=legacy` so that rc 1 means warning and rc 2 means error), locks itself with `flock` (overlapping runs exit immediately), uses `/root/.config/borg/passphrase` if present, runs the executable files in `/var/borg/hooks/pre.d` (if the directory exists) before the backup, and writes everything to `/var/borg/borg.log`. Borg warnings (rc 1) are logged and the run continues. On any error (borg rc >= 2, failing hook, failing sync) the run stops **before** the S3 sync, a mail `[borg] backup FAILED on <host>` is sent to `root` (if `mail` is configured, see the root README) and the script exits non-zero.

4. Add the script to the crontab to execute when you want to make the backup (server timestamp). This will trigger the backup. If you want to backup at different times or more often simply add other lines to your crontab.

To open the crontab in editing mode:
```bash
crontab -e
```

These are the cronjobs to set.

```txt
0 0 * * * /var/borg/backup.sh
0 4 * * * /var/borg/backup.sh
0 8 * * * /var/borg/backup.sh
0 12 * * * /var/borg/backup.sh
0 16 * * * /var/borg/backup.sh
0 20 * * * /var/borg/backup.sh

# integrity check of the repository structure (weekly)
30 6 * * 0 BORG_PASSCOMMAND="cat /root/.config/borg/passphrase" borg check --lock-wait 3600 --repository-only /var/borg/repository >> /var/borg/borg.log 2>&1 || echo "borg check failed, see /var/borg/borg.log" | mail -s "[borg] check FAILED on $(hostname)" root
```

Cron has no access to your shell environment, so with an encrypted repo every borg line must set `BORG_PASSCOMMAND` as above (or use a tiny wrapper script that exports it). Once a month run a full check by hand (slow, reads and decrypts all data):

```bash
BORG_PASSCOMMAND="cat /root/.config/borg/passphrase" borg check --verify-data /var/borg/repository
```

The host auto-reboot (05:30, see [Unattended upgrades](../../README.MD#unattended-upgrades)) must not overlap the backups or the check: keep every backup and `borg check` clear of that time, so a reboot never interrupts them.

The check and the backup wait for each other's lock (`--lock-wait`), so an overlap delays them instead of failing; a check failure is mailed to root.

Done!

## Log rotation
File `/etc/logrotate.d/borg`
```txt
/var/borg/borg.log {
    weekly
    rotate 8
    compress
    delaycompress
    missingok
    notifempty
    create 0600 root root
}
```

## Database consistency (pre-backup hooks)
Copying the data directory of a running Postgres/MariaDB is **not crash-consistent**: the restored files may be unusable. Dump the databases before `borg create` with hooks. Every executable file in `/var/borg/hooks/pre.d` is run in name order; if one fails the backup is aborted and an alert is sent. Dumps are written inside `/var/docker/<service>/dumps/`, so they are part of the backup. Hooks must be executable (`chmod 700`) and file names must contain only letters, digits, `_` and `-` (no dots, `run-parts` skips them).

```bash
install -d -m 700 /var/borg/hooks/pre.d
```

`/var/borg/hooks/pre.d/10-dump-postgres-<app>` (`<stack>` and `<app>` are placeholders)
```bash
#!/bin/bash
# /var/borg/hooks/pre.d/10-dump-postgres-<app>   (no dots in hook names)
set -euo pipefail
umask 077
CONTAINER=<stack>-postgres-1
DIR=/var/docker/<app>/dumps
mkdir -p "$DIR"
docker exec "$CONTAINER" sh -c 'pg_dumpall -U "${POSTGRES_USER:-postgres}"' > "$DIR/dump.sql.tmp"
mv "$DIR/dump.sql.tmp" "$DIR/dump.sql"
```

The container must be running: a stopped stack makes the hook fail and the backup alert, so pause the cron during maintenance. The dumps live under `/var/docker`, so they are inside the backup scope.

`/var/borg/hooks/pre.d/20-dump-mariadb` (placeholders; the password is read from the container environment, not from the command line)
```bash
#!/bin/bash
set -euo pipefail
umask 077
CONTAINER=my-mariadb-container
DIR=/var/docker/my-service/dumps
mkdir -p "$DIR"
docker exec "$CONTAINER" sh -c \
  'MYSQL_PWD="$MARIADB_ROOT_PASSWORD" mariadb-dump --single-transaction --all-databases -uroot' \
  > "$DIR/dump.sql.tmp"
mv "$DIR/dump.sql.tmp" "$DIR/dump.sql"
```

Adjust the variable name (`MARIADB_ROOT_PASSWORD`, `MYSQL_ROOT_PASSWORD`, ...) to what your container defines. Containers started with `MARIADB_RANDOM_ROOT_PASSWORD=1` (for example `kutt`) have no root password variable: dump with the application user instead (`MYSQL_PWD="$MARIADB_PASSWORD" mariadb-dump --single-transaction --databases "$MARIADB_DATABASE" -u"$MARIADB_USER"`). A failing hook aborts every backup (with an alert), so run each hook by hand once before relying on it. On images older than 11 use `mysqldump` instead of `mariadb-dump`.

## Migrate an unencrypted repo
**Warning:** a repo created with `--encryption=none` stores all data and secrets (databases, Traefik `acme.json` private keys, ...) in plaintext, and so does its S3 bucket. Restrict access to that bucket and its keys now.

Borg cannot convert an existing repo to encrypted, so create a new one:

1. Create the passphrase file and init a new repo at a **new path**, e.g. `/var/borg/repository-enc`, as in step (1). Export the key and store passphrase and key offline.
2. Create a **new bucket** (or a new prefix) for it.
3. In `backup.sh` set `REPOSITORY` and `S3_BUCKET` to the new values and run it once by hand, checking `/var/borg/borg.log`.
4. Keep the old bucket (read-only: remove the write permission from its key) until the new repo has covered the whole retention window (about 6 months, see the `--keep-*` rules), then delete it and `/var/borg/repository`.
5. Only now consider adding `/etc` to `BACKUP_THIS`.

## Protection from ransomware and accidental deletion
`aws s3 sync --delete` mirrors deletions and the host holds the S3 key: a compromised host can wipe both the repo and the bucket. Mitigate:

- Enable **bucket versioning** and a **lifecycle rule** that expires noncurrent versions after N days (e.g. 30).
- Enable **Object Lock** if the provider supports it (Scaleway does) so versions cannot be deleted before the retention ends. Object Lock must be enabled when the bucket is created.
- Use a **dedicated S3 key** scoped to that bucket only (no console or other projects access).
- Better: use a remote borg repo over SSH, restricting the host key in `authorized_keys` of the backup server so it can only append:
```txt
command="borg serve --append-only --restrict-to-path /srv/borg/host1",restrict ssh-ed25519 AAAA... root@host1
```
With `--append-only` prune/delete are not applied until done from a trusted machine. In this case `REPOSITORY` becomes `ssh://user@server/srv/borg/host1` and the S3 sync is not needed (the script would need adapting).

# Restore from backup
Execute the steps from (0)-(2), without initializing the repository.

Retrieve the passphrase and the exported key from the company password manager and recreate `/root/.config/borg/passphrase` (`install -d -m 700 /root/.config/borg`, file mode 600). If the repo key is lost from the repo, import it with `borg key import /var/borg/repository /path/to/borg-key-backup.txt`. Unencrypted legacy repos need neither.

Then execute the following command to download the repository from s3 to the local machine.

```bash
aws s3 sync s3://[BUCKET_NAME] /var/borg/repository
```

where `[BUCKET_NAME]` is the name of the bucket where the repository is stored. `sync` can be re-run to resume an interrupted download (`aws s3 cp --recursive` would download everything again). If borg later reports a stale lock on the downloaded repo (no borg process is running), remove it with `borg break-lock /var/borg/repository`.

Verify the repository with the following command:

```bash
export BORG_PASSCOMMAND="cat /root/.config/borg/passphrase"   # encrypted repos only
borg list /var/borg/repository
```

Create the docker volume directory
```bash
mkdir -p /var/docker
```

Then you can restore the data to the local path with the following command:

```bash
cd /
borg extract --dry-run --list /var/borg/repository::[ARCHIVE_NAME]   # check first
borg extract --numeric-ids /var/borg/repository::[ARCHIVE_NAME]
```

where `[ARCHIVE_NAME]` is the name of the archive you want to restore. `--numeric-ids` restores the numeric uid/gid stored in the archive instead of mapping user names, which matters on a freshly installed host where names and ids may differ. To restore a single path use `borg extract --numeric-ids REPO::ARCHIVE var/docker/<service>` (paths have no leading `/`).

Databases: stop the stack and restore the files; for Postgres/MariaDB do not rely on the raw data directory, restore from the dump in `/var/docker/<service>/dumps/dump.sql` instead, into a freshly initialised container:
- PostgreSQL: a `pg_dumpall` dump contains roles and databases, so run `docker exec -i <container> psql -U <user> -d postgres < dump.sql`. "Already exists" errors for bootstrap objects are expected.
- MariaDB: `docker exec -i <container> sh -c 'MYSQL_PWD="$MARIADB_ROOT_PASSWORD" mariadb -uroot' < dump.sql` (an interactive `-p` prompt does not work without a TTY; use the variable your container defines).

**Test a restore every quarter** (extract into a scratch directory with `--strip-components` or `cd` to a temp dir, then check the data and that the DB dump loads). An untested backup is not a backup.

## Resources
- [https://github.com/luispabon/borg-s3-home-backup/blob/master/borg-backup.sh](https://github.com/luispabon/borg-s3-home-backup/blob/master/borg-backup.sh)
- [https://github.com/DoTheEvo/selfhosted-apps-docker/tree/master/borg_backup](https://github.com/DoTheEvo/selfhosted-apps-docker/tree/master/borg_backup)