#!/usr/bin/env bash
#
# Build the chart-catalog image a Rancher 2.16+ server copies its bundled
# catalogs from, with the partner-charts catalog emptied.
#
# From 2.16 the server image no longer carries the rancher-charts,
# partner-charts and rke2-charts catalogs.  The server chart's
# rancher-charts-copy init container copies them out of rancher/rancher-assets
# (build.yaml defaultAssetsImage, a dated tag), and Rancher hands the same image
# to downstream cluster agents.  Before 2.16, build-from-source.sh empties the
# partner catalog inside the server build; this does the same to the assets
# image.  The partner catalog's charts all need internet images, and the catalog
# is 395 MB of the 588 MB v2.16-20261126T1714Z image.
#
# rancher-charts and rke2-charts are kept byte-for-byte from the upstream
# image, which upstream builds from those Apache-2.0 repos at pinned commits.
# The result is committed squashed, so the partner catalog's bytes leave the
# image rather than being hidden under a later layer.
#
# The output keeps the upstream name, localhost/rancher/rancher-assets:<tag>,
# so the name Rancher hands to the server pod and to downstream clusters
# resolves through the offline registry mirror, as rancher-agent's does.
#
# Nothing to do when podman already holds it. With RANCHER_CACHE set (see
# core/rancher/Makefile), a copy the cache holds under the same name is
# restored instead of built, if it carries the stub label; otherwise, or if the
# cache cannot serve it, it is built.
#
# Usage:  [RANCHER_CACHE=<host>/<repo>] ./build-assets.sh v2.16-20261126T1714Z
#
set -euo pipefail

TAG=${1:?usage: build-assets.sh <rancher-assets tag from build.yaml defaultAssetsImage>}
SRC=${SRC:-docker.io/rancher/rancher-assets:$TAG}
IMAGE=${IMAGE:-localhost/rancher/rancher-assets:$TAG}
CATALOGS=/var/lib/rancher-data/local-catalogs/v2
STUB_LABEL=io.bigstack.rancher.partner-charts=stub

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

if podman image inspect "$IMAGE" >/dev/null 2>&1; then
    echo "assets: $IMAGE already built"
    exit 0
fi

CACHE=${RANCHER_CACHE:-}
if [ -n "$CACHE" ]; then
    cached=docker://$CACHE/rancher/rancher-assets:$TAG
    if [ "$(skopeo inspect --retry-times 2 --format '{{index .Labels "io.bigstack.rancher.partner-charts"}}' "$cached" 2>/dev/null)" = stub ] &&
       skopeo copy --retry-times 3 --preserve-digests "$cached" "containers-storage:$IMAGE"; then
        echo "assets: $IMAGE restored from $CACHE"
        exit 0
    fi
    echo "assets: $CACHE does not serve $TAG with a stubbed partner catalog -- building"
fi

ctr=$(buildah from "$SRC")
tmp=$(mktemp -d)
trap 'buildah rm "$ctr" >/dev/null; rm -rf "$tmp"' EXIT

# The catalog sits under a content-hash directory; take whatever the tag has.
partner=$(buildah run "$ctr" -- ls "$CATALOGS/rancher-partner-charts")
[ "$(printf '%s\n' "$partner" | wc -l)" = 1 ] && [ -n "$partner" ] \
    || die "expected one partner-charts catalog in $SRC, found: $partner"
partner=$CATALOGS/rancher-partner-charts/$partner

# The same empty repo build-from-source.sh leaves in older server images.  The
# image has no git, so make it here and copy it in.
( cd "$tmp" && printf 'apiVersion: v1\nentries: {}\n' > index.yaml && git init -q && git add index.yaml && \
  git -c user.name=cube -c user.email=cube@localhost commit -q -m "empty partner-charts" )

buildah run "$ctr" -- rm -rf "$partner"
buildah copy "$ctr" "$tmp" "$partner"
buildah config --env PARTNER_COMMIT=stub --label "$STUB_LABEL" "$ctr"
buildah commit --squash "$ctr" "$IMAGE"

podman image inspect "$IMAGE" --format 'assets: {{.Id}} {{.Size}} bytes'
