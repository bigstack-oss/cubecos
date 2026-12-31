# CUBE SDK

include ../../build.mk
include $(SRCDIR)/rancher.mk

APP_VERSION := 2.16.0

# Optional registry holding a prebuilt copy of this version's server and agent images and the
# server chart, as "<host>/<repo>". EMPTY BY DEFAULT: unset, the images are built from upstream
# source exactly as before, so a clean checkout needs access to nothing of ours. build/fetch-or-
# build.sh also falls back to the source build if the cache is unreachable or does not hold this
# version, so configuring it can make the build faster. The one exception is a cache serving a
# chart whose rancherImage is the unredistributable Prime path: that is refused outright rather
# than falling back, because it is a poisoned cache to fix, not a slow build to work around.
#
# Worth caching because the source build is 66 min (prod #750) and reruns on *every* build --
# the jail container is recreated each time and podman's storage goes with it -- for a version
# that only moves on a deliberate bump. See cubecos#1350.
RANCHER_CACHE ?=
CLI_VERSION := 2.16.1
CLI_TGZ     := rancher-linux-amd64-v$(CLI_VERSION).tar.gz
CLI_SHA256  := 9f7a8004a34afce78f474014f77cb42fdb6db45543b59c062d430e8c64b6291e

# rke2-images.txt is what App Framework's nodes install RKE2 from and run on it, which on an
# offline site comes from this registry: the release new frameworks get, one release per minor
# on the way to it for "appctl upgrade framework", and the installer of v1.32.4, so that a
# framework still on it can add nodes (its node image has the rest). Per release that is
# system-agent-installer-rke2 and the release's own rke2-images-core and rke2-images-cilium
# lists, less cilium's AWS and Azure operators, which no node runs here. An image two releases
# share is listed under both, and copied once.
IMG_LIST := $(shell cat $(SRCDIR)/images.txt $(SRCDIR)/ladder-images.txt $(SRCDIR)/rke2-images.txt)

# The VM image App Framework boots its nodes from. No part of the build: "make cluster-image"
# makes it on a host with guestfish and /dev/kvm, and it goes to the NAS by hand with its .md5,
# to where core/extpacks/Makefile takes it from. CLUSTER_RKE2 is the release appctl defaults to.
CLUSTER_RKE2          := v1.37.3+rke2r1
CLUSTER_UBUNTU        := 20261212
CLUSTER_UBUNTU_SHA256 := 3deac6366b7ab3a2f0c60e96292362ec707ea245c8a5d3cbdff02f5afaa6f1c0
CLUSTER_IMAGE         := rancher-cluster-image-rke2-$(firstword $(subst +, ,$(CLUSTER_RKE2))).raw

CLI_BIN := rancher
CHART   := rancher-$(APP_VERSION).tgz

# Releases an in-place upgrade steps rancher through, one per minor, on its way from 2.11, what
# the last CubeCOS release ran, to APP_VERSION: rancher upgrades one minor version at a time, and
# k3s_upgrade_ladder (sdk_k3s.sh) moves it with k3s. rancher.mk installs each chart as
# $(RANCHER_DIR)/ladder/<version>/rancher-<version>.tgz, and that directory is the list the
# upgrade reads. Each one's images, its server and agent as build-image makes them and the
# images its charts deploy, are in ladder-images.txt and go into the registry with the rest:
# the upgrade can hold at any of them, offline, for as long as downstream clusters take.
#
# Built like APP_VERSION, from RANCHER_CACHE when it holds the version and from source when not.
LADDER_VERSIONS := 2.12.17 2.13.13 2.14.9 2.15.5
LADDER_DIR      := ladder

# Upstream's release binary, a GitHub release asset mirrored for the build network like the
# others ($(GITHUB_DL_BASE)). It was built from source to clear scanner findings (cubecos#978)
# while no release for the server's line had the Go 2026-10 security release's fixes; v2.16.1
# is built with go1.27.5, x/net 0.64.0 and x/text 0.44.0, newer than that source build gave.
$(CLI_TGZ):
	$(Q)wget -q $(GITHUB_DL_BASE)/rancher/cli/releases/download/v$(CLI_VERSION)/$(CLI_TGZ) -O $@.part
	$(Q)echo "$(CLI_SHA256)  $@.part" | sha256sum -c - >/dev/null
	$(Q)mv $@.part $@

$(CLI_BIN): $(CLI_TGZ)
	$(Q)tar xzf $(CLI_TGZ) --strip-components=2 ./rancher-v$(CLI_VERSION)/rancher
	$(Q)[ "$$(./$(CLI_BIN) --version)" = "rancher version v$(CLI_VERSION)" ] || { echo "rancher-cli: $(CLI_TGZ) holds no v$(CLI_VERSION)" >&2; rm -f $@; exit 1; }
	$(Q)touch $@

# One source build emits both the chart and the upstream server image; see
# build/build-from-source.sh for why neither is pulled prebuilt any more.
# The chart is the make-visible artifact, so it stands in for both.
$(CHART):
	$(call RUN_CMD_TIMED, \
		RANCHER_CACHE=$(RANCHER_CACHE) sh $(SRCDIR)/build/fetch-or-build.sh v$(APP_VERSION) $(CURDIR) \
		,"  RANCHER server image + chart")

$(LADDER_DIR):
	$(Q)rm -rf $@.tmp
	$(call RUN_CMD_TIMED, \
		for v in $(LADDER_VERSIONS); do \
			mkdir -p $@.tmp/$$v && \
			RANCHER_CACHE=$(RANCHER_CACHE) sh $(SRCDIR)/build/fetch-or-build.sh v$$v $(CURDIR)/$@.tmp/$$v && \
			[ -f $@.tmp/$$v/rancher-$$v.tgz ] || exit 1; \
		done \
		,"  RANCHER ladder server images + charts")
	$(Q)mv $@.tmp $@

# From 2.16 the server image bundles no chart catalog: the chart's init container copies them
# out of a separate image its values name (assetsImage), and Rancher hands the same image to
# downstream agents, so it goes into the registry with the server's. build/build-assets.sh makes
# it from upstream's with the partner catalog emptied, as build-from-source.sh empties it inside
# older server images, or restores it from RANCHER_CACHE. A chart that names none needs none.
.PHONY: assets-image
assets-image: $(CHART)
	$(call RUN_CMD_TIMED, \
		tag=$$(tar xzOf $(CHART) rancher/values.yaml | awk '/^assetsImage:/ {a = 1} a && $$1 == "tag:" {print $$2; exit}'); \
		[ -z "$$tag" ] || RANCHER_CACHE=$(RANCHER_CACHE) sh $(SRCDIR)/build/build-assets.sh $$tag \
		,"  BUILD   rancher assets image")

.PHONY: build-image
build-image: $(CHART) $(LADDER_DIR) assets-image
	$(call RUN_CMD_TIMED, \
		for v in $(APP_VERSION) $(LADDER_VERSIONS); do \
			podman image inspect localhost/bigstack/rancher:v$$v >/dev/null || \
				SRCDIR=$(SRCDIR) sh -x $(SRCDIR)/build/buildah-image.sh v$$v || exit 1; \
		done \
		,"  BUILD   rancher images")

# images.txt and ladder-images.txt list the server and agent images build-image produces, and
# the registry stage runs this before the rancher subdir builds, so it must build them itself (as
# k3s's copy-image does). RUN_CMD_TIMED runs the body as an if-condition, where set -e
# is off, so each failure has to be carried to the exit status explicitly.
# The agent belongs in the OS image, not only in the extpack: Rancher runs its daily
# rke2-machineconfig-cleanup CronJob on the local cluster in the agent image (cubecos#2209).
.PHONY: copy-image
copy-image: build-image
	$(call RUN_CMD_TIMED, \
		sh -x $(COREDIR)/docker/copy-images.sh $(IMG_LIST) && \
		for dir in $(SUBDIRS); do make copy-image -C $$dir/ || exit 1; done \
		,"  COPY    rancher image")

.PHONY: cluster-image
cluster-image:
	$(Q)$(SRCDIR)/build/build-cluster-image.sh $(CLUSTER_RKE2) $(CLUSTER_UBUNTU) $(CLUSTER_UBUNTU_SHA256) $(CURDIR)/$(CLUSTER_IMAGE)

install: $(CLI_BIN) $(CHART) $(LADDER_DIR)
	$(Q)cp -f $(CLI_BIN) /usr/local/bin/
	$(Q)mkdir -p $(RANCHER_DIR)
	$(Q)cp -f $(CHART) $(SRCDIR)/chart-values.yaml $(RANCHER_DIR)/
	$(Q)rm -rf $(RANCHER_DIR)/$(LADDER_DIR) && cp -r $(LADDER_DIR) $(RANCHER_DIR)/

test:: install
ifeq ($(DEP),1)
	$(Q)make test -C ../k3s
endif
	- $(Q)k3s kubectl create ns cattle-system
	- $(Q)k3s kubectl create secret generic tls-ca -n cattle-system --from-file=cacerts.pem=/var/www/certs/server.cert
	$(Q)helm --kubeconfig /etc/rancher/k3s/k3s.yaml upgrade --install rancher $(RANCHER_DIR)/$(CHART) \
		-n cattle-system --create-namespace --wait --wait-for-jobs -f $(RANCHER_DIR)/chart-values.yaml

testclean::
	$(Q)helm --kubeconfig /etc/rancher/k3s/k3s.yaml uninstall rancher -n cattle-system || true
ifeq ($(DEP),1)
	$(Q)make testclean -C ../k3s
endif

clean:: testclean
	$(Q)rm -f /usr/local/bin/$(CLI_BIN)
	$(Q)for v in $(APP_VERSION) $(LADDER_VERSIONS); do \
		podman image rm -f localhost/bigstack/rancher:v$$v localhost/bigstack/rancher-upstream:v$$v 2>/dev/null || true; \
	done
	$(Q)podman images -q localhost/rancher/rancher-assets | xargs -r podman image rm -f 2>/dev/null || true

BUILD += $(CLI_BIN) $(CHART) $(LADDER_DIR)
BUILDCLEAN += $(CLI_BIN) $(CLI_TGZ) $(CHART) $(LADDER_DIR) $(RANCHER_DIR)

SUBDIRS += cpo

include $(HEX_MAKEDIR)/hex_sdk.mk
