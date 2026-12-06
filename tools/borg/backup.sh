#!/bin/bash
#
# Borg backup of the Docker data directories, mirrored to S3.
#
# NEW REPOS (recommended): initialise an ENCRYPTED repo and create the passphrase file
#   install -d -m 700 /root/.config/borg
#   (umask 077; openssl rand -base64 48 > /root/.config/borg/passphrase)
#   BORG_PASSCOMMAND="cat /root/.config/borg/passphrase" \
#     borg init --encryption=repokey-blake2 /var/borg/repository
#   BORG_PASSCOMMAND="cat /root/.config/borg/passphrase" \
#     borg key export /var/borg/repository /root/borg-key-backup.txt
#   -> store passphrase AND exported key OFFLINE (password manager). Without them the backups
#      are unrecoverable.
#
# LEGACY REPOS (--encryption=none) keep working unchanged: the passphrase file is simply absent
# (or ignored by borg). See readme.md for the migration to an encrypted repo.
#
# Requires borg >= 1.2 and < 2 (borg compact, REPO::ARCHIVE syntax). Borg 2.x is not compatible.

set -Eeuo pipefail
umask 077

# -----------------------------------------------

# Paths to back up (bash array, add more entries as needed).
# /etc can be added once the repo is encrypted (it contains secrets).
BACKUP_THIS=('/var/docker')
# BACKUP_THIS=('/var/docker' '/etc')
REPOSITORY='/var/borg/repository'
LOGFILE='/var/borg/borg.log'
S3_BUCKET=
S3_PROFILE=default

# Optional: passphrase file (used only if it exists) and pre-backup hooks directory
PASSPHRASE_FILE='/root/.config/borg/passphrase'
HOOKS_DIR='/var/borg/hooks/pre.d'
LOCKFILE='/run/lock/borg-backup.lock'

# -----------------------------------------------

: "${S3_BUCKET:?S3_BUCKET is empty, set it at the top of $0}"
: "${S3_PROFILE:?S3_PROFILE is empty, set it at the top of $0}"
: "${REPOSITORY:?REPOSITORY is empty}"
: "${LOGFILE:?LOGFILE is empty}"
if [[ "${#BACKUP_THIS[@]}" -eq 0 ]]; then
    echo "BACKUP_THIS is empty, nothing to back up" >&2
    exit 1
fi
if [[ ! -d "$REPOSITORY" ]]; then
    echo "Repository $REPOSITORY not found, initialise it first (see header)" >&2
    exit 1
fi

# From here on everything (script and tools) is appended to the log
mkdir -p "$(dirname "$LOGFILE")"
exec >>"$LOGFILE" 2>&1

log() {
    printf '%s | %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"
}

alert() {
    # Send the log tail to root (aliased to an admin mailbox) if mail is available
    if command -v mail >/dev/null 2>&1; then
        tail -n 100 "$LOGFILE" |
            mail -s "[borg] backup FAILED on $(hostname)" root || true
    fi
}

fail() {
    log "FAILED: $* - aborting, S3 sync NOT executed"
    alert
    exit 1
}

on_error() {
    fail "unexpected error (exit code $1) at line $2"
}
trap 'on_error "$?" "$LINENO"' ERR

# Single instance: overlapping runs must never sync a half-written repository
exec 9>"$LOCKFILE"
if ! flock -n 9; then
    log "Another backup is already running, exiting"
    exit 1
fi

# Passphrase is read from a file by borg itself, never stored in the script/crontab/args
if [[ -f "$PASSPHRASE_FILE" ]]; then
    BORG_PASSCOMMAND="cat $(printf '%q' "$PASSPHRASE_FILE")"
    export BORG_PASSCOMMAND
fi

# borg 1.x default; set explicitly so a 'modern' value in the environment (rc 100-127 for
# warnings, 3-99 for errors) cannot change the rc 1 / rc >= 2 handling below
export BORG_EXIT_CODES=legacy

WARNINGS=0

# Run a borg command: rc 0 ok, rc 1 warning (continue), rc >= 2 failure
run_borg() {
    local rc=0
    "$@" || rc=$?
    if [[ "$rc" -eq 1 ]]; then
        WARNINGS=1
        log "WARNING: '$2' finished with warnings (rc 1)"
    elif [[ "$rc" -ge 2 ]]; then
        fail "'$2' failed (rc $rc)"
    fi
}

log "Starting Backup and Prune"

# OPTIONAL PRE-BACKUP HOOKS (e.g. database dumps), a failing hook aborts the run
if [[ -d "$HOOKS_DIR" ]]; then
    log "Running pre-backup hooks from $HOOKS_DIR"
    run-parts --exit-on-error "$HOOKS_DIR" || fail "pre-backup hook failed"
fi

# CREATES NEW ARCHIVE IN PRESET REPOSITORY
log "Creating archive"
run_borg borg create --lock-wait 600 --stats --show-rc          \
    --compression zstd                          \
    --one-file-system                           \
    --exclude-caches                            \
    --exclude-if-present '.nobackup'            \
    "$REPOSITORY::{now:%s}"                     \
    "${BACKUP_THIS[@]}"

# DELETES ARCHIVES NOT FITTING KEEP-RULES
log "Pruning archives"
run_borg borg prune --lock-wait 600 -v --list --show-rc "$REPOSITORY" \
    --keep-within=2d                            \
    --keep-daily=7                              \
    --keep-weekly=4                             \
    --keep-monthly=6                            \
    --keep-yearly=0

# COMPACT THE REPOSITORY TO SAVE SPACE
log "Compacting repository"
run_borg borg compact --lock-wait 600 -v --show-rc "$REPOSITORY"

# BACKUP REPO TO S3 (only reached if create, prune and compact succeeded)
log "Starting to backup repo to S3"
aws s3 sync "$REPOSITORY" "s3://$S3_BUCKET" --profile="$S3_PROFILE" --delete ||
    fail "aws s3 sync failed"

if [[ "$WARNINGS" -eq 1 ]]; then
    log "Done (with borg warnings, see above)"
else
    log "Done"
fi
echo '------------------------------'

# --- Useful commands ---

# setup above ignores directories containing '.nobackup' file
# make '.nobackup' imutable using chattr to prevent accidental removal
#   touch .nobackup
#   chattr +i .nobackup

# in the repo folder, to list available backups:
#   borg list .
# (encrypted repo: prefix with BORG_PASSCOMMAND="cat /root/.config/borg/passphrase")
# to mount one of them:
#   borg mount .::1584472836 ~/temp
# to umount:
#   borg umount ~/temp
# to delete single backup in a repo:
#   borg delete .::1584472836
