#!/bin/bash
# Resolve the newest CentOS Kmods SIG kernel-latest release on the tracked
# stable minor and dist, for the jail build (bigstack-oss/triangle#450).
#
# Prints "KER_VER KER_REL" (e.g. "7.3.11 1.el9") on success, or nothing on any
# failure, so the caller keeps jail.ubi9.dockerfile's pinned default. A new
# minor (e.g. 7.4) is a deliberate bump: it is reached only by raising
# KERNEL_TRACK, never automatically. koji holds both el9 and el10 builds of a
# version, so the release is filtered to the jail's dist (el9); the signed rpm
# must be fetchable, since the Dockerfile fetches it by exact URL.
set -u

TRACK="${KERNEL_TRACK:-7.3}"      # tracked stable minor; bump by hand for a new minor
DIST="${KER_DIST:-el9}"           # the jail's dist; the release dir must match (not el10)
KEY="${KER_SIGNED_KEY:-7ae06d54}" # the Kmods SIG signing key dir (stable across versions)
ARC="${KER_ARC:-x86_64}"
BASE="https://cbs.centos.org/kojifiles/packages/kernel"
CURL="curl -fsS --max-time 30"
TRE="${TRACK//./\\.}"             # 7.3 -> 7\.3 for the regex below

# patch versions on the tracked minor, newest first, e.g. 7.3.11 7.3.10 ...
vers=$($CURL "$BASE/" 2>/dev/null \
  | grep -oE "href=\"${TRE}\.[0-9]+/\"" \
  | sed -E 's/^href="(.+)\/"$/\1/' \
  | sort -V -r)
[ -n "$vers" ] || exit 0

for ver in $vers; do
  # newest release on the build's dist under this version, e.g. 1.el9
  rel=$($CURL "$BASE/$ver/" 2>/dev/null \
    | grep -oE "href=\"[0-9][^\"/]*\.${DIST}/\"" \
    | sed -E 's/^href="(.+)\/"$/\1/' \
    | sort -V | tail -1)
  [ -n "$rel" ] || continue
  # the signed kernel-core rpm must be fetchable, else this release is unusable
  # by the Dockerfile's wget-by-URL step
  url="$BASE/$ver/$rel/data/signed/$KEY/$ARC/kernel-core-$ver-$rel.$ARC.rpm"
  $CURL -o /dev/null -I "$url" >/dev/null 2>&1 || continue
  echo "$ver $rel"
  exit 0
done
exit 0
