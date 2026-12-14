# Cube SDK
# grafana installation

# ROOTFS_DNF += grafana
# 13.4, the newest minor, is the first release whose grafana-server links OpenFGA past its fix
# (1.23.0); 13.3.3, the newest patch of 13.3, still links 1.18.3. 13.3 was the first to link
# go-jose and klauspost/compress past theirs (4.1.6 and 1.20.3). An ordinary minor is supported for
# 9 months and the final minor of a major for 15, so 13.4, released 2026-12-08, is supported to
# about 2027-09-08. 13.4.0 is the newest patch: its grafana-server is go1.27.4 and links go-jose
# 4.1.9, klauspost/compress 1.20.5, andybalholm/brotli 1.2.8 and golang.org/x/net 0.63.0.
ROOTFS_DNF_DL_FROM += https://dl.grafana.com/enterprise/release/grafana-enterprise-13.4.0-1.x86_64.rpm
# Grafana Labs' rpm signing key, which expires 2027-08-22; a release signed with its successor
# fails installdnf's check, naming the new key ID
GPGKEY_DNF += $(COREDIR)/grafana/RPM-GPG-KEY-grafana B53AE77BADB630A683046005963FA27710458545

# Grafana 13 ships its datasources as plugins, each with a Go binary of its own, in
# data/plugins-bundled, and the rpm's posttrans copies them to /var/lib/grafana/plugins-bundled,
# which grafana-server.service has grafana load. The rpm's copy moves there in place of that one, so
# the image carries the plugins once. Of the datasources, only the two the provisioned ones use
# stay, influxdb and prometheus: with the login form and basic auth off, no one can add another,
# and most of the others link a Go or golang.org/x/net older than its fixes. canvas, a panel with no
# binary, stays too, since grafana logs an error at every start without it. 13.4.0 bundles
# prometheus 13.3.2, the newest release, which links klauspost/compress 1.20.3, andybalholm/brotli
# 1.2.8 and x/net 0.63.0, past their fixes, so it stays as bundled. influxdb is replaced by its
# newest release, pinned by the sha256 grafana.com publishes: 13.2.0, which links compress 1.20.4
# and x/net 0.63.0. 13.4.0 bundles that release too, so for now the swap changes nothing; it stays
# for the next minor. It takes Grafana 12.3 or newer.
# config_grafana keeps grafana from fetching newer releases itself.
# Fields: plugin, version, sha256 of its linux-amd64 zip.
GRAFANA_PLUGINS := /var/lib/grafana/plugins-bundled
GRAFANA_UNUSED_PLUGINS := cloudwatch elasticsearch grafana-azure-monitor-datasource \
	grafana-postgresql-datasource grafana-pyroscope-datasource jaeger loki mssql mysql opentsdb \
	stackdriver tempo zipkin
GRAFANA_PLUGIN_REFRESH := \
	influxdb:13.2.0:aabcddc0b1fe476215c576e49359cb8d98e621fa80864cd9bdce0e9ce4361c86
grafana_plugin_field = $(word $(1),$(subst :, ,$(2)))
grafana_plugin_zip = $(ARCS_DIR)/grafana-$(call grafana_plugin_field,1,$(1))-$(call grafana_plugin_field,2,$(1)).linux-amd64.zip
GRAFANA_PLUGIN_ZIPS := $(foreach e,$(GRAFANA_PLUGIN_REFRESH),$(call grafana_plugin_zip,$(e)))

# $(1) one GRAFANA_PLUGIN_REFRESH entry. .part then rename, as for elk.mk's jars.
define grafana_plugin
$(call grafana_plugin_zip,$(1)):
	$$(Q)mkdir -p $$(@D)
	$$(Q)wget 'https://grafana.com/api/plugins/$(call grafana_plugin_field,1,$(1))/versions/$(call grafana_plugin_field,2,$(1))/download?os=linux&arch=amd64' -O $$@.part
	$$(Q)echo "$(call grafana_plugin_field,3,$(1))  $$@.part" | sha256sum -c -
	$$(Q)mv $$@.part $$@
endef
$(foreach e,$(GRAFANA_PLUGIN_REFRESH),$(eval $(call grafana_plugin,$(e))))

rootfs_install:: $(GRAFANA_PLUGIN_ZIPS)
	$(Q)rm -rf $(ROOTDIR)$(GRAFANA_PLUGINS)
	$(Q)mv $(ROOTDIR)/usr/share/grafana/data/plugins-bundled $(ROOTDIR)$(GRAFANA_PLUGINS)
	$(Q)cd $(ROOTDIR)$(GRAFANA_PLUGINS) && rm -rf $(foreach e,$(GRAFANA_PLUGIN_REFRESH),$(call grafana_plugin_field,1,$(e))) \
		$(GRAFANA_UNUSED_PLUGINS) && $(foreach z,$^,unzip -q $(z) && ) true
	$(Q)chroot $(ROOTDIR) chown -R grafana:grafana $(GRAFANA_PLUGINS)

# No grafana-cli plugin installs. Both plugins this used to fetch are gone:
# grafana-piechart-panel is AngularJS, which Grafana 12 removed, so it could not load at all
# and its panels were migrated to the core piechart in 629c561a; vonage-status-panel loads
# fine but has been used by zero dashboards since the initial commit -- 376K of nothing.
# The resolv.conf copy went with them: it existed only so grafana-cli could reach
# grafana.com from inside the chroot.
rootfs_install::
	# Configuration and dashboards provisioning
	$(Q)cp -rf $(COREDIR)/grafana/provisioning $(ROOTDIR)/etc/grafana/
	#$(Q)mv -f $(ROOTDIR)/etc/grafana/grafana.ini $(ROOTDIR)/etc/grafana/grafana.ini.org

# data syncing
rootfs_install::
	$(Q)cp -rf $(ROOTDIR)/etc/grafana/dashboards/ceph-dashboard/* $(ROOTDIR)/etc/grafana/provisioning/dashboards/
	$(Q)chmod 0644 $(ROOTDIR)/etc/grafana/provisioning/dashboards/*
