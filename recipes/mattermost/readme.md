# Mattermost (Mostlymatter)

This recipe runs [Mostlymatter](https://framagit.org/framasoft/framateam/mostlymatter), a Framasoft fork of Mattermost without the user and message-history limits, with Google sign-in through the [`mattermost-oidc`](https://github.com/server-camp/mattermost-oidc-plugin) plugin.

## How it works
Mostlymatter only changes the server binary. Framasoft does not modify the web client, does not build `mmctl` and publishes no container image, only signed Linux binaries at <https://packages.framasoft.org/projects/mostlymatter/>, built from the matching upstream tag (`vX.Y.Z-limitless`).

The two custom images are built by a GitHub Actions workflow from `recipes/mattermost/Dockerfile` (Mostlymatter) and from the plugin's git repository (mobile bridge), and pushed to `ghcr.io/dartmoon-io`; nothing is downloaded by hand. The stack itself (`docker-compose.yml`, deployed through Portainer) has no `build:` section: it only pulls and runs those images. Tested: building the Dockerfile with `docker build --no-cache --platform linux/amd64` ran and passed the signature and checksum checks, and the resulting `/mattermost/bin/mattermost` and plugin bundle were byte-identical (SHA-256) to the image previously deployed and verified in production; the workflow passes `actionlint` (with shellcheck). Not tested yet: running the workflow on GitHub, pushing to GHCR, and Portainer pulling from a private GHCR package.

| Service | What it is |
| --- | --- |
| `mattermost` | Image `ghcr.io/dartmoon-io/mostlymatter:<Mattermost version>-<build>`, built from `recipes/mattermost/Dockerfile` and pulled from the registry. A first stage downloads the Mostlymatter binary and checks its minisign signature with Framasoft's public key, including that the signed file name is the requested version. It also downloads the `mattermost-oidc` plugin release and checks its SHA-256. The final stage starts from the official `mattermost/mattermost-enterprise-edition` image of the **same version** (web client, `mmctl`, healthcheck, prepackaged plugins, `/mattermost` layout), replaces `/mattermost/bin/mattermost` and adds a static busybox, the plugin bundle under `/opt/oidc/` and the entrypoint. A wrong signature or checksum, or a missing download, fails the build, so nothing is pushed and the running container is left untouched. |
| `mobile-bridge` | The plugin's proxy for the native mobile apps: image `ghcr.io/dartmoon-io/mostlymatter-mobile-bridge:<plugin version>-<build>`, built by the workflow from the plugin's release commit and pulled from the registry. Traefik sends it only two kinds of request (see [Mobile app](#mobile-app)). |
| `postgres` | PostgreSQL 16. |

**Plugin installation.** Mattermost refuses unsigned prepackaged plugins, but it installs at startup any bundle found in its file store (`data/plugins/<id>.tar.gz`). The image therefore starts with a small entrypoint (`/opt/oidc/entrypoint`, run by a static busybox copied from the build stage). The entrypoint copies the bundled plugin file to `data/plugins/mattermost-oidc.tar.gz` when the file there differs, then runs the image's usual command (`/mattermost/bin/mattermost`). This works only with the default local file storage. With S3-compatible file storage (`FileSettings.DriverName=amazons3`), Mattermost installs plugin bundles at startup from the bucket's `plugins/` prefix (`syncPlugins` in `server/channels/app/plugin.go`), not from the local `data/plugins`, so the entrypoint's copy has no effect: the log line `mattermost-oidc bundle placed in the file store` then only means the local copy, and the entrypoint does not put the bundle back if it is removed. Install the verified bundle once instead:
1. Extract it from the image and check it against `OIDC_PLUGIN_SHA256` in the Dockerfile: `cid=$(docker create ghcr.io/dartmoon-io/mostlymatter:<tag>); docker cp $cid:/opt/oidc/mattermost-oidc.tar.gz .; docker rm $cid; sha256sum mattermost-oidc.tar.gz`.
2. Copy it to `s3://<bucket>/plugins/mattermost-oidc.tar.gz` (any S3 client, with Mattermost's credentials) and restart the container. Mattermost installs the plugin, disabled (tested with the official 12.1.1 binary: `mattermost-oidc` 0.8.1 installed this way, and it stayed installed on Mostlymatter). No `.sig` file is needed while `PluginSettings.RequirePluginSignature=false`.
3. Alternative: enable `PluginSettings.EnableUploads` temporarily and upload the bundle in the System Console. `mmctl --local plugin add` is refused with HTTP 501 while uploads are disabled (`api4/plugin.go`). Disable uploads again afterwards.

To upgrade the plugin with S3, repeat the steps with the new bundle.

Versions are pinned in two places. In `recipes/mattermost/Dockerfile`, the ARG defaults `MOSTLYMATTER_VERSION`, `OIDC_PLUGIN_VERSION`, `OIDC_PLUGIN_SHA256` and `IMAGE_BUILD` set the Mostlymatter version, the plugin version, the plugin checksum and the image build number. In `.github/workflows/mattermost-images.yml`, the `env` values `BRIDGE_VERSION`, `BRIDGE_COMMIT` and `BRIDGE_BUILD` set the bridge's plugin release, its commit and its build number. Tags are `<version>-<build>`: `mostlymatter:<MOSTLYMATTER_VERSION>-<IMAGE_BUILD>` and `mostlymatter-mobile-bridge:<BRIDGE_VERSION>-<BRIDGE_BUILD>`. The build number counts the images of one version: bump it for any other change (for the Mostlymatter image, a plugin update; for both, a rebuild such as a patched base image), and reset it to 1 with a new version. The plugin version is not in the tag; it is in the image description label. `docker-compose.yml` repeats the two image tags, which must match. The registry, `ghcr.io/dartmoon-io`, is written in the two image lines of `docker-compose.yml`. Service names, volumes, database settings, environment variables, networks and the `mattermost-secure` Traefik router are the same as in the official Mattermost recipe. The official image is published for `linux/amd64` only, so the stack needs an amd64 host, and both images are built for `linux/amd64` only.

Portainer pulls the two custom images from the registry like any other image (default pull policy: only when the image is missing on the host), and *Re-pull image and redeploy* works for all images of the stack. The Docker host needs outbound HTTPS only to the registry; the build, which needs `packages.framasoft.org`, Docker Hub and GitHub, runs on the CI runner. Image tags are immutable by convention: to ship a change, bump the tag; rebuild an existing tag only to repair a broken push.

**Why the build is not part of the stack.** Portainer Edge agent environments cannot build: deploying a compose with `build:` sections to a Portainer 2.45.4 Edge agent environment failed before any container was touched (`compose build operation failed: listing workers: ... http2: frame too large`). Deploying a compose without `build:` sections worked on that Edge environment. Building inside the stack (an earlier version of this recipe) was tested only on environments where Portainer talks to the Docker socket directly. This is why the stack pulls prebuilt images, built in CI, with a [host-build fallback](#image-registry-github-actions) for setups without a registry.

### Image registry (GitHub Actions)
1. The workflow pushes to `ghcr.io/<owner>`, where `<owner>` is the lowercased owner of the repository it runs in: `ghcr.io/dartmoon-io` for this repository, which is the registry in `docker-compose.yml`. The packages are private, so a fork builds its own images and changes the registry in the two image lines of `docker-compose.yml` to its `ghcr.io/<owner>` (lowercase).
2. `.github/workflows/mattermost-images.yml` builds two images for `linux/amd64` and pushes them:
   - `mostlymatter:<MOSTLYMATTER_VERSION>-<IMAGE_BUILD>` from `recipes/mattermost/Dockerfile` (the tag is computed from the Dockerfile's ARG defaults);
   - `mostlymatter-mobile-bridge:<BRIDGE_VERSION>-<BRIDGE_BUILD>` from the plugin's git repository at `BRIDGE_COMMIT` (all three are set in the workflow's `env`).
3. Triggers: a push to `main` that touches the Dockerfile or the workflow, and a manual run (*Actions > Build and publish Mattermost images > Run workflow*). Pull requests build without pushing.
4. Tag rule: it pushes only tags that are not in the registry yet, so a published tag is never overwritten. A manual run with the `rebuild` input overwrites them, only to repair a broken push. The job summary lists the results and the digests of the pushed images.
5. Its actions are pinned by commit SHA, and the job has only the `contents: read` and `packages: write` permissions.
6. New GHCR packages are private by default; keep them private. The image is derived from the `mattermost/mattermost-enterprise-edition` image, whose licence may not allow redistributing it publicly.
7. Portainer must be able to pull the private packages: add the registry in Portainer (*Registries > Add registry*, `ghcr.io`, a GitHub username and a personal access token with only the `read:packages` scope; Portainer offers a GitHub registry type, or use a custom registry) and make sure the environment is allowed to use it. The menus differ between Portainer versions.
8. Host fallback, without a registry: on the Docker host, in a checkout of this repository, build both images with the tags the compose expects (the registry of the image lines in `docker-compose.yml`, and the bridge version, commit and build from the workflow):

   ```bash
   docker build --platform linux/amd64 -t ghcr.io/dartmoon-io/mostlymatter:<tag> recipes/mattermost
   docker build --platform linux/amd64 -t ghcr.io/dartmoon-io/mostlymatter-mobile-bridge:<tag> 'https://github.com/server-camp/mattermost-oidc-plugin.git#<commit>:mobile-bridge'
   ```

   With the images present locally, the stack does not pull them; do not use *Re-pull image and redeploy*, which would try to pull them from a registry that does not have them. A build fails without changing anything if a signature, checksum or download is wrong.

## What changes compared to official Mattermost
In 12.1.1, an official enterprise-edition image without a license runs as **Mattermost Entry**: an automatic license that unlocks some enterprise features and caps the message history at 10,000 posts. Mostlymatter is built as Team Edition (`BUILD_ENTERPRISE=false`), so no license and no Entry apply, and the user limits come from the patched constants in `server/channels/app/limits.go`. Values reported by `GET /api/v4/limits/server` on the same 12.1.1 database:

| | Official image (Entry) | Mostlymatter 12.1.1 |
| --- | --- | --- |
| `maxUsersLimit` / `maxUsersHardLimit` | `0` / `0` (no user cap) | `5000000` / `10000000` (Team Edition default: 200 / 250) |
| `postHistoryLimit` | `10000` (older posts become inaccessible) | `0` (no limit) |
| `BuildEnterpriseReady` | `true` | `false` |

Trade-offs:
- **Mattermost Entry enterprise features are lost.** Any feature that needs a license or Entry stops working. One example is the prepackaged **Playbooks** plugin: it stays disabled, and every start logs `Unable to activate plugin ... this plugin requires a professional license or higher`. The error is harmless.
- **Mattermost's restricted Guest role is not available:** guest invites and demotion need a license (`api4/team.go`, `api4/user.go`). External users are regular members; see [External users](#external-users-with-emailpassword).
- **Mobile push moves to Mattermost's test push service.** Without a license, the server rewrites `EmailSettings.PushNotificationServer` in `config.json` at startup, from the hosted service `https://global.push.mattermost.com` to the test service `https://push-test.mattermost.com` (TPNS). It logs `Automatically switched push notification server based on license entitlement` (`server/channels/app/push_notification_server.go`). Mattermost offers TPNS without an SLA. If mobile push matters, test it after the switch. The alternative is a self-hosted push proxy, which needs custom-built mobile apps.
- **Built-in SSO is not available.** Google, Office 365, OpenID Connect, SAML and LDAP are compiled only into enterprise builds (`server/enterprise/external_imports.go`), and Mostlymatter has none of them (a configured built-in Google login returns HTTP 501). The GitLab provider is compiled in, but its login button needs a license. Framasoft does not plan to restore SSO (README, issues #4 and #10). This recipe therefore uses the [`mattermost-oidc` plugin](#google-sso-oidc-plugin).
- Server strings are renamed to "Mostlymatter" (CLI help, some log messages). The startup log line still reads `Current version is 12.1.1 (<build>/...)`.
- Framasoft keeps the fork deliberately minimal ("has not time or competences to create or maintain a fork heavier than that"). Binaries follow upstream releases with some delay (the 12.1.1 binary appeared one day after the upstream build): check the [tags](https://framagit.org/framasoft/framateam/mostlymatter/-/tags) before planning an upgrade. In the test, the prepackaged Calls and AI (Agents) plugins were enabled; Calls media over `8443/udp` was not tested.

Sources: [README](https://framagit.org/framasoft/framateam/mostlymatter/-/blob/master/README.md), [`limitless.patch` at `v12.1.1-limitless`](https://framagit.org/framasoft/framateam/mostlymatter/-/blob/v12.1.1-limitless/limitless.patch), [build procedure](https://framagit.org/framasoft/framateam/mostlymatter/-/blob/master/MOSTLYMATTER_HOW_TO.md), [packages and signing key](https://packages.framasoft.org/projects/mostlymatter/).

## Installation
1. Create the data folders. The Mattermost container runs as UID 2000:

   ```bash
   sudo mkdir -p /var/docker/mattermost/volumes/{config,data,logs,plugins,client-plugins,postgres}
   sudo chown -R 2000:2000 /var/docker/mattermost/volumes/{config,data,logs,plugins,client-plugins}
   ```

2. Fill `.env` values (`TRAEFIK_HOST`, `DATABASE_PASSWORD`, `TZ`, and `OIDC_CLIENT_SECRET` once the [Google client](#1-google-oauth-client) exists). `DATABASE_USER` and `DATABASE_NAME` are no longer in `.env`: the compose defaults both to `mattermost`; stacks that still define them in Portainer keep working (never change them on an initialised database). `TZ` falls back to `UTC` when empty. Port `8443/udp` is published for Mattermost Calls (its default RTC port): open it in UFW if you use calls (UDP cannot go through the Cloudflare proxy; clients must reach the host directly, otherwise set the Calls plugin "ICE Host Override" to the server's public hostname or IP).
3. Publish the images: run the workflow (push to `main`, or run it manually), and check that the two packages exist and are private. Add the registry credential in Portainer (see [Image registry](#image-registry-github-actions)). Without a registry, build the images on the host instead (host fallback in the same section).
4. Deploy `docker-compose.yml` via Portainer. It fails if an image cannot be pulled: wrong registry in the image lines, missing registry credential, or a tag that is not published (or not built on the host).
5. Open `https://<TRAEFIK_HOST>` and create the first account: it becomes the system admin, and it is the local [break-glass admin](#2-mattermost-settings).
6. Run the [checks](#verify-mostlymatter), then set up [Google SSO](#google-sso-oidc-plugin).

## Migrating an existing deployment to Mostlymatter
The switch replaces the server binary at the **same version**. It does not change the database. It was rehearsed on a restored copy of a production database (more than 10,000 posts, about 1,100 attachments, file store copied to local storage, isolated `--internal` Docker network): official 12.1.1, then Mostlymatter 12.1.1, then official 12.1.1 again. `db_migrations` stayed unchanged (234 rows, version 242) throughout, the healthcheck passed in about 30 seconds each time, and attachments downloaded through the API were identical (SHA-256) to the file store copy. An earlier local test on a small database gave the same schema result. The rehearsal did not cover SSO, mobile push, Calls or the web client.

Portainer may also recreate the `postgres` container when it updates the stack, although its compose section is unchanged (observed once, cause not determined). Plan a short downtime for the whole stack, and stop the app before the final dump anyway.

Prerequisites:
- The deployment already runs the official image at the version pinned here (`12.1.1`). If it is older, first upgrade it with the official image (see [Upgrading from 11.1 to 12.1](#upgrading-from-111-to-121)), validate it, and only then switch. Do not combine a version upgrade with the switch: the version upgrade is the step that cannot be rolled back with an image change.
- No built-in SSO login and no feature that needs Mattermost Entry or a license, such as Playbooks. Mobile push through Mattermost's test service is acceptable (see [What changes](#what-changes-compared-to-official-mattermost)). The history limit is applied when posts are read and does not delete them. In the rehearsal, the oldest post returned HTTP 403 on the official image (`postHistoryLimit` 10000), HTTP 200 on Mostlymatter (`postHistoryLimit` 0) and HTTP 403 again after the rollback.
- The `config`, `data`, `logs`, `plugins` and `client-plugins` folders are owned by UID 2000 (they are on a working official deployment).

Steps:
1. **Prepare and back up.** Everything up to the last bullet runs while the app is still serving.
   - Make sure the images for the target tags are in the registry, or built on the host (see [Installation](#installation) step 3). This does not touch the running stack and keeps the downtime short.
   - Copy `/var/docker/mattermost/volumes/{config,data,plugins,client-plugins}`. Keep the pre-switch `config/config.json`: the switch rewrites its push server setting.
   - With S3-compatible file storage, also copy the bucket (versioning may be off), for example `aws s3 sync s3://<bucket>/ <backup dir>/` with Mattermost's own credentials, to a place outside the storage being changed. Then put the plugin bundle in the bucket (see *Plugin installation* in [How it works](#how-it-works)); it is installed, disabled, at the next start.
   - Save the stack's environment variables from Portainer.
   - Record the schema state and the push server for comparison: `docker exec <stack>-postgres-1 sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Atc "SELECT count(*), max(version) FROM db_migrations;"'` and `sudo grep PushNotificationServer /var/docker/mattermost/volumes/config/config.json`.
   - Save the current error lines as a baseline: `docker logs <stack>-mattermost-1 2>&1 | grep '"level":"error"' | sort -u > ~/mattermost-errors-before.txt`.
   - Last, right before step 2: stop the app (`docker stop <stack>-mattermost-1`) so that nothing is written, then take a database dump, readable by root only: `sudo sh -c 'umask 077; docker exec <stack>-postgres-1 sh -c "pg_dumpall -U \$POSTGRES_USER" > /var/docker/mattermost/pre-mostlymatter.sql'`. With S3-compatible storage, run the bucket sync once more. If the stack update in step 2 fails before it replaces the container (a missing image or a failed pull also fails at that point), `docker start <stack>-mattermost-1` brings the unchanged official container back; otherwise follow [Rollback](#rollback).
2. In Portainer, update the stack with this recipe's `docker-compose.yml` and add `OIDC_CLIENT_SECRET` (it may stay empty until Google SSO is set up) to the stack variables. Keep the other environment variables as they are. If Portainer asks, select the registry credential. Redeploy: Portainer recreates `mattermost` and starts `mobile-bridge`. It may also recreate `postgres`, so expect a short downtime of the whole stack.
3. Run the [checks](#verify-mostlymatter), then test existing channels, messages, files, Calls and (if used) mobile push.

Coming from an earlier version of this recipe that bind-mounted a binary from `/var/docker/mattermost/bin/`: deploy the new compose the same way, then delete that folder.

### Verify Mostlymatter
- Health: `docker inspect --format '{{.State.Health.Status}}' <stack>-mattermost-1` returns `healthy` (about 30 seconds after the start).
- Build: `curl -s 'https://<TRAEFIK_HOST>/api/v4/config/client?format=old' | grep -o '"BuildEnterpriseReady":"[a-z]*"'` returns `"BuildEnterpriseReady":"false"` (`"true"` means the official binary is running). `docker exec <stack>-mattermost-1 mmctl --local system version` shows the same version as the image tag.
- Limits: with a system admin token, `curl -s -H "Authorization: Bearer <token>" https://<TRAEFIK_HOST>/api/v4/limits/server` returns `"maxUsersLimit":5000000` and `"postHistoryLimit":0`.
- Plugin bundle: `docker exec <stack>-mattermost-1 mmctl --local plugin list` lists `mattermost-oidc` with the pinned version (disabled until you [enable it](#3-enable-and-configure-the-plugin)). With local file storage, the first log line on the first start of a new image is `mattermost-oidc bundle placed in the file store`. With S3-compatible storage the plugin appears only after the bundle is in the bucket's `plugins/` prefix (see *Plugin installation*), and that log line only refers to the local copy.
- Migration only:
  - Schema: the `db_migrations` query from step 1 returns the same values as before the switch.
  - Push: `sudo grep PushNotificationServer /var/docker/mattermost/volumes/config/config.json` shows `https://push-test.mattermost.com` if it was `https://global.push.mattermost.com` before.
  - Logs: compare `docker logs <stack>-mattermost-1 2>&1 | grep '"level":"error"' | sort -u` with the baseline from step 1. These new errors are expected: `Failed to install prepackaged plugin` and `Unable to activate plugin` for Playbooks (`this plugin requires a professional license or higher`). Errors that also appear with the official binary, such as `ffmpeg not installed` from the AI plugin, are not caused by the switch.

### Rollback
At the same version, rolling back replaces the binary again. In `docker-compose.yml`, replace the `image` and `platform` lines of the `mattermost` service with `image: mattermost/mattermost-enterprise-edition:12.1.1` and update the stack. The official binary starts on the same database and Mattermost Entry applies again. This was tested on the database copy of the rehearsal: same migration count, data intact, attachments identical, Entry limits back (oldest post HTTP 403 again). No database restore is needed. The `mobile-bridge` service can stay (it only adds the login button while the plugin is enabled and configured) or be removed from the compose; if removed, also delete its container (`docker rm -f <stack>-mobile-bridge-1`), because Portainer does not remove orphan containers unless prune is enabled.

Afterwards, check the push server in `config.json` (or in the System Console, *Environment > Push Notification Server*). In the rehearsal the official binary set it back to `https://global.push.mattermost.com` by itself at startup, but verify it. If it points elsewhere, set it back to the value saved in step 1, or restore the pre-switch `config.json` with the container stopped. The plugin stays installed (from the file store or the bucket) and the bridge keeps running, but Google SSO was tested only on Mostlymatter.

A database restore is needed only if the database changed version, for example after a Mostlymatter upgrade to a newer `X.Y.Z` whose schema migration already ran. In that case either run the official image **at the new version** (same schema, so a binary swap again), or go back to the old version by restoring the dump and the folders from step 1:
1. Stop the stack.
2. Move `/var/docker/mattermost/volumes/postgres` aside (do not delete it) and create an empty folder owned like the old one.
3. Start only `postgres` with the old compose (in Portainer, temporarily comment out the other services) and let it initialise. Then restore: `sudo cat /var/docker/mattermost/pre-mostlymatter.sql | docker exec -i <stack>-postgres-1 sh -c 'psql -U "$POSTGRES_USER" -d postgres'` ("already exists" errors for bootstrap objects are expected).
4. Restore `config`, `plugins` and `client-plugins`, then start the app on the old version. `data` is not restored: it only grows, and files uploaded after the dump are just no longer referenced. Messages posted after the dump are lost.

## Upgrading
### Mostlymatter
1. Wait until Framasoft publishes the binary for the target version on the [packages page](https://packages.framasoft.org/projects/mostlymatter/). Until then the build fails at the download, nothing is pushed, and the running stack is not changed.
2. Read the upstream release and upgrade notes (and follow any staged path, as in [Upgrading from 11.1 to 12.1](#upgrading-from-111-to-121)), and take a database dump: schema migrations run at the first start of the new version and cannot be undone.
3. In `recipes/mattermost/Dockerfile`, set the new version in the `MOSTLYMATTER_VERSION` ARG default and reset `IMAGE_BUILD` to `1`, and set the new tag (`<version>-1`) in the `mattermost` service of `docker-compose.yml`. Merge to `main` (or run the workflow) so CI builds and pushes the image (or build it on the host, see [Image registry](#image-registry-github-actions)), then update the stack. Portainer pulls the image and recreates the container.
4. Run the [checks](#verify-mostlymatter).

### OIDC plugin and mobile bridge
Read the plugin's [release notes](https://github.com/server-camp/mattermost-oidc-plugin/releases) first: it controls who can log in. Get the new bundle's SHA-256 from the release page, or with `gh api repos/server-camp/mattermost-oidc-plugin/releases/tags/vX.Y.Z --jq '.assets[].digest'`.
1. Plugin: in `recipes/mattermost/Dockerfile`, set the ARG defaults `OIDC_PLUGIN_VERSION` and `OIDC_PLUGIN_SHA256` and bump `IMAGE_BUILD`, and set the new tag in the `mattermost` image of `docker-compose.yml` (for example `12.1.1-1` becomes `12.1.1-2`). Merge to `main` (or run the workflow) so CI builds and pushes, then update the stack. With local file storage, the new image replaces the bundle in the file store at startup and Mattermost installs it (tested with a changed bundle). With S3-compatible storage, also replace the bundle in the bucket (see *Plugin installation*). Check the version with `mmctl --local plugin list`.
2. Bridge: when the release changes the bridge, set `BRIDGE_VERSION` and `BRIDGE_COMMIT` and reset `BRIDGE_BUILD` to `1` in the `env` of `.github/workflows/mattermost-images.yml`, and set the new tag in the `mobile-bridge` image of `docker-compose.yml`. Merge to `main` (or run the workflow), then update the stack.

## Google SSO (OIDC plugin)
Google sign-in uses [`mattermost-oidc`](https://github.com/server-camp/mattermost-oidc-plugin) (Apache-2.0), a community plugin that implements OpenID Connect inside a plugin and creates Mattermost sessions itself. It is not affiliated with Mattermost or Framasoft, and it is a young project (first release 2026). Version `0.8.1` was security-reviewed from source and tested end-to-end on Mostlymatter 12.1.1 with a local OpenID provider (web login, account creation, domain restriction, linking, mobile handoff, restart). It was not tested against Google itself or with a real mobile device.

The image installs the plugin and the stack runs the mobile bridge; the steps below configure them. Until the plugin is enabled and configured, the login page and the mobile app show only the email/password login.

Behaviour to know:
- **Access control is up to you.** The plugin has no domain allowlist, and it ignores `TeamSettings.EnableUserCreation` and `EmailSettings.EnableSignUpWithEmail` (it creates users through the plugin API, which skips those checks). What does block outsiders: a Google consent screen of type **Internal**, `TeamSettings.RestrictCreationToDomains` (tested: refused with HTTP 400), the team's allowed domains, or `AutoCreateAccounts=false`.
- **Mattermost MFA is bypassed** for plugin logins: enforce 2-Step Verification in Google.
- **Suspending a Google account does not end its Mattermost sessions.** When someone leaves, deactivate them in Mattermost too.
- Users created by the plugin have no Mattermost password, and *Forgot password* refuses them ("Unable to reset password for SSO accounts."). An admin can still set a password (*System Console > Users*, or `docker exec <stack>-mattermost-1 mmctl --local user change-password <user> --password '<new>'`). That turns the account into a normal email/password account (tested), which is the way back if the plugin is ever removed. The plugin keeps its own link from the Google account to the user, so Google login may keep working too: deactivate the user to fully cut off access.
- The plugin is unsigned: `PluginSettings.RequirePluginSignature` must stay `false` (the default). Plugin uploads stay disabled: the bundle arrives through the file store.
- The issuer must be HTTPS (Google's is). On an empty database the first account the plugin creates becomes system admin, so create the admin first ([Installation](#installation) step 5).

### 1. Google OAuth client
In the Google Cloud console of your Workspace organisation:
1. *OAuth consent screen*: user type **Internal**, so only accounts of your organisation can sign in. With **External**, any Google account could sign up unless the Mattermost domain restriction below stops it. A personal Gmail domain cannot be restricted that way: there, set `AutoCreateAccounts=false` and create the accounts beforehand.
2. *Credentials > Create credentials > OAuth client ID*, type **Web application**, authorized redirect URI `https://<TRAEFIK_HOST>/plugins/mattermost-oidc/oauth2/callback`.
3. Put the client secret in the stack variable `OIDC_CLIENT_SECRET` and redeploy. The compose passes it as `MM_OIDC_CLIENT_SECRET`, which the plugin reads at startup and prefers over its setting, so the secret stays out of the database.

### 2. Mattermost settings
First, keep one local system admin, with an email outside the Google domain and MFA enrolled, as a break-glass account if Google or the plugin fails. Create it **before** the domain restriction below: the restriction applies to every account creation, including by admins and `mmctl`.

Then set these with `docker exec <stack>-mattermost-1 mmctl --local config set <key> <value>` (or the System Console):

| Setting | Value | Why |
| --- | --- | --- |
| `TeamSettings.RestrictCreationToDomains` | `yourdomain.ext` | The check that refuses accounts outside your domain (with external users, see below) |
| `TeamSettings.EnableOpenServer` | `false` (the default) | Joining teams needs an invite |
| `EmailSettings.EnableSignUpWithEmail` | `false` | No local self sign-up (local sign-in stays available) |
| `ServiceSettings.EnableMultifactorAuthentication` | `true` | Lets local accounts enrol MFA. To require it, also set `ServiceSettings.EnforceMultifactorAuthentication=true`, but only after the break-glass admin has enrolled |
| `ServiceSettings.SessionLengthWebInHours` / `SessionLengthMobileInHours` | `168` | Limits how long a plugin session (web, mobile) survives a Google suspension |

Also set each team's allowed domains (*Team Settings > Access*) to your domain.

#### External users with email/password
Google SSO and email/password login work side by side: local accounts keep logging in with their password. The settings above must then change, because the domain restriction applies to **every** account creation (tested: an admin cannot create `ext@partner.ext` while it is set):
- Leave `TeamSettings.RestrictCreationToDomains` empty, or list your domain plus the external domains you accept (comma-separated). The **Internal** Google consent screen is then what stops outsiders from signing in with Google, so it is mandatory in this setup.
- Leave the teams' allowed domains empty, or include the external domains.
- Create external accounts as admin (works with `EmailSettings.EnableSignUpWithEmail=false`; tested). Alternatively, set it to `true` with `TeamSettings.EnableOpenServer=false`, so that external users can sign up only through a team invite link (tested: HTTP 501 when sign-up is off, 201 when on). Regenerate the invite link if it leaks.
- External users are regular members (the Guest role needs a license), so give them a separate team or private channels.
- `ServiceSettings.EnforceMultifactorAuthentication=true` is a good fit here: it applies to the local accounts only, because Google logins bypass Mattermost MFA anyway.

### 3. Enable and configure the plugin
Enable it once (the state is kept in `config.json`): `docker exec <stack>-mattermost-1 mmctl --local plugin enable mattermost-oidc`, or *System Console > Plugins > Plugin Management*. Then, in *System Console > Plugins > OIDC Authentication*:

| Setting | Value |
| --- | --- |
| Enable | `true` |
| Issuer URL | `https://accounts.google.com` |
| Client ID | the OAuth client ID (`….apps.googleusercontent.com`) |
| Client Secret | empty (comes from `OIDC_CLIENT_SECRET`) |
| Scopes | `openid profile email` |
| Button Text | `Log in with Google` |
| Username Claim | `preferred_username` (Google does not send it, so the username is derived from the email address) |
| Email / First Name / Last Name Claim | `email` / `given_name` / `family_name` |
| Position Claim | empty |
| Email Verified Claim | `email_verified` |
| Require Email Verified | `true` |
| Auto-Create Accounts | `true` with an Internal consent screen and the domain restriction; otherwise `false` |
| Auto-Link Existing Accounts by Email | `false` (see below) |
| Update Usernames on Login | `false` |
| Default Team | the slug of the team new users join |

Save, then restart the container (`docker restart <stack>-mattermost-1`). The log must show `OIDC provider initialized successfully` with `pkce=S256`.

Check:
- The login page shows the Google button, and an account of your domain can sign in.
- An account outside the domain is refused with "Authentication Error". The log shows `email does not belong to an accepted domain` or `auto-creation is disabled`.
- A second login reuses the same account.

**Existing email/password users.** They can switch to Google and keep their account (same user, channels and history). Until it is linked, their Google login is refused (`exists but auto-linking is disabled`). To link them, enable *Auto-Link Existing Accounts by Email* (with the email-verified settings above) while they log in with Google once, then disable it again. The test showed the same account linked (no duplicate) and its password login refused afterwards (HTTP 401). Linking matches on email alone, including system admins, so the break-glass admin must use an email outside the Google domain. External users with email/password accounts are not affected: with an Internal consent screen they cannot complete a Google login, so their accounts are never linked and keep their password. To move one person back to a password, an admin sets one (see the plugin notes above).

### Mobile app
The plugin's button appears on web and desktop only. The native mobile app shows an OpenID button only when the server advertises built-in OpenID, and always starts SSO at `/oauth/openid/mobile_login`. The `mobile-bridge` service fills that gap. Its `mobile-bridge-secure` router (priority 100) sends it only:
- `GET /api/v4/config/client` from the mobile app (User-Agent `Mattermost Mobile/`). The bridge returns Mattermost's answer with the OpenID button added, using the plugin's button text and colour, and only while the plugin is enabled and configured.
- `/oauth/openid/mobile_login`, which it redirects into the plugin's login flow.

Everything else, including web and desktop, still goes to Mattermost (rule tested with Traefik v3.8). After the Google login, the plugin hands the session token to the app through the `mmauth://callback` link, as Mattermost's own mobile SSO does.

Check, once the plugin is configured: `curl -s -A 'Mattermost Mobile/2.42.0+1 (iOS; 17; iPhone)' 'https://<TRAEFIK_HOST>/api/v4/config/client?format=old' | grep -o '"EnableSignUpWithOpenId":"[a-z]*"'` returns `"true"`, and the same request with a browser User-Agent returns `"false"`. In the app, the server then shows the Google button. If the bridge is down, mobile apps cannot load the server configuration: it restarts automatically (`unless-stopped`).

## Upgrading from 11.1 to 12.1
Mattermost 12 requires PostgreSQL 15 or newer (v14 is no longer supported and is EOL), so the `postgres` image moves from `14-alpine` to `16.16-alpine`. The data directory is not compatible, so the database is migrated with a dump/restore. Do it in stages with the **official image** (in the `mattermost` service, use `image: mattermost/mattermost-enterprise-edition:<stage version>` instead of the `image` and `platform` lines) and validate after each one. Switch to Mostlymatter only once 12.1.1 runs ([Migrating](#migrating-an-existing-deployment-to-mostlymatter)):

1. **Move PostgreSQL 14 to 16 while the app stays on its old pin (11.1.x).**
   1. Back up `/var/docker/mattermost/volumes/{config,data,postgres}` and stop the app (keep `postgres` running only for the dump).
   2. Dump everything with the old image: `docker exec <stack>-postgres-1 sh -c 'pg_dumpall -U "$POSTGRES_USER"' > /var/docker/mattermost/dump.sql`, then stop it.
   3. Move the old data directory aside, do not delete it: `sudo mv /var/docker/mattermost/volumes/postgres /var/docker/mattermost/volumes/postgres-14`, then create an empty `postgres` folder owned like the old one.
   4. Deploy only `postgres` with the new image and let it initialise (default user and database `mattermost`). The target container must be initialised before the restore.
   5. Restore into it: `docker exec -i <stack>-postgres-1 psql -U <user> -d postgres < /var/docker/mattermost/dump.sql`. "Already exists" errors for bootstrap objects are expected.
   6. Start the app on the old pin and check that it works. Alpine to Alpine means no collation change, so no REINDEX is needed.
2. **Upgrade the app to 11.1.2, validate, then to 12.1.1.** The 12.x schema migration is irreversible, while the dump and restore of step 1 is not: take a fresh backup before the 12.1.1 start.
3. Keep `postgres-14` until everything is verified.

Also review the v12 breaking changes (plugins must be compatible with v12, `atmos/camo` image proxy removed, Slack import API removed): <https://docs.mattermost.com/administration-guide/upgrade/important-upgrade-notes.html>.

## Versions and support
- `12.1.1` is the latest 12.1 patch, and Mostlymatter `v12.1.1` (2026-12-01) is built from it. 12.1 is a feature release (support until 2027-02-15), not an ESR: the current ESR is 11.7 (until 2027-05-15; Mostlymatter also publishes 11.7.x binaries). Plan a bump to the next feature release (or stay on ESR if you prefer fewer upgrades) before the support end date. Sources: <https://docs.mattermost.com/product-overview/mattermost-server-releases.html>.
- `mattermost-oidc` `0.8.1` (commit `8b3fe28`), for the plugin and the bridge. The plugin version and checksum are pinned in the Dockerfile, the bridge version and commit in the workflow.
- PostgreSQL 15+ is required; `16.16-alpine` is the current 16 patch. The `postgres` service runs `read_only` with `tmpfs` on `/tmp` and `/var/run/postgresql` (the data directory is the only writable volume).
- The `mattermost` image is distroless (Debian 12, glibc 2.36, no shell) and ships its own healthcheck (`mmctl system status --local`), which keeps working with Mostlymatter. The Mostlymatter 12.1.1 binary is dynamically linked and needs at most glibc 2.34.
- Removed in this recipe, because the pinned version no longer uses them: `MM_SQLSETTINGS_DRIVERNAME` (PostgreSQL is the default and only driver) and `MM_BLEVESETTINGS_INDEXDIR` plus the `bleve-indexes` volume (Bleve search was retired in v11). The old `/var/docker/mattermost/volumes/bleve-indexes` folder can be deleted after the upgrade; no other action is needed and a stack redeploy restarts the container only.

## Logging
The compose sets `MM_LOGSETTINGS_CONSOLELEVEL=INFO`. Mattermost defaults to DEBUG on the console, which can grow the container logs to several GB; the variable also makes the setting read-only in the System Console. Remove it from the compose to manage the level from the System Console.

## Backup
Back up PostgreSQL with a pre-backup hook of the [borg tool](../../tools/borg/readme.md#database-consistency-pre-backup-hooks) with these values: `CONTAINER=<stack>-postgres-1`, and `pg_dumpall` run as `$POSTGRES_USER` inside the container (the hook example already does this). The images live in the registry, so they need no backup: a rebuilt or restored host just pulls them (with the registry credential in Portainer). Without a registry, a rebuilt or restored host must run the host-build fallback (see [Image registry](#image-registry-github-actions)) before the stack can start. The plugin bundle is in `data/plugins/` with local file storage, or in the bucket's `plugins/` prefix with S3-compatible storage (back up the bucket too).

## Security
- `8443/udp` is only used by Mattermost Calls. Hosts using the UFW + DOCKER-USER firewall scheme block published ports by default: run `sudo ufw allow 8443/udp` to use Calls, otherwise remove the `ports:` block from the compose.
- The server binary comes from Framasoft, not from Mattermost. The Dockerfile accepts it only with a valid signature from Framasoft's key (pinned in the Dockerfile) for the requested file name, and it is root-owned in the image, so the container cannot replace it. The build runs in GitHub Actions: the actions are pinned by commit SHA, the job has only `contents: read` and `packages: write`, and the signature and checksum checks run during the build. Keep the GHCR packages private. The Portainer registry token needs only `read:packages`.
- The third-party `mattermost-oidc` plugin decides who can log in. Its release is pinned by URL and SHA-256 and the bridge by commit; review the changelog before upgrading either. Plugin uploads are not needed and stay disabled. Its connect endpoint writes a short-lived state record per request (purged daily), so consider a Traefik `rateLimit` middleware on `/plugins/mattermost-oidc/oauth2/` if the server is exposed to abuse. The plugin logs user emails; restrict access to the logs.
- Unlike the official distroless image, the built image contains a shell (static busybox in `/opt/oidc/`), used only by the entrypoint. It runs as the same unprivileged `mattermost` user.
- With local file storage, if an admin removes the plugin in the System Console, the entrypoint puts the bundle back at the next start. To remove it for good, remove it from the Dockerfile and bump the image tag. With S3-compatible storage the entrypoint does not do this: remove the bundle from the bucket's `plugins/` prefix as well.
