# Outline (aka Brain)

## Installation
Feed the `docker-compose.yml` to Portainer and define the variables listed in `.env`:
- `TRAEFIK_HOST`, `SECRET_KEY`, `UTILS_SECRET` (`openssl rand -hex 32`), `DATABASE_PASSWORD` (letters and numbers only).
- S3 storage (`AWS_*`, all required, see [S3 bucket](#s3-bucket)). Outline stores attachments in S3 by default (`FILE_STORAGE=s3`), nothing is written to the container.
- Login: Google (`GOOGLE_CLIENT_ID`/`GOOGLE_CLIENT_SECRET`, Google Workspace only, redirect URI `https://<TRAEFIK_HOST>/auth/google.callback`) and/or SMTP e-mail sign-in (`SMTP_*`). At least one provider is needed, otherwise nobody can sign in.
- `DEFAULT_LANGUAGE` (locale code, default `it_IT`).
- Create the data folder `/var/docker/outline/volumes/postgres`.

### Existing deployments
- `DATABASE_USER` and `DATABASE_NAME` are no longer in `.env`: the compose defaults both to `outline`. If your Portainer stack already defines them they keep overriding the defaults, so nothing to do; never change them on an initialised database.
- Variables now fixed or removed in the compose (they were set to Outline's defaults, or are no longer used): `NODE_ENV`, `PORT`, `FORCE_HTTPS`, `WEB_CONCURRENCY`, `LOG_LEVEL`, `CDN_URL`, `RATE_LIMITER_*`, `AWS_S3_ACL`. Remove them from the Portainer variables (`PGSSLMODE` and `ENABLE_UPDATES` stay fixed in the compose). No behaviour change.
- The `AWS_*` variables (except `AWS_S3_ACCELERATE_URL` and `AWS_S3_FORCE_PATH_STYLE`) are now required: a stack missing one refuses to deploy. Google and SMTP variables stay optional and an unset one is passed as empty (disabled).
- `SMTP_TLS_CIPHERS` was removed from the recipe. Outline 1.13.0 still supports it, but only with `SMTP_SECURE=true` (port 465); to use it, add `- SMTP_TLS_CIPHERS=${SMTP_TLS_CIPHERS}` to the `outline` environment.
- `MAXIMUM_IMPORT_SIZE` (deprecated) was replaced by `FILE_STORAGE_IMPORT_MAX_SIZE`: it limits document imports only; workspace imports are limited by `FILE_STORAGE_UPLOAD_MAX_SIZE` (25 MB).
- The `redis.conf` mount was removed (the file was never in the repo and relative mounts do not work in Portainer): Redis runs with its defaults, fine for Outline's cache and queues.

## S3 Bucket
Outline needs a special configuration of the S3 bucket. Inside the `cors.json` you will find this configuration, so you just need to tweak the domain name and then configure your bucket. This is a provider-dependant configuration so follow the documentation of your provider.

For scaleway

1. Install and configure awscli as per [Amazon documentation](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html). Since AWS CLI 2.23 default integrity checksums are sent and many S3-compatible providers reject them; the two `*_checksum_*` lines in the example config below restore the previous behaviour ([docs](https://docs.aws.amazon.com/cli/latest/userguide/cli-configure-files.html)).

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

2. Set the bucket CORS configuration
```bash
aws s3api put-bucket-cors --bucket BUCKETNAME --cors-configuration file://cors.json
```

## Upgrading from 1.1.0
Outline 1.12.0 compacted all migrations older than 1.3.0, so databases created by older versions fail to migrate. Upgrade in two steps:

1. Set the image to `outlinewiki/outline:1.10.1`, deploy and wait for the migrations to finish (check the container logs).
2. Set the image to `outlinewiki/outline:1.13.0` and redeploy.

Back up PostgreSQL first (`pg_dump`). Redis was bumped from 7.0.9 to 8.12.1 (it only holds cache/queues). PostgreSQL stays on 15.

## Upgrading PostgreSQL / base image
This applies to every PostgreSQL minor upgrade, and especially to base-image changes that bring a different glibc (e.g. `postgres:15.2`, glibc 2.31, to `postgres:15.20`, glibc 2.41): the collation of the existing indexes may no longer match.

1. Take a dump first (see [Backup](#backup)).
2. Before users write any data, stop Outline, run REINDEX and refresh the collation version in **every connectable database**, then start Outline (replace `<stack>` with your stack name):

```bash
docker stop <stack>-outline-1
docker exec <stack>-postgres-1 sh -c '
  for db in $(psql -U "$POSTGRES_USER" -d postgres -Atc "select datname from pg_database where datallowconn"); do
    psql -U "$POSTGRES_USER" -d "$db" -c "REINDEX DATABASE \"$db\";" -c "ALTER DATABASE \"$db\" REFRESH COLLATION VERSION;"
  done'
docker start <stack>-outline-1
```

See also [Upgrading database images](../README.md#upgrading-database-images).

## Security
- SMTP: with `SMTP_SECURE=false` (port 587, STARTTLS) Outline does not verify the server certificate (`rejectUnauthorized: false`). Use port 465 with `SMTP_SECURE=true` for certificate verification.
- PostgreSQL has no TLS and lives on the private `outline` network; Outline connects with `PGSSLMODE=disable`.

## Backup
Back up PostgreSQL with a pre-backup hook of the [borg tool](../../tools/borg/readme.md#database-consistency-pre-backup-hooks) with these values: `CONTAINER=<stack>-postgres-1`, and `pg_dumpall` run as `$POSTGRES_USER` inside the container (the hook example already does this).
