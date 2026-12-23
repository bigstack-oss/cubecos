# Cube SDK
# masakari installation

MASAKARI_CONF_DIR := /etc/masakari
MASAKARI_MONITORS_CONF_DIR := /etc/masakarimonitors
MASAKARI_APP_DIR := /var/lib/masakari
MASAKARI_LOG_DIR := /var/log/masakari
MASAKARI_RUN_DIR := /var/run/masakari

# The patch pairs were split across two venvs between #639 and #636: masakari and
# masakari-monitors went to caracal, masakaridashboard could not because it is a
# horizon plugin and horizon was still antelope's. #636 moved horizon, so the
# dashboard patch rejoined the others under caracal_patch/ and antelope_patch/ went.
#
# The epoxy hop split them the same way again: #665 took masakari and
# masakari-monitors, and their five and three pairs, to epoxy_patch/, while
# masakaridashboard stayed with the served caracal horizon. #662 moved horizon too,
# so the dashboard pair rejoined the others under epoxy_patch/, and caracal_patch/
# went.
#
# The gazpacho hop (#2384) splits them once more: the services' pairs go to
# gazpacho_patch/, and the dashboard pair stays in epoxy_patch/ with the served epoxy
# horizon, so the bottom of this file runs one loop per venv.
#
# The dashboard patch matters -- upstream sets default_panel = 'default', a panel whose
# urls.py has no index, so an unpatched masakaridashboard makes the sidebar raise
# NoReverseMatch and every page 500s. Upstream has not fixed it at 12.0.0 either, and
# dashboard.py is byte-identical between 10.0.0 and 12.0.0, so the pair moved as it
# was. It was last re-derived for 10.0.0, which added 'vmoves' to the panels tuple two
# lines above the change and renamed ugettext_lazy to gettext_lazy, so the 8.0.0
# hunk's context no longer matched.
MASAKARI_SRCDIR := $(ROOTDIR)$(NEXT_OPENSTACK_HOME_DIR)/lib/python$(NEXT_PYTHON_VER)/site-packages
MASAKARI_PATCHDIR := $(COREDIR)/masakari/$(NEXT_OPENSTACK_RELEASE)_patch
MASAKARI_DASHBOARD_SRCDIR := $(ROOTDIR)$(OPENSTACK_HOME_DIR)/lib/python$(PYTHON_VER)/site-packages
MASAKARI_DASHBOARD_PATCHDIR := $(COREDIR)/masakari/$(OPENSTACK_RELEASE)_patch

# masakari common
rootfs_install::
	$(Q)chroot $(ROOTDIR) mkdir -p $(MASAKARI_CONF_DIR) $(MASAKARI_MONITORS_CONF_DIR) $(MASAKARI_APP_DIR) $(MASAKARI_LOG_DIR) $(MASAKARI_RUN_DIR)
	$(Q)chroot $(ROOTDIR) chown masakari:masakari $(MASAKARI_CONF_DIR) $(MASAKARI_MONITORS_CONF_DIR) $(MASAKARI_APP_DIR) $(MASAKARI_LOG_DIR) $(MASAKARI_RUN_DIR)

# install masakari and masakari-monitors into the gazpacho venv
#
# https://releases.openstack.org/gazpacho/index.html#gazpacho-masakari -- 21.0.0 is
# the 2026.1 release of both, the same "last numeric revision of the series" rule
# #639 and #665 used.
#
# Both services run out of the gazpacho venv, not the epoxy one they share with the
# 2025.1 services still there, and move together, the same shape as their caracal
# (#639) and epoxy (#665) hops. 21.0.0 moves the alembic head from 8bdf5929c5a6 to
# 13adff5efb9a, which migrate_masakari_db's db sync applies. Of masakari's six
# carried patches only compute/nova.py's and engine/manager.py's upstream files moved,
# outside the hunks. Of masakari-monitors' three, handle_host.py's had to be
# re-derived: upstream rewrote the tcpdump check the patch replaces with
# corosync-cfgtool.
#
# Four packages have to be named because neither requirements.txt asks for them and
# pip will not pull them in transitively:
# libvirt-python: masakarimonitors imports libvirt directly
#   (instancemonitor/instance.py). Upstream removed it from requirements.txt in
#   12.0.0 ("Note to packagers"), and when nova left the antelope venv without it,
#   instancemonitor crash-looped on ModuleNotFoundError (#1347). The gazpacho
#   constraints pin it at 12.0.0; nova, still on epoxy, keeps 11.10.0 there.
# PyMySQL: config_masakari.cpp writes a mysql+pymysql:// connection
# oslo.messaging[kafka]: config_masakari.cpp points the notification transport at
#   kafka://
# python-memcached: config_masakari.cpp writes [keystone_authtoken] memcached_servers,
#   which makes keystonemiddleware import memcache on its first token validation
# A dependency nothing asks for is one that disappears silently.
#
# The /usr/bin/masakari-* links follow the services: the units, config_masakari.cpp
# and hex_sdk's migrate_masakari_db all reach them through those.
rootfs_install::
	$(Q)# enable dns in the rootfs for downloading packages
	$(Q)cp -f /etc/resolv.conf $(ROOTDIR)/etc/
	$(Q)chroot $(ROOTDIR) bash -c "source $(NEXT_OPENSTACK_HOME_DIR)/bin/activate && \
		$(NEXT_OPENSTACK_PIP_INSTALL) -c $(NEXT_OPENSTACK_INSTALLED_PIP_CONSTRAINT) \
		masakari==21.0.0 \
		masakari-monitors==21.0.0 \
		libvirt-python \
		PyMySQL \
		\"oslo.messaging[kafka]\" \
		python-memcached"
	$(Q)# clean up dns configurations after downloading packages
	$(Q)rm -f $(ROOTDIR)/etc/resolv.conf
	$(Q)# Link binaries -- masakari's four console_scripts and masakarimonitors' four.
	$(Q)# 21.0.0 no longer declares the masakari-wsgi script, so its link goes; nothing
	$(Q)# ran it, and masakari-api.service starts the masakari-api console script. The
	$(Q)# units keep naming /usr/bin/*, so the retarget here is the whole of their move.
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/masakari-api /usr/bin/masakari-api
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/masakari-engine /usr/bin/masakari-engine
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/masakari-manage /usr/bin/masakari-manage
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/masakari-status /usr/bin/masakari-status
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/masakari-hostmonitor /usr/bin/masakari-hostmonitor
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/masakari-instancemonitor /usr/bin/masakari-instancemonitor
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/masakari-introspectiveinstancemonitor /usr/bin/masakari-introspectiveinstancemonitor
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/masakari-processmonitor /usr/bin/masakari-processmonitor

# the osc plugin and the dashboard
#
# python-masakariclient owns the "ha" osc plugin entry point ("openstack segment ...",
# which hex_sdk's os_masakari_maintenance_hosts drives), and a stevedore entry point is
# only visible to the interpreter it was installed under, so the plugin has to sit next
# to /usr/bin/openstack. That held it in the antelope venv from #639 until #636 moved
# the cli to caracal, and in the caracal venv from #665, which moved only the
# services, until #662 moved the cli to epoxy, and in the epoxy venv from #2384, which
# moved only the services again, until #2390 moved the cli to gazpacho.
# It owns no console script of its own, so nothing needs relinking. The constraints
# file decides its version, the way core/designate does it for python-designateclient
# -- it is not a branch-name clone.
#
# masakari-dashboard is a horizon plugin: core/horizon/horizon.mk copies its enabled
# panels out of $(HORIZON_VENV_SP), which is the site-packages of whichever venv
# horizon runs in, so the dashboard goes where horizon goes. #662 took horizon to
# epoxy, so the panel is an epoxy-venv install now. 12.0.0 is the epoxy release, and
# the only one of the series --
# https://releases.openstack.org/epoxy/index.html#epoxy-masakari-dashboard. Horizon
# plugins are not in the upper-constraints (that file only covers libraries), so the
# pin is explicit; it replaced a $(OPS_GITHUB_BRANCH_02) clone in #636, whose version
# was whatever the branch tip was on build day.
#
# The vmoves panel came with 10.0.0 (#636). The API behind it has been there since
# masakari 17.0.0 (#639); only the panel was missing.
MASAKARI_DASHBOARD_VER := 12.0.0

rootfs_install::
	$(Q)# enable dns in the rootfs for downloading packages
	$(Q)cp -f /etc/resolv.conf $(ROOTDIR)/etc/
	$(Q)chroot $(ROOTDIR) $(NEXT_OPENSTACK_PIP_INSTALL) \
		-c $(NEXT_OPENSTACK_INSTALLED_PIP_CONSTRAINT) \
		python-masakariclient
	$(Q)# --no-build-isolation because this pulls horizon; see core/heavyfs/Makefile.
	$(Q)chroot $(ROOTDIR) $(OPENSTACK_PIP_INSTALL) \
		-c $(OPENSTACK_INSTALLED_PIP_CONSTRAINT) \
		--no-build-isolation \
		masakari-dashboard==$(MASAKARI_DASHBOARD_VER)
	$(Q)# clean up dns configurations after downloading packages
	$(Q)rm -f $(ROOTDIR)/etc/resolv.conf

# install custom files
# for masakari
rootfs_install::
	$(Q)# api-paste.ini comes out of the venv prefix rather than a checked-in copy or
	$(Q)# the git checkout pip replaced: masakari's setup.cfg data_files puts it
	$(Q)# there, and taking it from the install means it tracks the pinned version
	$(Q)# instead of going stale silently. cinder.mk, glance.mk and designate.mk do
	$(Q)# the same.
	$(Q)chroot $(ROOTDIR) cp -f $(NEXT_OPENSTACK_HOME_DIR)/etc/masakari/api-paste.ini $(MASAKARI_CONF_DIR)/api-paste.ini
	$(Q)# -f: treat the destination as the full target path. Without it the install
	$(Q)# script takes masakari.conf.def for a directory and drops the sample inside
	$(Q)# it, so config_masakari.cpp's LoadConfig() finds nothing to read.
	$(Q)$(INSTALL_DATA) -f $(ROOTDIR) $(COREDIR)/masakari/masakari.conf.sample .$(MASAKARI_CONF_DIR)/masakari.conf.def
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/masakari/masakari_sudoers ./etc/sudoers.d/
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/masakari/masakari-api.service ./lib/systemd/system
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/masakari/masakari-engine.service ./lib/systemd/system

# for masakari-monitors
rootfs_install::
	$(Q)$(INSTALL_DATA) -f $(ROOTDIR) $(COREDIR)/masakari/masakarimonitors.conf.sample .$(MASAKARI_MONITORS_CONF_DIR)/masakarimonitors.conf.def
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/masakari/process_list.yaml $(MASAKARI_MONITORS_CONF_DIR)
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/masakari/masakari-instancemonitor.service ./lib/systemd/system
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/masakari/masakari-processmonitor.service ./lib/systemd/system
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/masakari/masakari-hostmonitor.service ./lib/systemd/system
	$(Q)# gate the monitors on the planned-maintenance marker (see cube-planned-maintenance.conf)
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/systemd/system/masakari-instancemonitor.service.d /etc/systemd/system/masakari-processmonitor.service.d /etc/systemd/system/masakari-hostmonitor.service.d
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/main/cube-planned-maintenance.conf ./etc/systemd/system/masakari-instancemonitor.service.d/
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/main/cube-planned-maintenance.conf ./etc/systemd/system/masakari-processmonitor.service.d/
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/main/cube-planned-maintenance.conf ./etc/systemd/system/masakari-hostmonitor.service.d/

# NOTE: core/masakari/oslo-config-generator/*.conf are not staged. They are the inputs
# that produced the two .conf.sample files above and are kept in the repo for the next
# release hop; the image has no use for them.

# Apply the reviewable unified diffs to the pip-installed masakari sources.
# Each patch sits at <PATCHDIR>/<rel>.py.patch and targets <SRCDIR>/<rel>.py;
# a <rel>.py.orig alongside it is the pristine upstream file, kept only for
# review. --forward makes re-runs idempotent; a failed hunk aborts the build
# (so upstream drift is caught at build time, not shipped silently). One loop per
# venv -- see the note on the patch dirs at the top.
rootfs_install::
	$(Q)set -e; for p in $$(find $(MASAKARI_PATCHDIR) -name '*.py.patch' 2>/dev/null | sort); do \
		rel=$${p#$(MASAKARI_PATCHDIR)/}; tgt=$(MASAKARI_SRCDIR)/$${rel%.patch}; \
		echo "  PATCH $${rel%.patch}"; \
		patch --forward --no-backup-if-mismatch -r - "$$tgt" < "$$p" \
			|| { echo "masakari: failed to apply $$p to $$tgt" >&2; exit 1; }; \
	done
	$(Q)set -e; for p in $$(find $(MASAKARI_DASHBOARD_PATCHDIR) -name '*.py.patch' 2>/dev/null | sort); do \
		rel=$${p#$(MASAKARI_DASHBOARD_PATCHDIR)/}; tgt=$(MASAKARI_DASHBOARD_SRCDIR)/$${rel%.patch}; \
		echo "  PATCH $${rel%.patch}"; \
		patch --forward --no-backup-if-mismatch -r - "$$tgt" < "$$p" \
			|| { echo "masakari-dashboard: failed to apply $$p to $$tgt" >&2; exit 1; }; \
	done
