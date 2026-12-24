# CUBE SDK

include ../../build.mk

include $(SRCDIR)/k3s.mk

VERSION     := v1.35.12+k3s1
K3S_REPO    := https://github.com/k3s-io/k3s.git
K3S_SRC_DIR := k3s-source

BIN := k3s
# Where k3s-from-source puts the binary. The ladder rule below points it elsewhere.
K3S_OUT := $(BIN)
INSTALL_SCRIPT := install.sh

KUBECONFIG := /etc/rancher/k3s/k3s.yaml

define IMGS
endef
export IMGS

.dapper:
	$(Q)curl -sL https://releases.rancher.com/dapper/v0.6.0/dapper-$$(uname -s)-$$(uname -m) > .dapper.tmp
	$(Q)chmod +x .dapper.tmp
	$(Q)mv .dapper.tmp .dapper

$(K3S_SRC_DIR):
	$(call RUN_CMD_TIMED,git clone --depth 1 -b $(VERSION) $(K3S_REPO) $(K3S_SRC_DIR),"  CLONE   k3s $(VERSION)")

# Optional base URL holding a prebuilt k3s for this version, e.g.
# https://<host>/api/v1/repositories/cubecos-build-cache-files/download. EMPTY BY DEFAULT: unset,
# the binary is built from source exactly as before, so a clean checkout needs access to nothing
# of ours. fetch-or-build.sh exits non-zero on any miss -- unset, unreachable, absent, bad
# checksum, wrong version -- and the build falls through to k3s-from-source below.
#
# Worth caching because the dapper build is the most expensive step in the whole build (4876 s in
# prod #750) and reruns every time: the jail container is recreated per build, so its podman
# storage goes with it. It is also the most fragile -- prod #146 died inside it on an Alpine apk
# fetch -- so skipping it buys reliability as well as time. See cubecos#1350.
K3S_CACHE ?=

# Only stdout is silenced when VERBOSE=0, so the probe's routine chatter obeys VERBOSE like every
# other step and leaves one labelled line on a hit. Not $(QEND), which is `>/dev/null 2>&1`: the
# script puts routine misses on stdout but anomalies (bad checksum, wrong version) on stderr, and
# dropping those turns a poisoned cache entry into a silent 81-min source build on every single
# run with nothing in the log saying why. Not RUN_CMD_TIMED either: that swallows its command's
# output into a tmpfile, which would also swallow the source build's own per-step labels on the
# fallback path below.
$(BIN):
	$(Q)K3S_CACHE="$(K3S_CACHE)" VERSION="$(VERSION)" OUT="$(CURDIR)/$(BIN)" \
		sh $(SRCDIR)/build/fetch-or-build.sh $(if $(Q),>/dev/null) \
		&& echo "  K3S     $(VERSION) restored from cache" \
		|| $(MAKE) $(BIN)-from-source

# The k3s releases built here pin x/net, x/crypto and x/sys with replace directives, and require an
# x/text, older than the releases the other Go rebuilds here take (docker.mk, influxdb.mk). Raise
# them in the clone before the build. Upstream's maintained branches still replace the same three,
# at newer versions, so the replaces are raised rather than dropped. klauspost/compress is raised to
# its fixed release as well: every ladder release requires an older one. So is go-jose, which the
# server links: it sits in the data archive the k3s binary embeds, which the SBOM's scan does not
# open, so no report shows it. build/raise-modules.sh raises each one only where a release is older:
# 1.35.12 already carries compress 1.20.5, x/text 0.44.0 and x/sys 0.50.0, and replaces only x/net
# and x/crypto below the pins. From 1.34 on, k3s's own build carries the replaces into the
# containerd-shim, runc and CNI binaries it embeds as well; 1.33 and older leave those at the
# releases they require. cache-key.sh hashes these lines and that script, so a change here builds
# a new binary instead of restoring the old one from the cache.
K3S_GO_REPLACE := golang.org/x/net=golang.org/x/net@v0.62.0 golang.org/x/crypto=golang.org/x/crypto@v0.58.0 golang.org/x/sys=golang.org/x/sys@v0.49.0
K3S_GO_GET := golang.org/x/text@v0.43.0 github.com/klauspost/compress@v1.20.3 github.com/go-jose/go-jose/v4@v4.1.6

# k3s up to 1.32 refuses to start unless runtime.Version() equals the UpstreamGolang it was linked
# with, which version.sh takes from kubernetes' build/dependencies.yaml (go1.24.13 for 1.32.13, a
# dead Go line). We build with a newer Go, so record the Go we actually build with, as the
# Alpine, NixOS and Yocto k3s packages do. 1.33 dropped the check and the line with it. Fail
# loudly if a release still has the check but upstream moved the line.
# Both TAG and DRONE_TAG: 1.32 and later take their version from $TAG (scripts/git_version.sh), the
# ladder releases up to 1.31 from $DRONE_TAG (scripts/version.sh or git_version.sh). Without the one
# a release reads, the binary calls itself e.g. v1.32.13+k3s-<commit> instead of v1.32.13+k3s1.
#
# k3s 1.33 dropped dapper: `make binary` is a `docker buildx build` of the release's own Dockerfile
# (podman's buildx in the jail), which writes dist/artifacts/k3s back into the checkout. A release
# that ships a Dockerfile.dapper (1.32 and older) still builds through dapper with ours. That
# Dockerfile takes its Go image as ARG GOLANG; point it at the one build/Dockerfile.dapper names, so
# every release builds with the same Go and cache-key.sh's hash of that file covers both paths. Its
# base images are short names, and podman refuses a short name it has no alias for when there is no
# terminal (tonistiigi/xx), so both are qualified with docker.io.
.PHONY: $(BIN)-from-source
$(BIN)-from-source: $(K3S_SRC_DIR) .dapper
	$(Q)rm -rf $(K3S_SRC_DIR)/build $(K3S_SRC_DIR)/dist $(K3S_SRC_DIR)/bin
	$(Q)if [ -f $(K3S_SRC_DIR)/Dockerfile.dapper ]; then \
		cp $(SRCDIR)/build/Dockerfile.dapper $(K3S_SRC_DIR)/Dockerfile.dapper && \
		chmod +x $(K3S_SRC_DIR)/scripts/ci; \
	else \
		goimg=$$(sed -n 's/^ARG GOLANG=//p' $(SRCDIR)/build/Dockerfile.dapper) && [ -n "$$goimg" ] && \
		grep -q '^ARG GOLANG=' $(K3S_SRC_DIR)/Dockerfile && grep -q '^ARG XX=' $(K3S_SRC_DIR)/Dockerfile && \
		sed -i -e "s|^ARG GOLANG=.*|ARG GOLANG=docker.io/library/$$goimg|" \
			-e 's|^ARG XX=\([^/.]*/[^/]*\)$$|ARG XX=docker.io/\1|' $(K3S_SRC_DIR)/Dockerfile; \
	fi
	$(Q)if grep -q '^VERSION_GOLANG=' $(K3S_SRC_DIR)/scripts/version.sh; then \
		sed -i 's/^VERSION_GOLANG=.*/VERSION_GOLANG="$$(go version | cut -d" " -f3)"/' $(K3S_SRC_DIR)/scripts/version.sh; \
	elif grep -rqs UpstreamGolang $(K3S_SRC_DIR)/pkg/version; then \
		echo "k3s $(VERSION): checks UpstreamGolang, but scripts/version.sh sets no VERSION_GOLANG" >&2; exit 1; \
	fi
	$(call RUN_CMD_TIMED,cd $(K3S_SRC_DIR) && \
		export GOTOOLCHAIN=local GOFLAGS=-mod=mod && \
		sh $(SRCDIR)/build/raise-modules.sh "$(K3S_GO_REPLACE)" "$(K3S_GO_GET)", \
		"  GOMOD   k3s $(VERSION)")
	$(call RUN_CMD_TIMED,cd $(K3S_SRC_DIR) && \
		export PODMAN_IGNORE_CGROUPSV1_WARNING=1 \
		TAG=$(VERSION) \
		DRONE_TAG=$(VERSION) \
		SKIP_VALIDATE=1 \
		SKIP_IMAGE=1 \
		SKIP_AIRGAP=1 && \
		if [ -f Dockerfile.dapper ]; then \
			mkdir -p build/data && make download && make; \
		else \
			make binary; \
		fi, \
		"  BUILD   k3s $(VERSION)")
	$(Q)cp $(K3S_SRC_DIR)/dist/artifacts/k3s $(K3S_OUT)

# Releases an in-place upgrade steps through on its way to VERSION from v1.32.13+k3s1, what 3.2.0
# ships and the oldest k3s this image upgrades from: k3s upgrades one minor version at a time. A
# server on an older k3s, a 3.1 one or a 3.2.0 one whose own k3s upgrade did not finish, is refused
# before the update is staged (upgrade-precheck.sh) and again at its migration boot (k3sPickBinary
# in cubectl), so it finishes on 3.2.0 first. k3s.mk installs them as
# $(K3S_DIR)/ladder/<version>/k3s, and that directory is the list the upgrade reads.
#
# k3s_upgrade_ladder (sdk_k3s.sh) moves rancher between k3s steps, so rancher runs on 1.33 and 1.34
# for a while, offline, and can hold there for as long as downstream clusters take. The images
# each of them deploys (its k3s-images.txt, without klipper and traefik, which we disable) and
# VERSION's do not are in ladder-images.txt, and go into the registry with images.txt: without them
# a step rolls coredns to an image the registry does not have. Both use VERSION's pause.
#
# Built from source with the same recipe, Go toolchain and module pins as VERSION, not taken from
# upstream's release assets: those were built with the Go of their day, and these lines get no
# more releases. Each version is restored from K3S_CACHE under its own key (cache-key.sh <version>)
# when it can be, and built from source when it cannot. There is deliberately no fallback to the
# upstream binary -- that would put back exactly what this rebuild removes -- so a failed source
# build fails the build.
#
# This rule is not part of the cache key: it only says which versions to build and where to put
# them. Everything that changes a binary is in k3s-from-source, which the key already covers.
#
# The source directory swaps the + for a -: dapper names its image after the basename of the
# directory it runs in, and + is not allowed in an image name. Each binary must report exactly
# its version: sdk_k3s.sh compares that with the directory name to pick the next step.
LADDER_VERSIONS := v1.33.13+k3s2 v1.34.13+k3s1
LADDER_DIR := ladder

$(LADDER_DIR):
	$(Q)rm -rf $@.tmp
	$(Q)set -e; for v in $(LADDER_VERSIONS); do \
		mkdir -p $@.tmp/$$v; out=$(CURDIR)/$@.tmp/$$v/k3s; \
		if K3S_CACHE="$(K3S_CACHE)" VERSION=$$v OUT=$$out \
			sh $(SRCDIR)/build/fetch-or-build.sh $(if $(Q),>/dev/null); then \
			echo "  K3S     $$v restored from cache"; \
		else \
			$(MAKE) $(BIN)-from-source VERSION=$$v K3S_OUT=$$out \
				K3S_SRC_DIR=$(K3S_SRC_DIR)-$$(echo $$v | tr + -); \
		fi; \
		got=$$($$out --version | awk 'NR == 1 {print $$3}'); \
		[ "$$got" = "$$v" ] || { echo "k3s ladder: $$out reports '$$got', not $$v" >&2; exit 1; }; \
	done
	$(Q)mv $@.tmp $@

# The helm that ships in the image. The jail's own helm only runs the build: jail.ubi9.dockerfile
# installs whatever release get-helm-3 found the day the jail image was built.
#
# Built from the release tag rather than taken from the release tarball: v3.22.1, the newest 3.x
# release, links an x/net older than its fix. The jail's Go and HELM_GO_GET cover it, with x/crypto
# and x/text at the releases the other rebuilds take. Return to the tarball on the condition
# core/exporters/Makefile gives. The flags and ldflags are those of helm's own Makefile for a tagged
# release, with go build called directly so that this tree's make variables stay out of it; the
# Kubernetes version the lint rules and chartutil default to comes from client-go's version, as
# there. The tag is cloned shallow, and the modules come from proxy.golang.org, checked against
# sum.golang.org. The clone is not named helm*.
HELM_VERSION := v3.22.1
HELM_GO_GET := golang.org/x/crypto@v0.58.0 golang.org/x/net@v0.62.0 golang.org/x/text@v0.43.0
HELM_SRC := src-helm-$(HELM_VERSION)
HELM_PKG := helm.sh/helm/v3

$(HELM_SRC):
	$(call RUN_CMD_TIMED, rm -rf $@.part && \
		git clone -q --depth 1 -b $(HELM_VERSION) https://github.com/helm/helm.git $@.part && \
		mv $@.part $@,"  CLONE   helm-$(HELM_VERSION)")

helm: $(HELM_SRC) $(SRCDIR)/Makefile
	$(call RUN_CMD_TIMED, cd $(HELM_SRC) && go get $(HELM_GO_GET) && go mod tidy && \
		k8s=$$(go list -f '{{.Version}}' -m k8s.io/client-go) && k8s=$${k8s#v} && \
		k8s_major=$$(( $${k8s%%.*} + 1 )) && k8s_minor=$$(echo $$k8s | cut -d. -f2) && \
		CGO_ENABLED=0 go build -trimpath -ldflags "-w -s \
			-X $(HELM_PKG)/internal/version.version=$(HELM_VERSION) \
			-X $(HELM_PKG)/internal/version.gitCommit=$$(git rev-parse HEAD) \
			-X $(HELM_PKG)/pkg/lint/rules.k8sVersionMajor=$$k8s_major \
			-X $(HELM_PKG)/pkg/lint/rules.k8sVersionMinor=$$k8s_minor \
			-X $(HELM_PKG)/pkg/chartutil.k8sVersionMajor=$$k8s_major \
			-X $(HELM_PKG)/pkg/chartutil.k8sVersionMinor=$$k8s_minor" \
			-o $(CURDIR)/$@.tmp ./cmd/helm && \
		$(CURDIR)/$@.tmp version --template '{{.Version}}' | grep -qx $(HELM_VERSION) && \
		mv $(CURDIR)/$@.tmp $(CURDIR)/$@,"  BUILD   helm $(HELM_VERSION)")

$(INSTALL_SCRIPT):
	$(call RUN_CMD_TIMED,wget https://raw.githubusercontent.com/k3s-io/k3s/$(VERSION)/install.sh,"  PULL    $(INSTALL_SCRIPT)")
	${Q}sed -i '/RestartSec=5s/a StandardOutput=append:/var/log/k3s.log\nStandardError=append:/var/log/k3s.log' $(INSTALL_SCRIPT)
	$(Q)chmod +x $(INSTALL_SCRIPT)

list-images:
	$(Q)curl -sL https://github.com/k3s-io/k3s/releases/download/$(VERSION)/k3s-images.txt

ingress-traefik-chart:
	$(Q)helm repo add traefik https://helm.traefik.io/traefik
	$(Q)helm pull traefik/traefik
	$(Q)helm template traefik -n traefik traefik-*.tgz --output-dir $@

gen-certs:
	$(Q)mkdir -p /var/www/certs
	$(Q)openssl req -x509 -newkey rsa:2048 -nodes -keyout /var/www/certs/server.key -out /var/www/certs/server.cert \
		-days 3650 -subj /CN=$(shell hostname) \
		-addext "subjectAltName=DNS:localhost,DNS:cube-controller,IP:127.0.0.1,IP:$(shell hostname -i)"

install: $(BIN) $(INSTALL_SCRIPT)
	$(Q)mkdir -p $(K3S_DIR)
	$(Q)cp -f $^ $(SRCDIR)/registries.yaml $(SRCDIR)/remove_node.sh $(SRCDIR)/config.toml.tmpl $(K3S_DIR)
	$(Q)make install -C ingress-nginx
	$(Q)make install -C ceph-csi

# Stamp, not a phony recipe: a phony step re-runs on every no-change build.
SHELL_IMAGE_STAMP := shell-image.stamp
.PHONY: build-image
build-image: $(SHELL_IMAGE_STAMP)

$(SHELL_IMAGE_STAMP): $(SRCDIR)/build/buildah-image.sh
	$(call RUN_CMD_TIMED, podman image inspect localhost/bigstack/shell >/dev/null || SRCDIR=$(SRCDIR) sh -x $(SRCDIR)/build/buildah-image.sh,"  BUILD   shell image")
	$(Q)touch $@

.PHONY: copy-image
copy-image: build-image
	$(call RUN_CMD_TIMED, sh -x $(COREDIR)/docker/copy-images.sh $(shell cat $(SRCDIR)/images.txt $(SRCDIR)/ladder-images.txt),"  COPY    k3s image")
	$(call RUN_CMD_TIMED, sh -x $(COREDIR)/docker/copy-images.sh containers-storage:localhost/bigstack/shell,"  COPY    shell image")

gw-off:
	$(Q)ip route del default via 172.17.0.1 dev eth0
	$(Q)ip route add default via 172.17.0.100 dev eth0

gw-on:
	$(Q)ip route del default via 172.17.0.100 dev eth0
	$(Q)ip route add default via 172.17.0.1 dev eth0

test:: install
	$(Q)make test -C ../docker
	$(Q)make gen-certs
	$(Q)cp -f $(K3S_DIR)/$(BIN) /usr/local/bin/
	$(Q)mkdir -p /etc/rancher/k3s/ && cp -f $(K3S_DIR)/registries.yaml /etc/rancher/k3s/
	$(Q)mkdir -p /var/lib/rancher/k3s/agent/etc/containerd/ && cp -f $(K3S_DIR)/config.toml.tmpl /var/lib/rancher/k3s/agent/etc/containerd/
	$(Q)INSTALL_K3S_SKIP_DOWNLOAD=true INSTALL_K3S_SKIP_ENABLE=true INSTALL_K3S_SELINUX_WARN=true INSTALL_K3S_SKIP_SELINUX_RPM=true \
		INSTALL_K3S_EXEC="--disable=traefik --disable=servicelb --cluster-init --kubelet-arg=cgroups-per-qos=false --kubelet-arg=enforce-node-allocatable=" \
		sh -x $(K3S_DIR)/$(INSTALL_SCRIPT)
	$(Q)systemctl start k3s
	$(Q)k3s kubectl get --raw='/readyz?verbose'
	$(Q)make test -C ingress-nginx
	$(Q)k3s kubectl apply -f $(SRCDIR)/tests/

testclean::
	$(Q)[ -e /usr/local/bin/k3s-uninstall.sh ] && sh -x /usr/local/bin/k3s-uninstall.sh || true
	$(Q)rm -rf /var/www/certs
	$(Q)make testclean -C ../docker
	$(Q)podman rm -vf --all

clean:: testclean
	$(Q)rm -rf $(K3S_DIR)


BUILD += $(BIN) $(INSTALL_SCRIPT) $(LADDER_DIR) helm build-image
BUILDCLEAN += .dapper and $(K3S_SRC_DIR) $(K3S_SRC_DIR)-* $(HELM_SRC)
DISTCLEAN += $(BIN) $(INSTALL_SCRIPT) $(LADDER_DIR) helm

SUBDIRS += ingress-nginx
SUBDIRS += ceph-csi

include $(HEX_MAKEDIR)/hex_sdk.mk
