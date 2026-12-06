# syntax=docker/dockerfile:1
# Mostlymatter with the mattermost-oidc plugin (see readme): the official Mattermost image of the same version (web
# client, mmctl, healthcheck, prepackaged plugins) with its server binary replaced by the Mostlymatter binary
# (minisign signature verified, including the signed file name) and the plugin bundle baked in (SHA-256 verified).
# A small entrypoint copies the bundle into the local file store, from which Mattermost installs it, then starts the
# server. A wrong signature or checksum, or a missing download, stops the build.
#
# Built and pushed by .github/workflows/mattermost-images.yml as mostlymatter:<MOSTLYMATTER_VERSION>-<IMAGE_BUILD>,
# from the defaults below. IMAGE_BUILD numbers the images of one Mattermost version: bump it for a plugin update or a
# rebuild (for example a patched base image), and reset it to 1 with a new MOSTLYMATTER_VERSION. Published tags are
# never overwritten. Then set the same tag in docker-compose.yml. The official image is published for linux/amd64 only.

ARG MOSTLYMATTER_VERSION=12.1.1
ARG IMAGE_BUILD=1
ARG OIDC_PLUGIN_VERSION=0.8.1
ARG OIDC_PLUGIN_SHA256=3d61a06c5431e40eb6c928670e4a60a06b6b57a6ebeb2c8e9170549b5cccde9d

FROM alpine:3.22.8 AS fetch
ARG MOSTLYMATTER_VERSION
ARG OIDC_PLUGIN_VERSION
ARG OIDC_PLUGIN_SHA256
RUN apk add --no-cache minisign busybox-static \
 && wget -qO /mostlymatter "https://packages.framasoft.org/projects/mostlymatter/mostlymatter-amd64-v${MOSTLYMATTER_VERSION}" \
 && wget -qO /mostlymatter.minisig "https://packages.framasoft.org/projects/mostlymatter/mostlymatter-amd64-v${MOSTLYMATTER_VERSION}.minisig" \
 && minisign -Vm /mostlymatter -x /mostlymatter.minisig -P RWSoFpHRlDgrwN2JmiT+JoV2nQBDzvhOgk4GGdmpzGRuhSRD4/F81JX3 | tee /verify.txt \
 && grep -Eq "file:mostlymatter-amd64-v${MOSTLYMATTER_VERSION}([[:space:]]|$)" /verify.txt \
 && wget -qO /mattermost-oidc.tar.gz "https://github.com/server-camp/mattermost-oidc-plugin/releases/download/v${OIDC_PLUGIN_VERSION}/mattermost-oidc-${OIDC_PLUGIN_VERSION}.tar.gz" \
 && echo "${OIDC_PLUGIN_SHA256}  /mattermost-oidc.tar.gz" | sha256sum -c

FROM mattermost/mattermost-enterprise-edition:${MOSTLYMATTER_VERSION}
ARG MOSTLYMATTER_VERSION
ARG OIDC_PLUGIN_VERSION
ARG IMAGE_BUILD
# OCI labels; the workflow adds source and revision
LABEL org.opencontainers.image.vendor="Dartmoon" \
      org.opencontainers.image.title="Mostlymatter with mattermost-oidc" \
      org.opencontainers.image.description="Official Mattermost ${MOSTLYMATTER_VERSION} image with the Mostlymatter ${MOSTLYMATTER_VERSION} server binary and the mattermost-oidc ${OIDC_PLUGIN_VERSION} plugin bundle" \
      org.opencontainers.image.version="${MOSTLYMATTER_VERSION}-${IMAGE_BUILD}" \
      org.opencontainers.image.base.name="docker.io/mattermost/mattermost-enterprise-edition:${MOSTLYMATTER_VERSION}"
COPY --from=fetch --chmod=0755 /mostlymatter /mattermost/bin/mattermost
COPY --from=fetch --chmod=0755 /bin/busybox.static /opt/oidc/busybox
COPY --from=fetch --chmod=0644 /mattermost-oidc.tar.gz /opt/oidc/mattermost-oidc.tar.gz
COPY --chmod=0755 <<'EOF' /opt/oidc/entrypoint
#!/opt/oidc/busybox sh
# Puts the baked mattermost-oidc bundle in the Mattermost file store (local storage), then starts the server
set -eu
bb=/opt/oidc/busybox
dir=/mattermost/data/plugins
$bb mkdir -p "$dir"
if ! $bb cmp -s /opt/oidc/mattermost-oidc.tar.gz "$dir/mattermost-oidc.tar.gz"; then
  $bb cp /opt/oidc/mattermost-oidc.tar.gz "$dir/mattermost-oidc.tar.gz.tmp"
  $bb mv "$dir/mattermost-oidc.tar.gz.tmp" "$dir/mattermost-oidc.tar.gz"
  echo "mattermost-oidc bundle placed in the file store"
fi
exec "$@"
EOF
ENTRYPOINT ["/opt/oidc/entrypoint"]
CMD ["/mattermost/bin/mattermost"]
