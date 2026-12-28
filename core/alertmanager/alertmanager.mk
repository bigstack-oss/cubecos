# Cube SDK
# Alertmanager installation

# Alertmanager takes over Kapacitor's alert handling (cubecos#767): Prometheus evaluates the alert
# rules, and Alertmanager, on every control, deduplicates them and sends the notifications. It is
# packaged the way prometheus.mk packages Prometheus: EPEL 9's rpm brings the prometheus user, the
# unit, /etc/default/prometheus-alertmanager and the logrotate file, and its binaries are rebuilt.
# EPEL carries 0.34.2, one minor release behind upstream's 0.35.1.
ROOTFS_DNF += alertmanager

# alertmanager and amtool are rebuilt from the release tag of the version EPEL's rpm installs, and
# installed over the rpm's, for two reasons:
# - opportunistic-tls.patch. Since #1236 alert mail is opportunistic: STARTTLS when the relay offers
#   it, with any certificate accepted, and plain otherwise. Alertmanager has no such mode, only
#   require_tls (STARTTLS or fail), so the patch adds email_config's opportunistic_tls: with
#   require_tls false, STARTTLS when the relay advertises it, plain when it does not. It also gives
#   the LOGIN mechanism the check net/smtp's PlainAuth has (TLS or localhost, else "unencrypted
#   connection"). Upstream uses the first mechanism the relay lists, and its LOGIN sends the password
#   to a relay without TLS in clear; with the check, authentication over plain is refused, as it was
#   under Kapacitor. 0.35.1 has neither. The patch carries its tests (TestEmailOpportunisticTLS,
#   TestLoginAuthRefusesUnencrypted): on a bump, run `go test ./notify/email/ ./config/` in the
#   patched tree.
# - v0.34.2's go.mod pins an x/crypto, x/net, OpenTelemetry and klauspost/compress older than their
#   fixes (govulncheck); ALERTMANAGER_GO_GET raises them.
# EPEL floats, so rootfs_install stops the build when the rpm has moved past ALERTMANAGER_VER, rather
# than put an older binary under a newer package: bump it to the rpm's, with the web UI's sha256 from
# that release's sha256sums.txt, and refresh the patch.
#
# The web UI is the release's prebuilt asset, which the ui package embeds from ui/app/dist, so no
# node toolchain is needed. The build flags and version ldflags are the release's own (.promu.yml).
# The rpm's /usr/bin/alertmanager is a link to /usr/bin/prometheus-alertmanager, which the unit runs,
# so the rebuilt binary goes in under that name.
ALERTMANAGER_VER := 0.34.2
ALERTMANAGER_OTEL := go.opentelemetry.io/otel go.opentelemetry.io/otel/sdk go.opentelemetry.io/otel/trace \
	go.opentelemetry.io/otel/metric go.opentelemetry.io/otel/exporters/otlp/otlptrace \
	go.opentelemetry.io/otel/exporters/otlp/otlptrace/otlptracegrpc go.opentelemetry.io/otel/exporters/otlp/otlptrace/otlptracehttp
ALERTMANAGER_GO_GET := golang.org/x/crypto@v0.62.0 golang.org/x/net@v0.65.0 github.com/klauspost/compress@v1.20.3 \
	$(addsuffix @v1.47.0,$(ALERTMANAGER_OTEL))
ALERTMANAGER_GO_DIR := $(ARCS_DIR)/alertmanager-go
ALERTMANAGER_SRC := $(ALERTMANAGER_GO_DIR)/alertmanager-$(ALERTMANAGER_VER)-src
ALERTMANAGER_UI := alertmanager-web-ui-$(ALERTMANAGER_VER).tar.gz
ALERTMANAGER_UI_SHA256 := 3d6b13c5af094724e0bed8f757399e08af44d40d6c6cd87392a1f8ee6ed1e457
ALERTMANAGER_PATCH := $(COREDIR)/alertmanager/opportunistic-tls.patch
ALERTMANAGER_VERSION_PKG := github.com/prometheus/common/version

# $(GITHUB_DL_BASE), as for prometheus: a GitHub release asset, mirrored for the build network.
$(ALERTMANAGER_GO_DIR)/$(ALERTMANAGER_UI):
	$(Q)mkdir -p $(@D)
	$(Q)wget $(GITHUB_DL_BASE)/prometheus/alertmanager/releases/download/v$(ALERTMANAGER_VER)/$(ALERTMANAGER_UI) -O $@.part
	$(Q)echo "$(ALERTMANAGER_UI_SHA256)  $@.part" | sha256sum -c -
	$(Q)mv $@.part $@

$(ALERTMANAGER_SRC):
	$(call RUN_CMD_TIMED, rm -rf $@.part && \
		git clone -q --depth 1 -b v$(ALERTMANAGER_VER) https://github.com/prometheus/alertmanager.git $@.part && \
		mv $@.part $@,"  CLONE   alertmanager-$(ALERTMANAGER_VER)")

# The tree is reset first, so a changed patch or module list applies to the release's own files.
$(ALERTMANAGER_GO_DIR)/alertmanager.built: $(ALERTMANAGER_SRC) $(ALERTMANAGER_GO_DIR)/$(ALERTMANAGER_UI) $(ALERTMANAGER_PATCH) $(COREDIR)/alertmanager/alertmanager.mk
	$(call RUN_CMD_TIMED, mkdir -p $(ALERTMANAGER_GO_DIR)/bin && cd $< && export GOWORK=off && \
		git checkout -q -- . && git clean -qfdx ui/app && git apply $(ALERTMANAGER_PATCH) && \
		tar -xzf $(ALERTMANAGER_GO_DIR)/$(ALERTMANAGER_UI) -C ui/app && \
		go get $(ALERTMANAGER_GO_GET) && go mod tidy && \
		L="-s -w -X $(ALERTMANAGER_VERSION_PKG).Version=$(ALERTMANAGER_VER) \
			-X $(ALERTMANAGER_VERSION_PKG).Revision=$$(git rev-parse HEAD) -X $(ALERTMANAGER_VERSION_PKG).Branch=HEAD \
			-X $(ALERTMANAGER_VERSION_PKG).BuildUser=cubecos -X $(ALERTMANAGER_VERSION_PKG).BuildDate=$$(date -u +%Y%m%d-%H:%M:%S)" && \
		for c in alertmanager amtool ; do \
			CGO_ENABLED=0 go build -trimpath -tags netgo -ldflags "$$L" \
				-o $(ALERTMANAGER_GO_DIR)/bin/$$c ./cmd/$$c || exit 1 ; \
		done,"  BUILD   alertmanager-$(ALERTMANAGER_VER)")
	$(Q)touch $@

rootfs_install:: $(ALERTMANAGER_GO_DIR)/alertmanager.built
	$(Q)v=$$(chroot $(ROOTDIR) rpm -q --qf '%{VERSION}' alertmanager) && [ "$$v" = "$(ALERTMANAGER_VER)" ] || \
		{ echo "alertmanager.mk: EPEL installed alertmanager $$v, but its binaries are rebuilt from $(ALERTMANAGER_VER)" ; exit 1 ; }
	$(Q)install -m 0755 $(ALERTMANAGER_GO_DIR)/bin/alertmanager $(ROOTDIR)/usr/bin/prometheus-alertmanager
	$(Q)install -m 0755 $(ALERTMANAGER_GO_DIR)/bin/amtool $(ROOTDIR)/usr/bin/amtool

# hex_config's alertmanager module starts it on the controls and writes its configuration, and
# prefix.tmpl beside cube.tmpl, the notifications' formats.
rootfs_install::
	$(Q)chroot $(ROOTDIR) systemctl disable prometheus-alertmanager
	$(Q)mv -f $(ROOTDIR)/etc/prometheus/alertmanager.yml $(ROOTDIR)/etc/prometheus/alertmanager.yml.org
	$(Q)mkdir -p $(ROOTDIR)/etc/prometheus/alertmanager
	$(Q)install -m 0644 $(COREDIR)/alertmanager/cube.tmpl $(ROOTDIR)/etc/prometheus/alertmanager/cube.tmpl

# The alertable events' catalog (alert_get_event_list) and the exec responses' job templates
# (alert_jail_run), at sdk_01-var-static.sh's ALERT_SHARE_DIR; the responses' directories
# (/var/alert_resp, and /var/response the uploaded scripts land in); and the SMTP delivery watcher,
# installed without its .cron suffix because cron.d skips file names that contain a dot.
rootfs_install::
	$(Q)mkdir -p $(ROOTDIR)/usr/share/cube/cos/alert $(ROOTDIR)/var/alert_resp $(ROOTDIR)/var/response $(ROOTDIR)/etc/cron.d
	$(Q)install -m 0644 $(COREDIR)/alertmanager/event.yaml $(ROOTDIR)/usr/share/cube/cos/alert/
	$(Q)cp -rf $(COREDIR)/alertmanager/exec_job_templates $(ROOTDIR)/usr/share/cube/cos/alert/
	$(Q)install -m 0644 $(COREDIR)/alertmanager/alert_smtp_check.cron $(ROOTDIR)/etc/cron.d/alert_smtp_check
