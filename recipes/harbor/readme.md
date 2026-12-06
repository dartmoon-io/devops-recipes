# Harbor (Container Registry)

## Installation
1. Download the Harbor installer into `/var/docker/harbor/harbor`:
   <https://goharbor.io/docs/2.16.0/install-config/download-installer/>
2. Set `TRAEFIK_HOST` in `.env` (e.g. `harbor.yourdomain.ext`) and create required folders:

```bash
mkdir -p /var/docker/harbor/data /var/docker/harbor/log
```

3. Rename `harbor.yml.tmpl` to `harbor.yml`.
4. Edit `harbor.yml`:
- Set `hostname` to your domain.
- Comment the `https` section (TLS is handled by Traefik).
- Set `external_url` with the same domain.
- Set `database.password`.
- Set `data_volume` to `/var/docker/harbor/data`.
- Set `log.local.location` to `/var/docker/harbor/log`.
- Set `log.level` to `warning`.
- Add storage settings if using S3:

```yaml
storage_service:
  type: s3
  s3:
    accesskey: ACCESSKEY
    secretkey: SECRETKEY
    region: REGION
    regionendpoint: ENDPOINT
    bucket: BUCKET
    rootdirectory: /
    forcepathstyle: true
```

`secure: true` and `skipverify: false` are the driver defaults (TLS verified): do not set them to the opposite values.

5. Run install script but do not start Harbor yet:

```bash
./install.sh
```

6. Edit generated `docker-compose.yml`. It must come from the installer of the same Harbor version as the image tags: when changing the version, regenerate it with the new installer and bump every image tag together. The cache service is `valkey-photon` since v2.16, still named `redis`. Then:
- Replace `./common` with `/var/docker/harbor/harbor/common`.
- Update `proxy` service and add Traefik labels/network:

```yaml
proxy:
  image: goharbor/nginx-photon:v2.16.0
  container_name: nginx
  restart: unless-stopped
  cap_drop:
    - ALL
  cap_add:
    - CHOWN
    - SETGID
    - SETUID
    - NET_BIND_SERVICE
  volumes:
    - /var/docker/harbor/harbor/common/config/nginx:/etc/nginx:z
    - type: bind
      source: /var/docker/harbor/harbor/common/config/shared/trust-certificates
      target: /harbor_cust_cert
  networks:
    - harbor
    - traefik
  labels:
    - "traefik.enable=true"
    - "traefik.http.routers.harbor-secure.rule=Host(`${TRAEFIK_HOST}`)"
    - "traefik.http.routers.harbor-secure.entrypoints=websecure"
    - "traefik.http.routers.harbor-secure.tls.certresolver=letsencrypt"
    - "traefik.http.services.harbor-secure.loadbalancer.server.port=8080"
  depends_on:
    - registry
    - core
    - portal
    - log
```

- Ensure networks section includes Traefik:

```yaml
networks:
  harbor:
    external: false
  traefik:
    external: true
```

7. Start Harbor:

```bash
docker compose up -d
```

## Upgrading from v2.12.x
Harbor `v2.16.0` changes: the cache service image is now `goharbor/valkey-photon` (replaces `redis-photon`), the `registry` service reads `common/config/registry/env`, and `harbor-db` is upgraded from PostgreSQL 15 to 18 automatically on first start (`pg_upgrade`, data is kept in a `pg18` subfolder, do not roll back without a backup).
The official upgrade guide only covers v2.14.0 and later, so upgrade step by step: `v2.12.2` -> `v2.14.6` -> `v2.16.0`.

For each step:
1. Stop the stack in Portainer and back up `/var/docker/harbor/harbor` and `/var/docker/harbor/data/database` (`cp -a`).
2. Download the installer of the target version into a new folder (same links as above, with the target version) and copy the old `harbor.yml` there.
3. Migrate `harbor.yml` (the `prepare` image rewrites it to the new schema):

```bash
docker run -it --rm -v /:/hostfs goharbor/prepare:<version> migrate -i /path/to/harbor.yml
```

4. Move the migrated `harbor.yml` into `/var/docker/harbor/harbor`, replace the installer files there, run `./install.sh` once, then do not start Harbor but redo step 6 of the installation (compose rewrite).
5. Update the stack in Portainer with the new `docker-compose.yml`. Core applies the DB schema migration on startup: check `harbor-core` logs.

Docs: <https://goharbor.io/docs/2.16.0/administration/upgrade/>
