# Cube SDK
# elk installation (OpenSearch, OpenSearch-Dashboards, Logstash and Beats)

# The keys the beats and the OpenSearch rpms are checked against. They arrive through
# ROOTFS_DNF_DL_FROM and install as @commandline. No repo file is added: since the initial
# commit the beats have always been direct rpm downloads, so nothing in the image has ever
# resolved a package from Elastic's yum repo. OpenSearch signs with a subkey that expires on
# 2027-03-06.
GPGKEY_DNF += $(COREDIR)/elk/RPM-GPG-KEY-elasticsearch 46095ACC8548582C1A2699A9D27D666CD88E42B4
GPGKEY_DNF += $(COREDIR)/elk/RPM-GPG-KEY-opensearch A8B2D9E04CD51FEF6AA2DB53BA81D99981191457

OSEARCH := opensearch

#
# OpenSearch
#

OSEARCH_VER := 3.9.0
OSEARCH_CONF_DIR := /etc/$(OSEARCH)

ROOTFS_DNF_DL_FROM += https://artifacts.opensearch.org/releases/bundle/opensearch/$(OSEARCH_VER)/opensearch-$(OSEARCH_VER)-linux-x64.rpm

rootfs_install::
	$(Q)chroot $(ROOTDIR) sh -c 'sed "s/\/var\/run\//\/run\//g" /usr/lib/tmpfiles.d/$(OSEARCH).conf > /etc/tmpfiles.d/$(OSEARCH).conf'
	$(Q)chroot $(ROOTDIR) systemctl disable $(OSEARCH)
	$(Q)cp -f $(ROOTDIR)$(OSEARCH_CONF_DIR)/$(OSEARCH).yml $(ROOTDIR)$(OSEARCH_CONF_DIR)/$(OSEARCH).yml.orig
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/systemd/system/$(OSEARCH).service.d
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/elk/opensearch/opensearch-start-timeout.conf ./etc/systemd/system/$(OSEARCH).service.d/

# OpenSearch 3.9.0 bundles Temurin 25.0.4.1+1 as jdk/, Adoptium's tarball less lib/src.zip, and
# 3.10.0, the newest release, bundles 25.0.5+8. The JIT compiler in both has a known vulnerability
# fixed in 25.0.5.1. jdk/ is replaced with Temurin 25.0.5.1+2, whose tarball holds the same files,
# again less src.zip. It is pinned and fetched the way Logstash's JDK is below, and was checked
# against Adoptium's signing key before its digest was taken. This runs before the plugin
# removals, which run on this JDK. Nothing here is -f: an OpenSearch bump that bundles another JDK
# fails on the grep, which is the cue to drop this once that JDK is 25.0.5.1 or newer.
OSEARCH_JDK := /usr/share/$(OSEARCH)/jdk
OSEARCH_JDK_BUNDLED := 25.0.4.1+1-LTS
OSEARCH_JDK_VER := 25.0.5.1+2
OSEARCH_JDK_TGZ := OpenJDK25U-jdk_x64_linux_hotspot_$(subst +,_,$(OSEARCH_JDK_VER)).tar.gz
OSEARCH_JDK_SHA256 := 760f91b22c3efc9bd1b64ff950598231be82928cc807e30691a0e7a2995a62c0

$(ARCS_DIR)/$(OSEARCH_JDK_TGZ):
	$(Q)wget $(GITHUB_DL_BASE)/adoptium/temurin25-binaries/releases/download/jdk-$(OSEARCH_JDK_VER)/$(OSEARCH_JDK_TGZ) -O $@.part
	$(Q)echo "$(OSEARCH_JDK_SHA256)  $@.part" | sha256sum -c -
	$(Q)mv $@.part $@

rootfs_install:: $(ARCS_DIR)/$(OSEARCH_JDK_TGZ)
	$(Q)grep -q '^JAVA_RUNTIME_VERSION="$(OSEARCH_JDK_BUNDLED)"$$' $(ROOTDIR)$(OSEARCH_JDK)/release
	$(Q)rm -r $(ROOTDIR)$(OSEARCH_JDK)
	$(Q)mkdir $(ROOTDIR)$(OSEARCH_JDK)
	$(Q)tar xzf $< -C $(ROOTDIR)$(OSEARCH_JDK) --strip-components 1 --no-same-owner --exclude '*/lib/src.zip'

# Bundled plugins that carry vulnerable jars and that nothing here uses. No code in this tree,
# cube-cos-api, cube-cos-ui or lachesis calls a _plugins API, and on live nodes their system
# indices hold only what the plugins write for themselves at startup -- no monitor, detector,
# model, notebook, report or channel. security goes with them: config_opensearch has always
# run it disabled. opensearch-plugin removes one plugin per call and refuses one that another
# still extends, so dependents come first: skills extends ml, security-analytics extends
# alerting, notifications extends notifications-core. ingest-geoip is a module, which
# opensearch-plugin will not remove, and no ingest pipeline exists to use it.
OSEARCH_UNUSED_PLUGINS := opensearch-skills opensearch-ml opensearch-security-analytics \
	opensearch-alerting opensearch-notifications opensearch-notifications-core \
	opensearch-anomaly-detection opensearch-flow-framework opensearch-neural-search \
	opensearch-observability opensearch-performance-analyzer opensearch-reports-scheduler \
	opensearch-search-relevance opensearch-sql opensearch-ubi opensearch-security
OSEARCH_PLUGIN_CLI = chroot $(ROOTDIR) env OPENSEARCH_JAVA_HOME=/usr/share/$(OSEARCH)/jdk /usr/share/$(OSEARCH)/bin/opensearch-plugin

rootfs_install::
	$(Q)$(foreach p,$(OSEARCH_UNUSED_PLUGINS),$(OSEARCH_PLUGIN_CLI) remove $(p) && ) true
	$(Q)rm -rf $(ROOTDIR)/usr/share/$(OSEARCH)/modules/ingest-geoip

# Jars swapped for fixed releases of the same artifacts from Maven Central, pinned by sha256, the
# way core/kafka/kafka.mk refreshes Kafka's. Each entry is <groupId>:<artifactId>:<version>:<sha256>
# followed by what it replaces.
ELK_JAR_DIR := $(ARCS_DIR)/elk-jars
elk_jar_field = $(word $(1),$(subst :, ,$(2)))
elk_jar_path = $(ELK_JAR_DIR)/$(call elk_jar_field,2,$(1))-$(call elk_jar_field,3,$(1)).jar

# $(1) groupId, $(2) artifactId, $(3) version, $(4) sha256. .part then rename, as for the tarballs.
define elk_jar
$$(ELK_JAR_DIR)/$(2)-$(3).jar:
	$$(Q)mkdir -p $$(@D)
	$$(Q)wget $$(MAVEN_DL_HOST)/$(subst .,/,$(1))/$(2)/$(3)/$(2)-$(3).jar -O $$@.part
	$$(Q)echo "$(4)  $$@.part" | sha256sum -c -
	$$(Q)mv $$@.part $$@
endef
elk_jar_rule = $(eval $(call elk_jar,$(call elk_jar_field,1,$(1)),$(call elk_jar_field,2,$(1)),$(call elk_jar_field,3,$(1)),$(call elk_jar_field,4,$(1))))

# Guava has a known vulnerability fixed in 33.7.2, and failureaccess 1.0.3 is what 33.7.2 requires.
# OpenSearch's transport-grpc module bundles an older pair and takes this one below.
ELK_GUAVA := com.google.guava:guava:33.7.2-jre:b530942257fb935f8b2cfaa5f8eb5bd59c555fd8e8d01b8ce98912e077ea606c
ELK_FAILUREACCESS := com.google.guava:failureaccess:1.0.3:cbfc3906b19b8f55dd7cfd6dfe0aa4532e834250d7f080bd8d211a3e246b59cb
ELK_GUAVA_JARS := $(call elk_jar_path,$(ELK_GUAVA)) $(call elk_jar_path,$(ELK_FAILUREACCESS))
$(foreach e,$(ELK_GUAVA) $(ELK_FAILUREACCESS),$(call elk_jar_rule,$(e)))

# OpenSearch 3.9.0, the newest release, ships Jackson 3.2.2 in lib/, and jackson-core 3.2.2 has a
# known vulnerability fixed in 3.2.3. The four Jackson jars there move to 3.2.3 together. The last
# field is the jar replaced. The rm is not -f: an OpenSearch bump that no longer ships one of them
# fails here, which is the cue to revisit the list.
OSEARCH_JAR_REFRESH := \
	tools.jackson.core:jackson-core:3.2.3:a0c17e7e665a5e95c82f5fb45c0fec2ae3dc556c80f0016452c9c84cd23f3817:jackson-core-3.2.2.jar \
	tools.jackson.dataformat:jackson-dataformat-cbor:3.2.3:b7e4e671e2f2ceab70b75119d59d527b89e039c1a8c21eac6267a1a8ecf637be:jackson-dataformat-cbor-3.2.2.jar \
	tools.jackson.dataformat:jackson-dataformat-smile:3.2.3:acb78b50561181a4811da09702cf96f7f5dd0e15d06b085a547eee9ec0d6f742:jackson-dataformat-smile-3.2.2.jar \
	tools.jackson.dataformat:jackson-dataformat-yaml:3.2.3:260dd15f1a044dc00cbefd6f01198403fe45ff4ae5fc37895a7842cab6c583d0:jackson-dataformat-yaml-3.2.2.jar
OSEARCH_JARS := $(foreach e,$(OSEARCH_JAR_REFRESH),$(call elk_jar_path,$(e)))
$(foreach e,$(OSEARCH_JAR_REFRESH),$(call elk_jar_rule,$(e)))

rootfs_install:: $(OSEARCH_JARS)
	$(Q)$(foreach e,$(OSEARCH_JAR_REFRESH),rm $(ROOTDIR)/usr/share/$(OSEARCH)/lib/$(call elk_jar_field,5,$(e)) && ) true
	$(Q)cp -f $(OSEARCH_JARS) $(ROOTDIR)/usr/share/$(OSEARCH)/lib/

# The transport-grpc module, which opensearch-knn extends, bundles Guava 33.2.1 and failureaccess
# 1.0.2 in its own directory and loads them in its own classloader; 3.9.0 is the newest release and
# main still bundles 33.2.1. The rm is not -f, as above.
OSEARCH_GRPC_DIR := /usr/share/$(OSEARCH)/modules/transport-grpc

rootfs_install:: $(ELK_GUAVA_JARS)
	$(Q)rm $(ROOTDIR)$(OSEARCH_GRPC_DIR)/guava-33.2.1-jre.jar $(ROOTDIR)$(OSEARCH_GRPC_DIR)/failureaccess-1.0.2.jar
	$(Q)cp -f $(ELK_GUAVA_JARS) $(ROOTDIR)$(OSEARCH_GRPC_DIR)/

#
# OpenSearch-Dashboards
#

OSEARCH_BOARDS_CONF_DIR := /etc/$(OSEARCH)-dashboards
OSEARCH_BOARDS_LOG_DIR := /var/log/$(OSEARCH)-dashboards
OSEARCH_BOARDS_HOME := /usr/share/$(OSEARCH)-dashboards

ROOTFS_DNF_DL_FROM += https://artifacts.opensearch.org/releases/bundle/opensearch-dashboards/$(OSEARCH_VER)/opensearch-dashboards-$(OSEARCH_VER)-linux-x64.rpm

# Apps that only drive the OpenSearch plugins OSEARCH_UNUSED_PLUGINS removes, so left in
# place they would be pages that fail on every request. investigationDashboards has no
# plugin of its own but calls ml, ppl/sql and observability's notebooks. indexManagementDashboards
# and queryInsightsDashboards go too, though their plugins stay: the scanner finds vulnerable
# packages in each one's yarn.lock, and nothing uses either -- no ISM policy exists, and no code
# here calls them.
OSEARCH_BOARDS_UNUSED_APPS := alertingDashboards anomalyDetectionDashboards assistantDashboards \
	flowFrameworkDashboards investigationDashboards mlCommonsDashboards notificationsDashboards \
	observabilityDashboards queryWorkbenchDashboards reportsDashboards searchRelevanceDashboards \
	securityAnalyticsDashboards indexManagementDashboards queryInsightsDashboards

rootfs_install::
	$(Q)chroot $(ROOTDIR) $(OSEARCH_BOARDS_HOME)/bin/opensearch-dashboards-plugin --allow-root remove securityDashboards
	$(Q)# customImportMapDashboards adds custom map layers and styles. The shipped saved
	$(Q)# objects (export.ndjson) are an index pattern and a saved search, with no map in them.
	$(Q)chroot $(ROOTDIR) $(OSEARCH_BOARDS_HOME)/bin/opensearch-dashboards-plugin --allow-root remove customImportMapDashboards
	$(Q)$(foreach a,$(OSEARCH_BOARDS_UNUSED_APPS),chroot $(ROOTDIR) $(OSEARCH_BOARDS_HOME)/bin/opensearch-dashboards-plugin --allow-root remove $(a) && ) true
	$(Q)# @elastic/eui ships its own repository's GitHub Actions workflows inside the npm package,
	$(Q)# and the scanner flags an action one of them uses. Nothing in the image can run a workflow.
	$(Q)rm -r $(ROOTDIR)$(OSEARCH_BOARDS_HOME)/node_modules/@elastic/eui/.github
	$(Q)chroot $(ROOTDIR) mkdir -p $(OSEARCH_BOARDS_LOG_DIR)
	$(Q)cp -f $(ROOTDIR)$(OSEARCH_BOARDS_CONF_DIR)/opensearch_dashboards.yml $(ROOTDIR)$(OSEARCH_BOARDS_CONF_DIR)/opensearch_dashboards.yml.orig
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/elk/opensearch-dashboards/opensearch-dashboards.service ./etc/systemd/system
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/elk/opensearch-dashboards/export.ndjson .$(OSEARCH_BOARDS_CONF_DIR)
	$(Q)chroot $(ROOTDIR) chown opensearch-dashboards:opensearch-dashboards $(OSEARCH_BOARDS_LOG_DIR)

# Dashboards runs on the Node it bundles under node/, and 3.9.0 bundles 22.23.0, whose known
# vulnerabilities are fixed in 22.23.2. That directory is the official linux-x64 build's layout,
# so it is replaced with the newest release of the same 22 line from nodejs.org, pinned by sha256
# as nodejs.org's SHASUMS256.txt lists it. --no-same-owner keeps the tarball's build uid out of
# the image. Drop this once a Dashboards release bundles a Node at least this new.
OSEARCH_BOARDS_NODE_VER := 22.23.3
OSEARCH_BOARDS_NODE_TXZ := node-v$(OSEARCH_BOARDS_NODE_VER)-linux-x64.tar.xz
OSEARCH_BOARDS_NODE_SHA256 := df450af89261115ef9f9e3830c3eeb2cc9213b63c720b1af623cb5dcbe2e02de

$(ARCS_DIR)/$(OSEARCH_BOARDS_NODE_TXZ):
	$(Q)wget $(NODEJS_DL_HOST)/dist/v$(OSEARCH_BOARDS_NODE_VER)/$(OSEARCH_BOARDS_NODE_TXZ) -O $@.part
	$(Q)echo "$(OSEARCH_BOARDS_NODE_SHA256)  $@.part" | sha256sum -c -
	$(Q)mv $@.part $@

rootfs_install:: $(ARCS_DIR)/$(OSEARCH_BOARDS_NODE_TXZ)
	$(Q)rm -rf $(ROOTDIR)$(OSEARCH_BOARDS_HOME)/node
	$(Q)mkdir -p $(ROOTDIR)$(OSEARCH_BOARDS_HOME)/node
	$(Q)tar -xJf $< -C $(ROOTDIR)$(OSEARCH_BOARDS_HOME)/node --strip-components 1 --no-same-owner

#
# Logstash
#

LOGSTASH_VER := 9.5.6
LOGSTASH_CONF_DIR := /etc/logstash
LOGSTASH_CONF_D_DIR := $(LOGSTASH_CONF_DIR)/conf.d
LOGSTASH_CONF_EVENTDB_DIR := $(LOGSTASH_CONF_DIR)/eventdb
LOGSTASH_HOME := /usr/share/logstash
LOGSTASH_LOG_DIR := /var/log/logstash
LOGSTASH_LIB_DIR := /var/lib/logstash
LOGSTASH_JDK := $(LOGSTASH_HOME)/jdk

LOGSTASH_TGZ := logstash-$(LOGSTASH_VER)-linux-x86_64.tar.gz
LOGSTASH_DL_URL := $(ELASTIC_DL_HOST)/downloads/logstash
# Elastic has signed every release with this key since 2013. Pinning the fingerprint is
# what makes the check worth anything: the key travels the same channel as the tarball,
# so accepting whatever key that channel hands back would verify nothing.
LOGSTASH_GPG_FPR := 46095ACC8548582C1A2699A9D27D666CD88E42B4

# Checked with gpgv against a throwaway keyring rather than `gpg --verify` against a
# homedir: gpg wants gpg-agent even to read a public keyring, and the agent does not
# reliably start under mountrootfs -- it failed a build in one jail while the same command
# worked by hand in the same container. gpgv needs no agent, no homedir and no keyring
# mutation, which is what it exists for.
#
# Download to .part and only rename once the detached signature checks out, so neither a
# truncated object from a caching proxy nor a tampered one is ever left where the next
# run would extract it as a finished download.
$(ARCS_DIR)/$(LOGSTASH_TGZ):
	$(Q)wget $(LOGSTASH_DL_URL)/$(LOGSTASH_TGZ) -O $@.part
	$(Q)wget $(LOGSTASH_DL_URL)/$(LOGSTASH_TGZ).asc -O $@.asc
	$(Q)wget -qO- https://artifacts.elastic.co/GPG-KEY-elasticsearch | gpg --dearmor > $@.gpg
	$(Q)gpgv --keyring $@.gpg --status-fd 1 $@.asc $@.part | \
		grep -q '^\[GNUPG:\] VALIDSIG $(LOGSTASH_GPG_FPR) '
	$(Q)rm -f $@.asc $@.gpg
	$(Q)mv $@.part $@

rootfs_install:: $(ARCS_DIR)/$(LOGSTASH_TGZ)
	$(Q)tar xf $< -C $(ROOTDIR)/usr/share/
	$(Q)mv $(ROOTDIR)/usr/share/logstash-$(LOGSTASH_VER) $(ROOTDIR)$(LOGSTASH_HOME)
	$(Q)mv $(ROOTDIR)$(LOGSTASH_HOME)/config $(ROOTDIR)$(LOGSTASH_CONF_DIR)
	$(Q)chroot $(ROOTDIR) mkdir -p $(LOGSTASH_CONF_EVENTDB_DIR) $(LOGSTASH_LOG_DIR) $(LOGSTASH_LIB_DIR)
	$(Q)cp -f $(ROOTDIR)$(LOGSTASH_CONF_DIR)/logstash.yml $(ROOTDIR)$(LOGSTASH_CONF_DIR)/logstash.yml.orig
	$(Q)cp -f $(ROOTDIR)$(LOGSTASH_CONF_DIR)/log4j2.properties $(ROOTDIR)$(LOGSTASH_CONF_DIR)/log4j2.properties.orig
	$(Q)cat $(COREDIR)/elk/logstash/log4j2-cube.properties >> $(ROOTDIR)$(LOGSTASH_CONF_DIR)/log4j2.properties
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/elk/logstash/pipelines.yml .$(LOGSTASH_CONF_DIR)
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/elk/logstash/patterns.txt .$(LOGSTASH_CONF_DIR)
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/elk/logstash/logs-ec-template.json.in .$(LOGSTASH_CONF_DIR)
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/elk/logstash/default-ec-template.json.in .$(LOGSTASH_CONF_DIR)
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/elk/logstash/eventdb/log-to-event-key.yml .$(LOGSTASH_CONF_EVENTDB_DIR)
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/elk/logstash/eventdb/event-key-to-msg.yml .$(LOGSTASH_CONF_EVENTDB_DIR)
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/elk/logstash/eventdb/ifname-to-ifkey.yml .$(LOGSTASH_CONF_EVENTDB_DIR)
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/elk/logstash/conf.d/log-transformer.conf.in .$(LOGSTASH_CONF_D_DIR)
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/elk/logstash/conf.d/auditlog-transformer.conf.in .$(LOGSTASH_CONF_D_DIR)
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/elk/logstash/conf.d/hex-event-mapper.conf.in .$(LOGSTASH_CONF_D_DIR)
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/elk/logstash/conf.d/ops-event-mapper.conf.in .$(LOGSTASH_CONF_D_DIR)
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/elk/logstash/conf.d/ceph-event-mapper.conf.in .$(LOGSTASH_CONF_D_DIR)
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/elk/logstash/conf.d/kernel-event-mapper.conf.in .$(LOGSTASH_CONF_D_DIR)
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/elk/logstash/conf.d/telegraf-persister.conf.in .$(LOGSTASH_CONF_D_DIR)
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/elk/logstash/conf.d/telegraf-hc-persister.conf.in .$(LOGSTASH_CONF_D_DIR)
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/elk/logstash/conf.d/telegraf-events-persister.conf.in .$(LOGSTASH_CONF_D_DIR)
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/elk/logstash/logstash.service ./etc/systemd/system
	$(Q)chroot $(ROOTDIR) chown -R logstash:logstash $(LOGSTASH_CONF_DIR) $(LOGSTASH_CONF_EVENTDB_DIR) $(LOGSTASH_LOG_DIR) $(LOGSTASH_LIB_DIR) $(LOGSTASH_HOME)

# Logstash 9.5.6 bundles Temurin 21.0.13+9 as jdk/, byte for byte Adoptium's own tarball, and the
# JIT compiler in 21.0.13 has a known vulnerability fixed in 21.0.13.1, which no Logstash release
# bundles yet. jdk/ is replaced with Temurin 21.0.13.1+2, whose tarball holds the same files. It is
# pinned by the digest Adoptium publishes and was checked against Adoptium's signing key before
# that digest was taken; $(GITHUB_DL_BASE), as for thanos: a GitHub release asset, mirrored for the
# build network. This runs before the plugin installs below, so the class data archive JRuby writes
# on its first run (vendor/jruby/lib/jruby-java<version>.jsa) is made for the JDK that ships.
# Nothing here is -f: a Logstash bump that bundles another JDK fails on the grep, which is the cue
# to drop this once that JDK is 21.0.13.1 or newer.
LOGSTASH_JDK_BUNDLED := 21.0.13+9-LTS
LOGSTASH_JDK_VER := 21.0.13.1+2
LOGSTASH_JDK_TGZ := OpenJDK21U-jdk_x64_linux_hotspot_$(subst +,_,$(LOGSTASH_JDK_VER)).tar.gz
LOGSTASH_JDK_SHA256 := bb8a93f9ae6e7a693b2b721e85dbeff26ae1a77447985a8d7afcdd9c7cf6222e

$(ARCS_DIR)/$(LOGSTASH_JDK_TGZ):
	$(Q)wget $(GITHUB_DL_BASE)/adoptium/temurin21-binaries/releases/download/jdk-$(LOGSTASH_JDK_VER)/$(LOGSTASH_JDK_TGZ) -O $@.part
	$(Q)echo "$(LOGSTASH_JDK_SHA256)  $@.part" | sha256sum -c -
	$(Q)mv $@.part $@

rootfs_install:: $(ARCS_DIR)/$(LOGSTASH_JDK_TGZ)
	$(Q)grep -q '^JAVA_RUNTIME_VERSION="$(LOGSTASH_JDK_BUNDLED)"$$' $(ROOTDIR)$(LOGSTASH_JDK)/release
	$(Q)rm -r $(ROOTDIR)$(LOGSTASH_JDK)
	$(Q)mkdir $(ROOTDIR)$(LOGSTASH_JDK)
	$(Q)tar xzf $< -C $(ROOTDIR)$(LOGSTASH_JDK) --strip-components 1 --no-same-owner
	$(Q)chroot $(ROOTDIR) chown -R logstash:logstash $(LOGSTASH_JDK)

# install logstash plugins, such as output-syslog for N-Reporter
#
# From a pack assembled here out of pinned .gem files, not by name. By name, logstash-plugin
# resolves against rubygems.org's whole-ecosystem index -- ~50 MB, fetched cold on every build
# because heavy_base starts empty -- to install 163 KB of gems, over a path measured at 43 KB/s
# from the build network: 15 minutes on a good day, and builds have sat silent in it for 44 and
# 56 minutes without any of bundler's timeouts firing (#1730). A file:// pack is resolved locally
# only, against Logstash's own Gemfile.lock (lib/pluginmanager/bundler/logstash_injector.rb),
# which already carries every runtime dependency of both plugins; it writes the same lockfile the
# online install did. If a bump ever needs a gem that lock lacks, the install stops within
# seconds naming it -- pin that gem the same way and add it under logstash/dependencies/.
#
# Pinned by digest as well as by version: nothing here checks a signature on a .gem, and these
# are the digests rubygems.org publishes for the two releases.
LOGSTASH_PLUGIN_ENV := PATH=$(LOGSTASH_JDK)/bin:$$PATH LD_LIBRARY_PATH=$(LOGSTASH_JDK)/lib LS_JAVA_OPTS="-Xmx2048M"
LOGSTASH_OUT_SYSLOG_VER := 3.1.0
LOGSTASH_OUT_SYSLOG_GEM := logstash-output-syslog-$(LOGSTASH_OUT_SYSLOG_VER).gem
LOGSTASH_OUT_SYSLOG_SHA256 := 6f8a6ab355178b43b254c2358352d83c9dc996261343725906f46d1351b9dc44
LOGSTASH_OUT_OSEARCH_VER := 2.1.1
LOGSTASH_OUT_OSEARCH_GEM := logstash-output-opensearch-$(LOGSTASH_OUT_OSEARCH_VER)-java.gem
LOGSTASH_OUT_OSEARCH_SHA256 := 6e247b92ef07bb738275115f2aa28282f10a9abb9ce1f7c5f12acd54884ffa97
LOGSTASH_PLUGIN_PACK := logstash-plugins-$(LOGSTASH_VER)-$(LOGSTASH_OUT_SYSLOG_VER)-$(LOGSTASH_OUT_OSEARCH_VER).zip
LOGSTASH_GEM_DL_URL := $(RUBYGEMS_DL_HOST)/downloads

# .part then rename, as for the tarball above, so a truncated or swapped gem is never zipped.
$(ARCS_DIR)/$(LOGSTASH_OUT_SYSLOG_GEM):
	$(Q)wget $(LOGSTASH_GEM_DL_URL)/$(LOGSTASH_OUT_SYSLOG_GEM) -O $@.part
	$(Q)echo "$(LOGSTASH_OUT_SYSLOG_SHA256)  $@.part" | sha256sum -c -
	$(Q)mv $@.part $@

$(ARCS_DIR)/$(LOGSTASH_OUT_OSEARCH_GEM):
	$(Q)wget $(LOGSTASH_GEM_DL_URL)/$(LOGSTASH_OUT_OSEARCH_GEM) -O $@.part
	$(Q)echo "$(LOGSTASH_OUT_OSEARCH_SHA256)  $@.part" | sha256sum -c -
	$(Q)mv $@.part $@

# The layout lib/pluginmanager/pack_installer/pack.rb reads: plugins directly under logstash/.
$(ARCS_DIR)/$(LOGSTASH_PLUGIN_PACK): $(ARCS_DIR)/$(LOGSTASH_OUT_SYSLOG_GEM) $(ARCS_DIR)/$(LOGSTASH_OUT_OSEARCH_GEM)
	$(Q)rm -rf $@.d $@.part
	$(Q)mkdir -p $@.d/logstash
	$(Q)cp $^ $@.d/logstash/
	$(Q)cd $@.d && zip -q -X -r $@.part logstash
	$(Q)rm -rf $@.d
	$(Q)mv $@.part $@

rootfs_install:: $(ARCS_DIR)/$(LOGSTASH_PLUGIN_PACK)
	$(Q)cp -f $< $(ROOTDIR)/tmp/$(LOGSTASH_PLUGIN_PACK)
	$(Q)chroot $(ROOTDIR) /usr/bin/env $(LOGSTASH_PLUGIN_ENV) $(LOGSTASH_HOME)/bin/logstash-plugin install file:///tmp/$(LOGSTASH_PLUGIN_PACK)
	$(Q)rm -f $(ROOTDIR)/tmp/$(LOGSTASH_PLUGIN_PACK)

# Bundled plugins no pipeline in conf.d uses. elastic_integration, azure_event_hubs and
# output-webhdfs vendor jar trees of their own, which have lagged behind on known vulnerabilities
# (9.5.5's carried jackson 2.18, 3.1 and 2.21.6 and snappy-java 1.1.10.5). codec-fluent and
# codec-msgpack go too: they are the only gems that need the msgpack gem, 1.8.6, which has a known
# vulnerability, and logstash-plugin deletes msgpack with them as an orphaned dependency. The
# removal is local -- logstash-plugin rewrites Gemfile and Gemfile.lock and deletes the gems without
# resolving anything against rubygems.org -- so it costs seconds and no network. A Logstash bump
# that stops bundling one fails here, which is the cue to drop it from the list.
LOGSTASH_UNUSED_PLUGINS := logstash-filter-elastic_integration logstash-input-azure_event_hubs \
	logstash-output-webhdfs logstash-codec-fluent logstash-codec-msgpack

rootfs_install::
	$(Q)chroot $(ROOTDIR) /usr/bin/env $(LOGSTASH_PLUGIN_ENV) $(LOGSTASH_HOME)/bin/logstash-plugin remove $(LOGSTASH_UNUSED_PLUGINS)

# Logstash's Gemfile.lock pins gems with known vulnerabilities, and 9.5.6, the newest release,
# still pins them:
# - rack 3.2.7, which logstash-core needs (~> 3) and the monitoring API is served through. 3.2.9
#   fixes it and the flaw found in 3.2.8, and every gem that needs rack accepts 3.2.9.
# - mustache 0.99.8, fixed in 1.1.3. pleaserun requires exactly 0.99.8 up to 0.0.34, and 0.0.35
#   takes ~> 1.1, >= 1.1.3, so pleaserun moves to 0.0.35 with it and its line for mustache in the
#   lock moves too. Only bin/system-install loads pleaserun, to write a service unit, and
#   logstash.service is installed from here instead. output-email, the only other gem that needs
#   mustache, takes >= 0.99.8.
# Each new version is installed beside the old one from a .gem pinned by the digest rubygems.org
# publishes, with the gem command of Logstash's own JRuby, local and without dependencies, so
# nothing is resolved against rubygems.org. --env-shebang writes the executables' wrappers as the
# tarball ships them. The old version is deleted, and so is the .gem the install leaves in cache/,
# which the tarball ships empty; the lock names the new one. This runs after the plugin installs
# and removals above, which rewrite the lock. Nothing here is -f: a Logstash bump that no longer
# pins an old version fails here, which is the cue to drop it.
# Fields: gem, version pinned, version installed, sha256 of its .gem.
LOGSTASH_BUNDLE := $(LOGSTASH_HOME)/vendor/bundle/jruby/3.4.0
LOGSTASH_LOCK := $(LOGSTASH_HOME)/Gemfile.lock
LOGSTASH_GEM_REFRESH := \
	rack:3.2.7:3.2.9:8235c1d08f0c461bedcff4413bbeba888173e5b09e1332ae951c98f0ee460dcc \
	mustache:0.99.8:1.1.3:75bdfeaa17e4af168fae2c262867b2992087aef39d8580965cb90d37a7d093c2 \
	pleaserun:0.0.34:0.0.35:8bd5ab4281cf8a094e709ef64d26da6f488a7dc45508958c9c20097dcbe21781
# pleaserun's line for mustache in the lock, before and after.
LOGSTASH_LOCK_DEP_OLD := mustache (= 0.99.8)
LOGSTASH_LOCK_DEP_NEW := mustache (~> 1.1, >= 1.1.3)
logstash_gem_field = $(word $(1),$(subst :, ,$(2)))
# $(1) one LOGSTASH_GEM_REFRESH entry: <gem>-<version> before and after.
logstash_gem_old = $(call logstash_gem_field,1,$(1))-$(call logstash_gem_field,2,$(1))
logstash_gem_new = $(call logstash_gem_field,1,$(1))-$(call logstash_gem_field,3,$(1))
# $(1) one entry: the lock's line for the gem as grep and sed match it, and the sed that moves it.
logstash_lock_line = ^    $(call logstash_gem_field,1,$(1)) ($(call logstash_gem_field,2,$(1)))$$
logstash_lock_sed = -e 's/$(call logstash_lock_line,$(1))/    $(call logstash_gem_field,1,$(1)) ($(call logstash_gem_field,3,$(1)))/'
LOGSTASH_GEMS := $(foreach e,$(LOGSTASH_GEM_REFRESH),$(ARCS_DIR)/$(call logstash_gem_new,$(e)).gem)

# $(1) <gem>-<version>, $(2) the sha256 of its .gem
define logstash_gem
$(ARCS_DIR)/$(1).gem:
	$$(Q)wget $$(LOGSTASH_GEM_DL_URL)/$(1).gem -O $$@.part
	$$(Q)echo "$(2)  $$@.part" | sha256sum -c -
	$$(Q)mv $$@.part $$@
endef
$(foreach e,$(LOGSTASH_GEM_REFRESH),$(eval $(call logstash_gem,$(call logstash_gem_new,$(e)),$(call logstash_gem_field,4,$(e)))))

rootfs_install:: $(LOGSTASH_GEMS)
	$(Q)$(foreach e,$(LOGSTASH_GEM_REFRESH),grep -q '$(call logstash_lock_line,$(e))' $(ROOTDIR)$(LOGSTASH_LOCK) && ) \
		grep -q '^      $(LOGSTASH_LOCK_DEP_OLD)$$' $(ROOTDIR)$(LOGSTASH_LOCK)
	$(Q)cp -f $^ $(ROOTDIR)/tmp/
	$(Q)chroot $(ROOTDIR) /usr/bin/env $(LOGSTASH_PLUGIN_ENV) $(LOGSTASH_HOME)/bin/ruby -S gem install \
		--local --ignore-dependencies --no-document --env-shebang --install-dir $(LOGSTASH_BUNDLE) \
		$(addprefix /tmp/,$(notdir $^))
	$(Q)rm -f $(addprefix $(ROOTDIR)/tmp/,$(notdir $^))
	$(Q)rm -r $(foreach e,$(LOGSTASH_GEM_REFRESH),$(ROOTDIR)$(LOGSTASH_BUNDLE)/gems/$(call logstash_gem_old,$(e)) \
		$(ROOTDIR)$(LOGSTASH_BUNDLE)/specifications/$(call logstash_gem_old,$(e)).gemspec \
		$(ROOTDIR)$(LOGSTASH_BUNDLE)/cache/$(call logstash_gem_new,$(e)).gem)
	$(Q)sed -i $(foreach e,$(LOGSTASH_GEM_REFRESH),$(call logstash_lock_sed,$(e))) \
		-e 's/^      $(LOGSTASH_LOCK_DEP_OLD)$$/      $(LOGSTASH_LOCK_DEP_NEW)/' $(ROOTDIR)$(LOGSTASH_LOCK)
	$(Q)chroot $(ROOTDIR) chown -R logstash:logstash $(LOGSTASH_BUNDLE)/bin \
		$(foreach e,$(LOGSTASH_GEM_REFRESH),$(LOGSTASH_BUNDLE)/gems/$(call logstash_gem_new,$(e)) \
		$(LOGSTASH_BUNDLE)/specifications/$(call logstash_gem_new,$(e)).gemspec)

#
# Beats (filebeat, auditbeat)
#

BEATS_VER := 9.5.5

ROOTFS_DNF_DL_FROM += https://artifacts.elastic.co/downloads/beats/filebeat/filebeat-$(BEATS_VER)-x86_64.rpm
ROOTFS_DNF_DL_FROM += https://artifacts.elastic.co/downloads/beats/auditbeat/auditbeat-$(BEATS_VER)-x86_64.rpm

# filebeat and auditbeat are rebuilt from the same tag and installed over the rpms' binaries:
# Elastic's 9.5.5 is built with go1.26.8, older than the October 2026 security release
# (1.27.2 / 1.26.9), and links an x/net older than its fix; the jail's Go and BEATS_GO_GET cover
# both. klauspost/compress, 1.20.0 in the tag's go.mod and older than its fix, is raised to 1.20.3
# the same way, as in TELEGRAF_GO_GET. These are the OSS beats, not x-pack: config_logstash uses
# filebeat's filestream input with the kafka output and auditbeat's file_integrity module, all
# OSS, so none of the Elastic-licensed code is needed. The rpms stay for everything else and name
# the version in the SBOM. Return to their binaries on the condition core/exporters/Makefile gives.
BEATS_GO_GET := golang.org/x/crypto@v0.58.0 golang.org/x/net@v0.62.0 golang.org/x/text@v0.43.0 \
	github.com/klauspost/compress@v1.20.3
BEATS_GO_DIR := $(ARCS_DIR)/beats-go
BEATS_SRC := $(BEATS_GO_DIR)/beats-$(BEATS_VER)-src
BEATS_VERSION_PKG := github.com/elastic/beats/v7/libbeat/version

# The tag is cloned shallow, and the modules come from proxy.golang.org, checked against
# sum.golang.org.
$(BEATS_SRC):
	$(call RUN_CMD_TIMED, rm -rf $@.part && \
		git clone -q --depth 1 -b v$(BEATS_VER) https://github.com/elastic/beats.git $@.part && \
		mv $@.part $@,"  CLONE   beats-$(BEATS_VER)")

$(BEATS_GO_DIR)/beats.built: $(BEATS_SRC) $(COREDIR)/elk/elk.mk
	$(Q)mkdir -p $(BEATS_GO_DIR)/bin
	$(call RUN_CMD_TIMED, cd $< && go get $(BEATS_GO_GET) && go mod tidy && \
		for c in filebeat auditbeat ; do \
			CGO_ENABLED=0 go build -trimpath -ldflags "-s -w -X $(BEATS_VERSION_PKG).commit=$$(git rev-parse HEAD)" \
				-o $(BEATS_GO_DIR)/bin/$$c ./$$c || exit 1 ; \
		done,"  BUILD   beats-$(BEATS_VER)")
	$(Q)touch $@

rootfs_install:: $(BEATS_GO_DIR)/beats.built
	$(Q)install -m 0755 $(BEATS_GO_DIR)/bin/filebeat $(ROOTDIR)/usr/share/filebeat/bin/filebeat
	$(Q)install -m 0755 $(BEATS_GO_DIR)/bin/auditbeat $(ROOTDIR)/usr/share/auditbeat/bin/auditbeat

# No rootfs_install for the beats' units: they come from the rpms. The copies this tree
# used to install over them were upstream's own files, one word of a Description apart,
# and a vendored unit only masks whatever upstream changes in it next.
